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
	/// Every build registers Arx as the engine's sign-in provider by subscribing to its sign-in
	/// events (`ArxEngineSetSignInProvider`): Arx's key is a regular feature (Max, DEV-1487). Only an
	/// experiment build answers with rows of its own; a normal build answers every ask with none, and
	/// still passes the key on.
	@Test
	internal func everyBuildRegistersASignInProviderAndOnlyTheExperimentAnswersRows() async {
		let organization = IntegrationFeatureTests().fixture()
		let tab = organization.tabs[0]
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		let subscriptions = LockIsolated(0)
		let answers = LockIsolated<[(UInt64, Int)]>([])
		let (events, continuation) = AsyncStream<BrowserSignInEvent>.makeStream()
		var client: BrowserEngineClient = .init(status: { .notIntegrated })
		client.autofillEvents = { .finished }
		client.signInEvents = {
			subscriptions.withValue { $0 += 1 }
			return events
		}
		client.answerSignIn = { _, request, rows in
			answers.withValue { $0.append((request, rows.count)) }
			return true
		}

		let dropdown = AutofillDropdown(store: store, client: client, view: { _ in nil })
		dropdown.start()
		defer { dropdown.stop() }
		for _ in 0 ..< 20 { await Task.yield() }
		#expect(subscriptions.value == 1)

		#if !APPLE_PASSWORDS_EXPERIMENT
		continuation.yield(.ask(tab.id, request: 7, site: "example.com", field: .username, typed: ""))
		for _ in 0 ..< 50 where answers.value.isEmpty { await Task.yield() }
		#expect(answers.value.map(\.0) == [7])
		#expect(answers.value.map(\.1) == [0])
		#else
		_ = tab
		#endif
		continuation.finish()
	}

	/// The key reaches the autofill list's key button in every build (Max, DEV-1487).
	@Test
	internal func theKeyReachesTheListInEveryBuild() {
		let organization = IntegrationFeatureTests().fixture()
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		let provider = SignInProvider(store: store, client: .init(status: { .notIntegrated }), window: { _ in nil })
		var keys: [(UInt64, Bool)] = []
		provider.key = { _, request, field, _ in keys.append((request, field != nil)) }
		let tab = organization.tabs[0].id
		provider.receive(.key(tab, request: 3, field: CGRect(x: 0, y: 0, width: 200, height: 24), isRightToLeft: false, reason: nil))
		provider.receive(.key(tab, request: 3, field: nil, isRightToLeft: false, reason: "blur"))
		#expect(keys.map(\.0) == [3, 3])
		#expect(keys.map(\.1) == [true, false])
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
