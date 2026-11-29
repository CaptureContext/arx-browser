#if DEBUG
import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import ChromiumBrowserEngine
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `page-picture-close` phase (the Page PiP Close ticket, DEV-1345), run
/// only when the runner sets `ARX_PAGE_PICTURE_CLOSE_SMOKE`: Page PiP's Close button closes the
/// floating tab as ⌘W does in its window. Each case clicks the button itself, in Page PiP's
/// window, on a Chromium page (`page-picture-close.html?kind=…`):
///
/// 1. An ordinary tab, floated with the Picture in Picture command: Page PiP ends and the tab goes
///    to the Tab Archive.
/// 2. A pinned tab, floated from its menu while another tab is shown: Page PiP ends, the tab stays
///    pinned in the sidebar, and its page is unloaded (the engine has no page for it).
/// 3. A page whose before-unload cancels while its text area holds text, after a person's click
///    and key: Close asks; Cancel keeps both the tab and Page PiP. Close again and Leave close both,
///    and the tab goes to the Tab Archive.
@MainActor
internal enum PagePictureCloseSmoke {
	internal static let page: String = "page-picture-close.html"
	private static let marker: String = "ARX_PAGE_PICTURE_CLOSE_SMOKE"
	private static let closeIdentifier: String = "page-picture-close-tab"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: ChromiumBrowserEngine,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let shown = store.main.viewer.item.tab?.id
		let before = Set(store.main.sidebar.organization.tabs.ids)
		defer {
			if store.pagePictureInPicture != nil {
				store.send(.pictureInPicture(.ui(.closePagePictureInPicture(focusesTab: false))))
			}
			for tab in store.main.sidebar.organization.tabs.ids where !before.contains(tab) {
				let item = SidebarItem.ID.tab(tab.rawValue)
				if store.main.sidebar.organization.tabs[id: tab]?.savedDestination != nil {
					store.send(.main(.sidebar(.ui(.move(item, .unpinnedRoot, store.main.sidebar.spaceID)))))
				}
				store.send(.main(.sidebar(.ui(.sidebar(.close(item))))))
			}
			if let shown { store.send(.main(.ui(.selectTab(shown)))) }
		}
		try await OvernightHandCheck.makeKey(window)

		// 1. An ordinary tab goes to the Tab Archive.
		let plain = try await open("plain", store: store, baseURL: baseURL)
		let plainPanel = try await float(plain, byCommand: true, store: store)
		try pressClose(in: plainPanel)
		try await HandCheckSmoke.wait("Close archives the ordinary tab") {
			store.pagePictureInPicture == nil
			&& store.main.sidebar.organization.tabs[id: plain] == nil
			&& store.main.sidebar.organization.archive.contains { $0.tab.id == plain }
			&& panelOnScreen() == nil
		}
		print("\(marker) ordinary tab archived")

		// 2. A pinned tab stays, unloaded.
		let pinned = try await open("pinned", store: store, baseURL: baseURL)
		store.send(.main(.ui(.pinTab)))
		try await HandCheckSmoke.wait("the tab is pinned") {
			store.main.sidebar.organization.tabs[id: pinned]?.savedDestination != nil
		}
		// A tab of the phase's own to show instead: the one shown when the phase began may have
		// been an earlier phase's, closed since, or none.
		let other = try await open("other", store: store, baseURL: baseURL)
		try await HandCheckSmoke.wait("another tab is shown", context: {
			"shown=\(store.main.viewer.item.tab?.id.rawValue.uuidString ?? "nil") began=\(shown?.rawValue.uuidString ?? "nil")"
		}) {
			store.main.viewer.item.tab?.id == other
		}
		let pinnedPanel = try await float(pinned, byCommand: false, store: store)
		try pressClose(in: pinnedPanel)
		try await HandCheckSmoke.wait(
			"Close leaves the pinned tab in place, unloaded",
			context: { "snapshot=\(engine.client.snapshot(pinned) != nil)" }
		) {
			store.pagePictureInPicture == nil
			&& store.main.sidebar.organization.tabs[id: pinned]?.savedDestination != nil
			&& engine.client.snapshot(pinned) == nil
			&& panelOnScreen() == nil
		}
		guard !store.main.sidebar.organization.archive.contains(where: { $0.tab.id == pinned }) else {
			throw HandCheckSmoke.Failure("Close archived the pinned tab")
		}
		print("\(marker) pinned tab kept unloaded")

