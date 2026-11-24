#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-prompt` phase (DEV-1363), run only when the runner sets
/// `ARX_WEBKIT_PROMPT_SMOKE`: a WebKit page's `window.prompt` shows a sheet with a text field.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there. The page calls
/// `prompt('Your name?', 'Ann')`: a sheet shows on the window with the message and a field holding
/// "Ann"; typing "Bob" and OK answers "Bob". Asked again, Cancel answers `null`. The tab then goes
/// back to Chromium and the WebKit list is restored.
@MainActor
internal enum WebKitPromptSmoke {
	internal static let page: String = "webkit-prompt.html"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		guard let tab = store.main.viewer.item.tab else { throw Failure.invalidFixture }

		let address = try WebKitPermissionsSmoke.fixtureAddress(page, on: WebKitPermissionsSmoke.listedHost, baseURL: baseURL)
		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		try await wait("The tab's Chromium page did not finish loading") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		try await engine.command(tab.id, .navigate(address))
		try await wait("The listed fixture did not open in WebKit") {
			guard
				pageEngines.engine(tab.id) == .webKit,
				let view = pages.page(tab.id)?.webView,
				let navigation = engine.snapshot(tab.id)?.navigation
			else { return false }

			return !navigation.isLoading && navigation.url?.host() == WebKitPermissionsSmoke.listedHost && view.window === window
		}
		guard let webView = pages.page(tab.id)?.webView else { throw Failure.noWebKitPage }
		print("ARX_WEBKIT_PROMPT_SMOKE in WebKit")

		// OK with typed text.
		_ = try await webView.evaluateJavaScript("window.askName(); true")
		let field = try await promptField(on: window)
		guard field.stringValue == "Ann" else { throw Failure.timedOut("The field held \"\(field.stringValue)\", not the page's \"Ann\"") }
		guard let sheet = window.attachedSheet, texts(in: sheet.contentView).contains("Your name?") else {
			throw Failure.timedOut("The sheet didn't show the page's message")
		}
		field.stringValue = "Bob"
		try click(0, on: window)
		try await wait("OK didn't answer the typed text") { webView.title == "answer:Bob" }
		print("ARX_WEBKIT_PROMPT_SMOKE answered")

		// Cancel.
		_ = try await webView.evaluateJavaScript("window.askName(); true")
		_ = try await promptField(on: window)
		try click(1, on: window)
		try await wait("Cancel didn't answer null") { webView.title == "answer:null" }
		print("ARX_WEBKIT_PROMPT_SMOKE cancelled")

		let unlisted = try WebKitPermissionsSmoke.fixtureAddress(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_PROMPT_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The prompt sheet's text field, once the sheet shows on the window.
	private static func promptField(on window: NSWindow) async throws -> NSTextField {
		var field: NSTextField?
		try await wait("No prompt sheet showed on the window") {
			field = window.attachedSheet.flatMap { textField(in: $0.contentView) }
			return field != nil
		}
		guard let field else { throw Failure.timedOut("The prompt sheet went away") }
		return field
	}

	private static func textField(in view: NSView?) -> NSTextField? {
		guard let view else { return nil }
		if let field = view as? NSTextField, field.identifier == WebKitPageDialog.textFieldIdentifier { return field }
		for subview in view.subviews {
			if let field = textField(in: subview) { return field }
		}
		return nil
	}

	private static func texts(in view: NSView?) -> [String] {
		guard let view else { return [] }
		let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
		return own + view.subviews.flatMap(texts(in:))
	}

	/// Clicks the sheet's OK (0, the default button, ↩) or Cancel (1, ⎋), as NSAlert keys them.
	private static func click(
		_ index: Int,
		on window: NSWindow
	) throws {
		let key = index == 0 ? "\r" : "\u{1b}"
		guard let button = buttons(in: window.attachedSheet?.contentView).first(where: { $0.keyEquivalent == key })
		else { throw Failure.timedOut("The prompt sheet has no \(index == 0 ? "OK" : "Cancel") button") }

		button.performClick(nil)
	}

	private static func buttons(in view: NSView?) -> [NSButton] {
		guard let view else { return [] }
		let own = (view as? NSButton).map { [$0] } ?? []
		return own + view.subviews.flatMap(buttons(in:))
	}

	private static func wait(
		_ message: String,
		_ condition: () -> Bool
	) async throws {
		try await WebKitPermissionsSmoke.wait(message, condition)
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit prompt fixture isn't a loopback tab with a listable page"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
