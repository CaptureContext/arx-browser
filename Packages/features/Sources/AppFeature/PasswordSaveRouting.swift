import BrowserEngineClient
import Foundation
import _ComposableArchitecture

#if APPLE_PASSWORDS_EXPERIMENT
import OSLog
import PasswordsHelperClient
#endif

/// Decides where a password the engine offers to save goes (DEV-1524).
///
/// In Apple Passwords experiment builds, a submission in a tab that holds a strong password Arx filled
/// from Apple Passwords, on the same host, saves it there: the helper asks the person in its own
/// alert, and Arx's own save sheet stays away, so one submission makes one offer. Everything else
/// goes to Arx's sheet, which saves to the profile's own store.
internal struct PasswordSaveRouting: Sendable {
	/// Takes the offer away from Arx's sheet. True when it was routed elsewhere; the caller then
	/// answers the engine with Not Now.
	internal var takes: @Sendable (BrowserPasswordSaveOffer) async -> Bool

	internal init(takes: @escaping @Sendable (BrowserPasswordSaveOffer) async -> Bool) {
		self.takes = takes
	}

	/// The helper's `site` for an origin: the host, with the port when there is one.
	internal static func site(of origin: String) -> String? {
		guard
			let components = URLComponents(string: origin),
			let host = components.host?.lowercased(),
			!host.isEmpty
		else { return nil }

		return components.port.map { "\(host):\($0)" } ?? host
	}
}

extension PasswordSaveRouting: DependencyKey {
	internal static var liveValue: Self {
		#if APPLE_PASSWORDS_EXPERIMENT
		.init { offer in
			@Dependency(\.passwordsHelper)
			var helper

			// Only a tab holding Arx's strong password for this host is routed; nothing else reaches the helper.
			guard
				let site = Self.site(of: offer.origin),
				await GeneratedPasswords.shared.holds(for: offer)
			else { return false }
			if offer.username.isEmpty {
				let savesWithoutUsername = (try? await helper.capabilities().savesWithoutUsername) ?? false
				guard savesWithoutUsername else {
					helperSaveLog.notice("save: no user name, left to Arx's own sheet")
					return false
				}
			}
			guard let generated = await GeneratedPasswords.shared.take(for: offer) else { return false }

			let password = generated.password
			let username = offer.username
			Task.detached {
				do {
					try await helper.save(site, username, password)
					helperSaveLog.notice("save: sent to Apple Passwords, update \(offer.isUpdate, privacy: .public)")
				} catch {
					helperSaveLog.error("save: Apple Passwords didn't take it: \(String(describing: error), privacy: .public)")
				}
			}
			return true
		}
		#else
		.init { _ in false }
		#endif
	}

	internal static var testValue: Self {
		.init { _ in false }
	}
}

extension DependencyValues {
	internal var passwordSaveRouting: PasswordSaveRouting {
		get { self[PasswordSaveRouting.self] }
		set { self[PasswordSaveRouting.self] = newValue }
	}
}

#if APPLE_PASSWORDS_EXPERIMENT
private let helperSaveLog = Logger(subsystem: "dev.capturecontext.arx", category: "ApplePasswords")
#endif
