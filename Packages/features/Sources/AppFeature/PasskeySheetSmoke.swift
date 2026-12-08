#if DEBUG
import AppKit
import ChromiumBrowserEngine
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `passkey-sheet` phase (the passkey QR behind Little Arx issue, #9),
/// run only when the runner sets `ARX_PASSKEY_SHEET_SMOKE` (`Scripts/core/passkey_sheet_smoke.py`).
///
/// A local page in a new Little Arx asks for a passkey with `navigator.credentials.get`, allowing
/// one made-up credential over the hybrid transport, the phone and QR code route. Since DEV-1442
/// the request shows Arx's own passkey sheet, a window sheet on the Little Arx panel, and
/// Chromium's views dialog never opens. The phase checks that the sheet is attached to the panel,
/// and that it's still there after the panel is ordered out and back (DEV-1482: ConsentHost used
/// to close Chromium's dialog when the page stopped counting as visible). No authenticator
/// answers and no account is used: closing the Little Arx ends the request.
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

		// Arx's own sheet (DEV-1442), attached to the page's Little Arx; Chromium's views dialog
		// never shows.
		try await HandCheckSmoke.wait(
			"Arx's passkey sheet attaches to Little Arx",
			seconds: 20,
			context: { context(panel: panel, before: windowsBefore, store: store, id: id) }
		) {
			store.passkeySheet?.windowID == id && panel.attachedSheet != nil && dialogs(before: windowsBefore).isEmpty
		}
		guard let token = store.passkeySheet?.id else { throw HandCheckSmoke.Failure("the sheet went away") }
		print("\(marker) sheet attached to the panel")

		// DEV-1482: the page stops counting as visible while the panel is ordered out. Chromium's
		// web-modal dialog was closed then and the request waited with no sheet; Arx's stays.
		panel.orderOut(nil)
		try await Task.sleep(for: .seconds(1))
		panel.makeKeyAndOrderFront(nil)
		try await HandCheckSmoke.wait(
			"the sheet is still there after the panel was hidden",
			seconds: 10,
			context: { context(panel: panel, before: windowsBefore, store: store, id: id) }
		) {
			store.passkeySheet?.id == token && panel.attachedSheet != nil
			&& title(store: store, id: id) == "Arx passkey pending"
		}
		print("\(marker) sheet stays while the page is hidden")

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
				// Navigating ends the passkey request, and its sheet with it.
				store.passkeySheet == nil && store.pageSignIn?.windowID == id && panel.attachedSheet != nil
				&& dialogs(before: windowsBefore).isEmpty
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
			store.littleWindows[id: id] == nil && store.passkeySheet == nil && dialogs(before: windowsBefore).isEmpty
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
		+ "panelFrame=\(panel.frame) arxSheet=\(String(describing: store.passkeySheet?.sheet.stage)) "
		+ "attached=\(panel.attachedSheet != nil) chromiumSheets=\(sheets)"
	}
}
#endif