		// 3. A page that asks: Cancel keeps both, Leave closes both.
		let asks = try await open("asks", store: store, baseURL: baseURL)
		try await typeInPage(window: window)
		try await HandCheckSmoke.wait("the page holds typed text") {
			store.main.viewer.item.navigation.title == "Arx PiP close asks typed"
			&& engine.client.tabHoldsUnsavedInput(asks)
		}
		let asksPanel = try await float(asks, byCommand: true, store: store)
		try pressClose(in: asksPanel)
		try await answer(asks, leave: false, engine: engine.client)
		try await Task.sleep(for: .milliseconds(500))
		guard
			store.main.sidebar.organization.tabs[id: asks] != nil,
			store.pagePictureInPicture?.tabID == asks,
			panelOnScreen() === asksPanel
		else { throw HandCheckSmoke.Failure("Cancel didn't keep both the tab and Page PiP") }
		print("\(marker) asked and cancel kept both")

		try pressClose(in: asksPanel)
		try await answer(asks, leave: true, engine: engine.client)
		try await HandCheckSmoke.wait("Leave closes the tab and Page PiP") {
			store.pagePictureInPicture == nil
			&& store.main.sidebar.organization.tabs[id: asks] == nil
			&& store.main.sidebar.organization.archive.contains { $0.tab.id == asks }
			&& panelOnScreen() == nil
		}
		print("\(marker) leave closed both")

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	private static func open(
		_ kind: String,
		store: StoreOf<AppFeature>,
		baseURL: URL
	) async throws -> BrowserCore.Tab.ID {
		try await OvernightHandCheck.openTab(
			OvernightHandCheck.fixture(page, query: [.init(name: "kind", value: kind)], baseURL: baseURL),
			title: "Arx PiP close \(kind)",
			store: store
		)
	}

	/// Floats the tab: with the Picture in Picture command (⌥⌘P) for the tab the window shows, or
	/// from the tab's menu for one it doesn't.
	private static func float(
		_ tab: BrowserCore.Tab.ID,
		byCommand: Bool,
		store: StoreOf<AppFeature>
	) async throws -> NSWindow {
		if byCommand {
			// A command the window's context doesn't enable yet does nothing; right after the page
			// loads it sometimes isn't (as with Hide Element's key).
			let target = AppFeature.CommandTarget.window(store.main.id, paneID: store.main.viewer.activePaneID)
			try await HandCheckSmoke.wait("Picture in Picture is enabled") {
				store.state.commandContext(for: target).map { BrowserCommand.pagePictureInPicture.isEnabled(in: $0) } == true
			}
			store.send(.ui(.command(.pagePictureInPicture, target)))
		} else {
			store.send(.pictureInPicture(.ui(.presentTabInPictureInPicture(tab, windowID: store.main.id))))
		}
		var panel: NSWindow?
		try await HandCheckSmoke.wait("the tab floats in Page PiP's window") {
			guard let current = store.pagePictureInPicture, current.tabID == tab, current.isFloating else { return false }
			panel = panelOnScreen()
			return panel != nil
		}
		// Let the header lay out before clicking it.
		try await Task.sleep(for: .milliseconds(500))
		guard let panel else { throw HandCheckSmoke.Failure("Page PiP's window went away") }
		return panel
	}

	/// A click on the header's Close, as a person's.
	private static func pressClose(in panel: NSWindow) throws {
		let point = PagePictureInPictureSmoke.headerPoint(of: closeIdentifier, in: panel)
			?? PagePictureInPictureSmoke.headerButton(.trailing, in: panel)
		try PagePictureInPictureSmoke.click(header: point, in: panel)
	}

	/// A person's click in the text area, which fills the page, and a key: the before-unload
	/// question needs the page's user activation, and the page cancels only while it holds text.
	private static func typeInPage(window: NSWindow) async throws {
		guard let content = window.contentView else { throw HandCheckSmoke.Failure("the window has no content") }

		let point = content.convert(NSPoint(x: content.bounds.maxX - 120, y: content.bounds.midY), to: nil)
		try HandCheckSmoke.click(at: point, in: window)
		try await Task.sleep(for: .milliseconds(200))
		try HandCheckSmoke.key("a", code: 0, in: window)
	}

	private static func answer(
		_ tab: BrowserCore.Tab.ID,
		leave: Bool,
		engine: BrowserEngineClient
	) async throws {
		var dialog: BrowserPageDialog?
		try await HandCheckSmoke.wait("the page asks before closing") {
			dialog = engine.pageDialog(tab).flatMap { $0.kind == .beforeUnload ? $0 : nil }
			return dialog != nil
		}
		guard let dialog, engine.answerPageDialog(tab, dialog, leave, nil, { true }) == .answered else {
			throw HandCheckSmoke.Failure("the page's question couldn't be answered")
		}
	}

	private static func panelOnScreen() -> NSWindow? {
		NSApp.windows.first { window in
			window.identifier?.rawValue == PagePictureInPicturePanel.identifier && window.isVisible
		}
	}
}
#endif
