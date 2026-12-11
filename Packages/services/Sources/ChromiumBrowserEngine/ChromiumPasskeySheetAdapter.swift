import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import Foundation

extension ChromiumBrowserEngine {
	/// DEV-1442, DEV-1488. Passkey sheets for the app to draw, and where passkey requests go. The
	/// engine shows Chrome's own dialog until someone listens to `events`.
	public var passkeySheets: BrowserPasskeySheetClient {
		.init(
			events: { [self] in passkeySheetEvents() },
			act: { [self] id, token, revision, action in
				guard let page = chromiumPage(id) else { return false }
				return runtime.actOnPasskeySheet(on: page, token: token, revision: revision, action: Self.action(action))
			},
			setSource: { [self] source in
				runtime.setPasskeySource(Self.source(source))
			}
		)
	}

	private func passkeySheetEvents() -> AsyncStream<BrowserPasskeySheetEvent> {
		let (stream, continuation) = AsyncStream<BrowserPasskeySheetEvent>.makeStream()
		runtime.observePasskeySheets { [weak self] page, token, isOpen in
			guard let self, let tabID = self.tabID(ofChromiumPage: page) else {
				// A request for a page no tab shows has nobody to answer it.
				if isOpen { self?.runtime.actOnPasskeySheet(on: page, token: token, revision: 0, action: .cancel) }
				return
			}
			let sheet = isOpen ? self.runtime.passkeySheet(on: page).flatMap(Self.sheet) : nil
			// A sheet that's gone between the notice and the read is closed.
			continuation.yield(.init(tabID: tabID, sheet: sheet))
		}
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.runtime.observePasskeySheets(nil) }
		}
		return stream
	}

	internal static func sheet(_ native: ChromiumPasskeySheet) -> BrowserPasskeySheet? {
		.init(
			token: native.token,
			revision: native.revision,
			// A step a later engine adds still shows its text and buttons, so its request never
			// waits without a sheet.
			step: BrowserPasskeySheet.Step(rawValue: native.step) ?? .message,
			stage: native.stage,
			site: native.site,
			isCreating: native.create,
			title: native.title,
			message: native.description,
			details: native.details,
			error: native.error,
			hint: native.hint,
			isBusy: native.busy,
			acceptTitle: native.accept.isEmpty ? nil : native.accept,
			acceptIsEnabled: native.acceptEnabled,
			cancelTitle: native.cancel.isEmpty ? nil : native.cancel,
			backTitle: native.back.isEmpty ? nil : native.back,
			mechanisms: native.mechanisms.map { mechanism in
				.init(
					name: mechanism.name,
					detail: mechanism.detail,
					kind: BrowserPasskeySheet.Mechanism.Kind(rawValue: mechanism.kind) ?? .other
				)
			},
			priority: native.mechanisms.indices.contains(native.priority) ? native.priority : nil,
			accounts: native.accounts.map { .init(name: $0.name, displayName: $0.displayName) },
			phoneCode: native.qr.isEmpty ? nil : native.qr,
			acceptsSecurityKey: native.securityKey,
			pin: native.pin.map { pin in
				.init(
					mode: BrowserPasskeySheet.Pin.Mode(rawValue: pin.mode) ?? .entry,
					minimumLength: max(pin.minimumLength, 1),
					attemptsLeft: pin.attempts >= 0 ? pin.attempts : nil
				)
			}
		)
	}

	internal static func action(_ action: BrowserPasskeySheetAction) -> ChromiumPasskeySheetAction {
		switch action {
		case .cancel: .cancel
		case .accept: .accept
		case .back: .back
		case let .chooseMechanism(index): .chooseMechanism(index)
		case let .chooseAccount(index): .chooseAccount(index)
		case let .enterPin(pin, confirmation): .enterPin(pin, confirmation: confirmation)
		}
	}

	/// DEV-1492: each profile's sign-in route. An engine without routes gets the app-wide passkey
	/// source alone, and its autofill list offers everything.
	public var signInRoutes: BrowserSignInRoutesClient {
		.init(apply: { [self] fallback, profiles in
			guard runtime.supportsSignInRoutes else {
				runtime.setPasskeySource(Self.source(fallback.passkeys))
				return
			}

			runtime.setSignInRoute(
				profileKey: nil,
				passkeys: Self.source(fallback.passkeys),
				suggestions: Self.suggestions(fallback.suggestions)
			)
			for (id, route) in profiles {
				runtime.setSignInRoute(
					// The engine names profile folders as downloads do: "" for the first profile.
					profileKey: id.chromiumProfile(legacy: legacyProfileID)?.uuidString.lowercased() ?? "",
					passkeys: Self.source(route.passkeys),
					suggestions: Self.suggestions(route.suggestions)
				)
			}
		})
	}

	internal static func suggestions(_ suggestions: BrowserSignInSuggestions) -> ChromiumSignInSuggestions {
		.init(rawValue: suggestions.rawValue)
	}

	internal static func source(_ source: PasskeySource) -> ChromiumPasskeySource {
		switch source {
		case .alwaysAsk: .alwaysAsk
		case .applePasswords: .applePasswords
		case .chromium: .chromium
		}
	}
}
