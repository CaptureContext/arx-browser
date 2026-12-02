#if DEBUG
import AppKit
import ChromiumBrowserEngine
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `passkey-sheet` phase (the passkey QR behind Little Arx issue, #9),
/// run only when the runner sets `ARX_PASSKEY_SHEET_SMOKE` (`Scripts/core/passkey_sheet_smoke.py`).
///
/// A local page in a new Little Arx asks for a passkey with `navigator.credentials.get`, allowing
/// one made-up credential over the hybrid transport, the phone and QR code route. Chromium answers
/// with its own passkey sheet, a views window of its own. The phase checks that the sheet is a
/// child window of the Little Arx panel, at the panel's level or above, in front of it and at
/// the top of the page. Before the fix it opened at the normal level, under the floating panel.
/// No authenticator answers and no account is used: closing the Little Arx ends the request.
///
/// With `ARX_HTTP_AUTH_SMOKE` set too, it also checks that the HTTP sign-in sheet from the dialog
/// audit (#8) attaches to the Little Arx panel, and cancels it.
@MainActor
internal enum PasskeySheetSmoke {
	private static let marker: String = "ARX_PASSKEY_SHEET_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: ChromiumBrowserEngine,
		littleWindow: (UUID) -> NSWindow?,
		baseURL: URL,
		checksHttpSignIn: Bool
	) async throws {
		let previousKey = NSApp.keyWindow
		let before = Set(store.littleWindows.ids)
		let windowsBefore = Set(NSApp.windows.map(ObjectIdentifier.init))
		var opened: UUID?
		defer {
			if let opened, store.littleWindows[id: opened] != nil {
				if store.pageSignIn?.windowID == opened { store.send(.pageSignIn(.ui(.cancelButtonTapped))) }
				store.send(.littleWindows(.element(id: opened, action: .ui(.close))))
			}
			previousKey?.makeKeyAndOrderFront(nil)
		}

		// WebAuthn refuses an IP address as the relying party, so the page is on `localhost`.
		store.send(.littleArx(.ui(.openLittleArx(store.main.sidebar.spaceID, page(baseURL: baseURL)))))
		try await HandCheckSmoke.wait("the Little Arx opens", seconds: 20) {
			guard let little = store.littleWindows.first(where: { !before.contains($0.id) }) else { return false }

			opened = little.id
			return littleWindow(little.id)?.isVisible == true && engine.isAttached(little.tab.id)
		}
		guard
			let id = opened,
			let little = store.littleWindows[id: id],
			let panel = littleWindow(id)
		else { throw HandCheckSmoke.Failure("the Little Arx went away") }

		// The page asks only once it has focus: WebAuthn refuses a page without it.
		panel.makeKeyAndOrderFront(nil)
		engine.surface.focus(little.tab.id)
		try await HandCheckSmoke.wait(
			"the page asks for a passkey",
			seconds: 20,
			context: { "title=\(title(store: store, id: id)) key=\(panel.isKeyWindow)" }
		) {
			title(store: store, id: id) == "Arx passkey pending"
		}
		print("\(marker) request pending")

		// Chromium's sheet: a new views window, shown over the page's Little Arx.
		var sheet: NSWindow?
		try await HandCheckSmoke.wait(
			"the passkey sheet shows over Little Arx",
			seconds: 20,
			context: { context(panel: panel, before: windowsBefore, store: store, id: id) }
		) {
			sheet = dialogs(before: windowsBefore).first
			guard let sheet else { return false }

			return isAbove(sheet, panel: panel)
		}
		guard let sheet else { throw HandCheckSmoke.Failure("the sheet went away") }
		print("\(marker) sheet is a child of the panel, in front of it")

		// At the top of the page, centred, as Chromium places a page's dialog in its own windows.
		let page = panel.contentLayoutRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
		guard
			abs(sheet.frame.midX - page.midX) <= 2,
			sheet.frame.maxY <= page.maxY + 1,
			sheet.frame.maxY >= page.minY
		else {
			throw HandCheckSmoke.Failure("the sheet isn't at the top of the page: sheet=\(sheet.frame) page=\(page)")
		}
		print("\(marker) sheet at the top of the page")

		// It follows the panel: AppKit moves a child window with its parent.
		let offset = CGPoint(x: sheet.frame.minX - panel.frame.minX, y: sheet.frame.minY - panel.frame.minY)
		panel.setFrameOrigin(.init(x: panel.frame.minX + 40, y: panel.frame.minY - 40))
		try await HandCheckSmoke.wait(
			"the sheet moves with the panel",
			seconds: 5,
			context: { "sheet=\(sheet.frame) panel=\(panel.frame)" }
		) {
			abs(sheet.frame.minX - panel.frame.minX - offset.x) <= 1
			&& abs(sheet.frame.minY - panel.frame.minY - offset.y) <= 1
			&& isAbove(sheet, panel: panel)
		}
		print("\(marker) sheet moves with the panel")

		// #8's HTTP sign-in sheet is attached to the panel too.
		if checksHttpSignIn {
			let signIn = OvernightHandCheck.fixture("http-auth/cancel", baseURL: baseURL)
			try await engine.client.command(little.tab.id, .navigate(signIn))
			try await HandCheckSmoke.wait(
				"the sign-in sheet shows on Little Arx",
				seconds: 20,
				context: {
					"prompt=\(String(describing: store.pageSignIn?.prompt)) window=\(String(describing: store.pageSignIn?.windowID)) "
					+ "attached=\(panel.attachedSheet != nil) dialogs=\(dialogs(before: windowsBefore).count)"
				}
			) {
				store.pageSignIn?.windowID == id && panel.attachedSheet != nil && dialogs(before: windowsBefore).isEmpty
			}
			store.send(.pageSignIn(.ui(.cancelButtonTapped)))
			try await HandCheckSmoke.wait("the sign-in sheet goes", seconds: 10) {
				store.pageSignIn == nil && panel.attachedSheet == nil
			}
			print("\(marker) sign-in sheet attached to Little Arx")
		}

		// Closing the Little Arx ends the request, and its sheet goes with it.
		store.send(.littleWindows(.element(id: id, action: .ui(.close))))
		try await HandCheckSmoke.wait(
			"the sheet closes with Little Arx",
			seconds: 10,
			context: { "littleArx=\(store.littleWindows[id: id] != nil) dialogs=\(dialogs(before: windowsBefore).count)" }
		) {
			store.littleWindows[id: id] == nil && dialogs(before: windowsBefore).isEmpty
		}
		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	/// The fixture page, on `localhost` rather than the runner's `127.0.0.1`.
	private static func page(baseURL: URL) -> URL {
		let url = OvernightHandCheck.fixture("passkey-sheet.html", baseURL: baseURL)
		guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }

		parts.host = "localhost"
		return parts.url ?? url
	}

	private static func title(store: StoreOf<AppFeature>, id: UUID) -> String {
		store.littleWindows[id: id]?.viewer.navigation.title ?? "-"
	}

	/// Chromium's views windows that are new since the phase started and on screen.
	private static func dialogs(before: Set<ObjectIdentifier>) -> [NSWindow] {
		NSApp.windows.filter { window in
			!before.contains(ObjectIdentifier(window))
			&& window.isVisible
			&& String(describing: type(of: window)).contains("NativeWidgetMacNSWindow")
		}
	}

	/// A child of the panel, at its level or higher, and in front of it in the window list.
	private static func isAbove(_ sheet: NSWindow, panel: NSWindow) -> Bool {
		let order = NSWindow.windowNumbers(options: []) ?? []
		guard
			let sheetIndex = order.firstIndex(of: NSNumber(value: sheet.windowNumber)),
			let panelIndex = order.firstIndex(of: NSNumber(value: panel.windowNumber))
		else { return false }

		return sheet.parent === panel && sheet.level >= panel.level && sheetIndex < panelIndex
	}

	private static func context(
		panel: NSWindow,
		before: Set<ObjectIdentifier>,
		store: StoreOf<AppFeature>,
		id: UUID
	) -> String {
		let order = NSWindow.windowNumbers(options: []) ?? []
		let panelIndex = order.firstIndex(of: NSNumber(value: panel.windowNumber)).map(String.init) ?? "-"
		let sheets = dialogs(before: before).map { window in
			let index = order.firstIndex(of: NSNumber(value: window.windowNumber)).map(String.init) ?? "-"
			return "{level=\(window.level.rawValue) parent=\(window.parent === panel ? "panel" : String(describing: window.parent.map { type(of: $0) })) "
			+ "order=\(index) frame=\(window.frame)}"
		}
		return "title=\(title(store: store, id: id)) panelLevel=\(panel.level.rawValue) panelOrder=\(panelIndex) "
		+ "panelFrame=\(panel.frame) sheets=\(sheets)"
	}
}
#endif
