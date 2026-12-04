#if DEBUG
import AppKit
import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `launcher-drag` phase (the launcher drag ticket, DEV-1348), run only
/// when the runner sets `ARX_LAUNCHER_DRAG_SMOKE`: the Little Arx launcher, the bar New Little Arx
/// Window opens before a page is chosen, moves when dragged from anywhere on it that isn't text.
///
/// The phase opens the launcher as the shortcut does, types the fixture's address key by key, and
/// waits for its results. Then it drags the bar, with the pointer and a press as a person's, from
/// three places: the first result row, the field's padding left of its icon, and the bottom edge
/// below the rows. Each time the bar lands elsewhere and stays open, a launcher still, with the
/// keyboard and the typed text. Last, a click without movement on the first row, the address
/// typed, opens the fixture page in that Little Arx.
///
/// The places come from the launcher's own metrics (`CommandBarStyle.launcher`, the panel's
/// padding), measured from the bar's top left.
@MainActor
internal enum LauncherDragSmoke {
	internal static let page: String = "launcher-drag.html"
	private static let title: String = "Arx launcher drag"
	private static let marker: String = "ARX_LAUNCHER_DRAG_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		littleWindow: @escaping (UUID) -> NSWindow?,
		baseURL: URL
	) async throws {
		let address = OvernightHandCheck.fixture(page, baseURL: baseURL)
		let before = Set(store.littleWindows.ids)
		let previousKey = NSApp.keyWindow
		defer {
			for id in store.littleWindows.ids where !before.contains(id) {
				store.send(.littleWindows(.element(id: id, action: .ui(.close))))
			}
			previousKey?.makeKeyAndOrderFront(nil)
		}

		// The launcher, as New Little Arx Window opens it.
		NSApp.activate()
		store.send(.littleArx(.ui(.openLittleArx(nil, nil))))
		var launcherID: UUID?
		try await HandCheckSmoke.wait("the launcher opens with the keyboard") {
			guard
				let launcher = store.littleWindows.first(where: { !before.contains($0.id) }),
				launcher.isCommandOnly,
				let panel = littleWindow(launcher.id),
				panel.isVisible
			else { return false }

			launcherID = launcher.id
			return panel.isKeyWindow && HandCheckSmoke.editedField(in: panel) != nil
		}
		guard let id = launcherID, let panel = littleWindow(id) else {
			throw HandCheckSmoke.Failure("the launcher has no window")
		}

		try await HandCheckSmoke.typeText(address.absoluteString, in: panel, interval: .milliseconds(30))
		let typed = address.absoluteString
		try await HandCheckSmoke.wait("the launcher shows results", context: { state(id, store: store, panel: panel) }) {
			guard let launcher = store.littleWindows[id: id] else { return false }
			return launcher.commandBar.query == typed && !launcher.commandBar.entries.isEmpty
		}

		// The panel grows to fit its rows.
		try await HandCheckSmoke.wait("the launcher is tall enough for a row", context: { state(id, store: store, panel: panel) }) {
			(panel.contentView?.bounds.height ?? 0) >= firstRowY + metrics.rowHeight
		}
		try await Task.sleep(for: .milliseconds(300))
		print("\(marker) results shown")

		guard let screen = panel.screen ?? NSScreen.main else { throw HandCheckSmoke.Failure("the launcher has no screen") }

		let places: [(name: String, point: () -> CGPoint)] = [
			("a result row", { CGPoint(x: width(panel) / 2, y: firstRowY) }),
			("the field's padding", { CGPoint(x: padding + 6, y: padding + metrics.inputHeight / 2) }),
			("the bottom edge", {
				CGPoint(x: width(panel) / 2, y: height(panel) - padding - metrics.resultsPadding / 2)
			}),
		]
		for place in places {
			let origin = panel.frame.origin
			try PagePictureInPictureSmoke.drag(from: place.point(), across: screen, in: panel)
			try await PagePictureInPictureSmoke.rests(panel, awayFrom: origin)
			try await Task.sleep(for: .milliseconds(300))
			guard
				let launcher = store.littleWindows[id: id],
				launcher.isCommandOnly,
				launcher.commandBar.query == typed,
				panel.isVisible,
				panel.isKeyWindow
			else {
				throw HandCheckSmoke.Failure("dragging by \(place.name) didn't keep the launcher: \(state(id, store: store, panel: panel))")
			}
			print("\(marker) dragged by \(place.name)")
		}

		// A click without movement still chooses the row.
		try PagePictureInPictureSmoke.click(header: CGPoint(x: width(panel) / 2, y: firstRowY), in: panel)
		try await HandCheckSmoke.wait("a click on the row opens it", seconds: 20, context: { state(id, store: store, panel: panel) }) {
			guard let little = store.littleWindows[id: id], !little.isCommandOnly else { return false }
			let navigation = little.viewer.navigation
			return navigation.title == title && navigation.url?.path() == address.path() && !navigation.isLoading
		}
		print("\(marker) click opened the result")

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	private static var metrics: CommandBarStyle { .launcher }
	private static var padding: CGFloat { BrowserMetrics.LittleArx.Launcher.panelPadding }

	/// The first row's middle, from the bar's top left: under the padding, the field's panel, the
	/// gap, the results panel's bezel and the rows' top padding (`chromeHeight` less the results
	/// panel's bottom bezel).
	private static var firstRowY: CGFloat {
		padding + metrics.chromeHeight - metrics.contentInset + metrics.resultsTopPadding + metrics.rowHeight / 2
	}

	private static func width(_ panel: NSWindow) -> CGFloat {
		panel.contentView?.bounds.width ?? panel.frame.width
	}

	private static func height(_ panel: NSWindow) -> CGFloat {
		panel.contentView?.bounds.height ?? panel.frame.height
	}

	private static func state(
		_ id: UUID,
		store: StoreOf<AppFeature>,
		panel: NSWindow
	) -> String {
		let launcher = store.littleWindows[id: id]
		let entries = launcher?.commandBar.entries.map(\.presentation.id).joined(separator: ",") ?? "-"
		return "open=\(launcher != nil) commandOnly=\(launcher?.isCommandOnly ?? false)"
		+ " query=\(launcher?.commandBar.query ?? "-") entries=\(entries)"
		+ " key=\(panel.isKeyWindow) visible=\(panel.isVisible) frame=\(panel.frame)"
		+ " responder=\(HandCheckSmoke.responder(in: panel))"
	}
}
#endif
