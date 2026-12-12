import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import OSLog
import _ComposableArchitecture

/// Sign-in lists and Arx's key, in the unified log (DEV-1487): one line per decision, counts and
/// reasons only. Never a URL, host, field value or account name.
/// `log show --predicate 'subsystem == "dev.capturecontext.arx" && category == "SignIn"'`
internal let signInLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "SignIn")

/// Arx as the engine's sign-in provider (DEV-1487), in every build.
///
/// Subscribing to the engine's sign-in events registers Arx as its provider
/// (`ArxEngineSetSignInProvider`). The engine then draws Arx's key beside a sign-in field an extension
/// such as iCloud Passwords owns, where the profile's sources leave Arx something to offer, and asks
/// the provider for rows of its own for each sign-in field. Max: the key is a regular feature; only
/// the Apple Passwords source and pairing are the experiment. So experiment builds hand the asks,
/// picks and the password step to ``ApplePasswordsAutofill``, and other builds answer every ask with
/// no rows, which leaves the engine's own list as it is.
@MainActor
internal final class SignInProvider {
	private let client: BrowserEngineClient
	private var task: Task<Void, Never>?

	/// Arx's key at a field an extension owns comes and goes; the autofill list shows it.
	internal var key: @MainActor (BrowserCore.Tab.ID, _ request: UInt64, _ field: CGRect?, _ isRightToLeft: Bool) -> Void = { _, _, _, _ in }

	#if APPLE_PASSWORDS_EXPERIMENT
	private let applePasswords: ApplePasswordsAutofill

	/// The tab's page, for showing a filled strong password over it (DEV-1531).
	internal var pageView: @MainActor (BrowserCore.Tab.ID) -> NSView? {
		get { applePasswords.pageView }
		set { applePasswords.pageView = newValue }
	}
	#endif

	internal init(
		store: StoreOf<AppFeature>,
		client: BrowserEngineClient,
		window: @escaping @MainActor (BrowserCore.Tab.ID) -> NSWindow?
	) {
		self.client = client
		#if APPLE_PASSWORDS_EXPERIMENT
		self.applePasswords = ApplePasswordsAutofill(store: store, client: client, window: window)
		#else
		_ = store
		_ = window
		#endif
	}

	internal func start() {
		guard task == nil else { return }

		let events = client.signInEvents()
		#if APPLE_PASSWORDS_EXPERIMENT
		applePasswords.start()
		#endif
		task = Task { @MainActor [weak self] in
			for await event in events {
				guard !Task.isCancelled else { break }
				self?.receive(event)
			}
		}
	}

	internal func stop() {
		task?.cancel()
		task = nil
		#if APPLE_PASSWORDS_EXPERIMENT
		applePasswords.stop()
		#endif
	}

	internal func receive(_ event: BrowserSignInEvent) {
		switch event {
		case let .key(tabID, request, field, rtl, reason):
			signInLog.notice("key: \(field == nil ? "hidden" : "shown", privacy: .public) (\(reason ?? "-", privacy: .public)), request \(request, privacy: .public)")
			key(tabID, request, field, rtl)

		case let .keyClicked(_, request, reason):
			signInLog.notice("key: click found \(reason, privacy: .public), request \(request, privacy: .public)")

		case let .refreshed(_, request, reason):
			signInLog.notice("refresh: \(reason, privacy: .public), request \(request, privacy: .public)")

		case let .ask(tabID, request, _, _, _):
			#if APPLE_PASSWORDS_EXPERIMENT
			applePasswords.receive(event)
			#else
			// No rows of Arx's own: the engine's list stays as Chromium makes it.
			_ = client.answerSignIn(tabID, request, [])
			#endif

		case .focused, .picked:
			#if APPLE_PASSWORDS_EXPERIMENT
			applePasswords.receive(event)
			#endif
		}
	}
}
