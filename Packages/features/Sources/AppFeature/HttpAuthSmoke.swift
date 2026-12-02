#if DEBUG
import AppKit
import BrowserCore
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `http-auth` phase (#8), run only when the runner sets
/// `ARX_HTTP_AUTH_SMOKE` (`Scripts/core/http_auth_smoke.py`).
///
/// `/http-auth/basic` on the runner's loopback server answers 401 with `WWW-Authenticate: Basic
/// realm="Arx smoke"`. The phase opens it in a new tab and checks that the prompt is Arx's sheet
/// on the main window, showing the realm; that a wrong password brings a new prompt back; that
/// the right one loads the protected page. Then `/http-auth/cancel`, which never signs in, gets
/// Cancel, and the tab shows the server's own 401 page.
@MainActor
internal enum HttpAuthSmoke {
	private static let marker: String = "ARX_HTTP_AUTH_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		window: NSWindow,
		baseURL: URL
	) async throws {
		var tabs: [BrowserCore.Tab.ID] = []
		defer {
			if store.pageSignIn != nil { store.send(.pageSignIn(.ui(.cancelButtonTapped))) }
			for tab in tabs where store.main.sidebar.organization.tabs[id: tab] != nil {
				store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
			}
		}

		// The protected page's prompt is Arx's sheet on the main window.
		try open(OvernightHandCheck.fixture("http-auth/basic", baseURL: baseURL), store: store)
		try await HandCheckSmoke.wait(
			"the sign-in sheet shows",
			seconds: 20,
			context: { context(store: store, window: window) }
		) {
			store.pageSignIn?.prompt.realm == "Arx smoke"
			&& store.pageSignIn?.windowID == store.main.id
			&& window.attachedSheet != nil
		}
		guard let first = store.pageSignIn else { throw HandCheckSmoke.Failure("the sheet went away") }
		tabs.append(first.tabID)
		guard first.prompt.scheme == "basic", !first.prompt.isProxy, first.prompt.host.contains("127.0.0.1")
		else { throw HandCheckSmoke.Failure("unexpected prompt: \(first.prompt)") }
		print("\(marker) sheet shown")

		// A wrong password: the server answers 401 again, and a new prompt comes up.
		store.send(.pageSignIn(.ui(.usernameChanged("arx"))))
		store.send(.pageSignIn(.ui(.passwordChanged("wrong"))))
		store.send(.pageSignIn(.ui(.signInButtonTapped)))
		try await HandCheckSmoke.wait("a new prompt follows the wrong password", seconds: 20) {
			store.pageSignIn.map { $0.id != first.id && $0.tabID == first.tabID } ?? false
		}
		print("\(marker) wrong password asked again")

		store.send(.pageSignIn(.ui(.usernameChanged("arx"))))
		store.send(.pageSignIn(.ui(.passwordChanged("kumquat"))))
		store.send(.pageSignIn(.ui(.signInButtonTapped)))
		try await HandCheckSmoke.wait(
			"the protected page loads",
			seconds: 20,
			context: { context(store: store, window: window) }
		) {
			store.pageSignIn == nil && store.main.viewer.item.navigation.title == "Arx HTTP auth signed in"
		}
		print("\(marker) signed in")

		// Cancel shows the server's own page, as Chromium's dialog did.
		try open(OvernightHandCheck.fixture("http-auth/cancel", baseURL: baseURL), store: store)
		try await HandCheckSmoke.wait("the second sheet shows", seconds: 20) {
			store.pageSignIn?.prompt.realm == "Arx smoke cancel" && window.attachedSheet != nil
		}
		if let tab = store.pageSignIn?.tabID { tabs.append(tab) }
		store.send(.pageSignIn(.ui(.cancelButtonTapped)))
		try await HandCheckSmoke.wait(
			"the server's 401 page shows",
			seconds: 20,
			context: { context(store: store, window: window) }
		) {
			store.pageSignIn == nil
			&& window.attachedSheet == nil
			&& store.main.viewer.item.navigation.title == "Arx HTTP auth refused"
		}
		print("\(marker) cancel showed the server's page")
		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	/// Opens `url` in a new tab from the command bar, as typing an address does.
	private static func open(
		_ url: URL,
		store: StoreOf<AppFeature>
	) throws {
		store.send(.main(.ui(.openCommand(.newTab))))
		guard store.main.commandBar.isPresented else { throw HandCheckSmoke.Failure("the command bar didn't open") }
		store.send(.main(.commandBar(.ui(.queryChanged(url.absoluteString)))))
		store.send(.main(.commandBar(.ui(.selected("destination")))))
	}

	private static func context(
		store: StoreOf<AppFeature>,
		window: NSWindow
	) -> String {
		let navigation = store.main.viewer.item.navigation
		return "prompt=\(String(describing: store.pageSignIn?.prompt)) sheet=\(window.attachedSheet != nil) "
		+ "title=\(navigation.title) url=\(navigation.url?.absoluteString ?? "-")"
	}
}
#endif
