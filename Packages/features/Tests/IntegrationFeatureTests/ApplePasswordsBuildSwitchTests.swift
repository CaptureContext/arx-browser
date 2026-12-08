@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import Foundation
import SettingsFeature
import Testing
import _ComposableArchitecture

/// DEV-1487: the Apple Passwords experiment is in a build only when `ARX_APW_EXPERIMENT=1` set it.
/// These run in both kinds of build, each checking its own.
@MainActor
@Suite
internal struct ApplePasswordsBuildSwitchTests {
	/// The autofill list subscribes to the engine's sign-in asks, which registers Arx as the engine's
	/// sign-in provider (`ArxEngineSetSignInProvider`), only in experiment builds.
	@Test
	internal func onlyAnExperimentBuildRegistersASignInProvider() async {
		let organization = IntegrationFeatureTests().fixture()
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		let subscriptions = LockIsolated(0)
		var client: BrowserEngineClient = .init(status: { .notIntegrated })
		client.autofillEvents = { .finished }
		client.signInEvents = {
			subscriptions.withValue { $0 += 1 }
			return .finished
		}

		let dropdown = AutofillDropdown(store: store, client: client, view: { _ in nil })
		dropdown.start()
		defer { dropdown.stop() }
		for _ in 0 ..< 20 { await Task.yield() }

		#if APPLE_PASSWORDS_EXPERIMENT
		#expect(subscriptions.value == 1)
		#else
		#expect(subscriptions.value == 0)
		#endif
	}

	/// A build without the experiment reads Apple Passwords, saved app-wide by an experiment build,
	/// as the default choice, and doesn't offer it in Settings.
	@Test
	internal func aBuildWithoutTheExperimentFallsBackFromApplePasswords() {
		let defaults = UserDefaults(suiteName: "ApplePasswordsBuildSwitchTests.\(UUID().uuidString)")!
		defaults.set("applePasswords", forKey: "autofillSource")
		withDependencies {
			$0.defaultAppStorage = defaults
		} operation: {
			@Shared(.autofillSource) var autofill: AutofillSource
			#if APPLE_PASSWORDS_EXPERIMENT
			#expect(autofill.rawValue == "applePasswords")
			#else
			#expect(autofill == .default)
			#expect(!AutofillSource.allCases.map(\.rawValue).contains("applePasswords"))
			#endif
		}
	}
}
