import BrowserCore
import BrowserEngineClient
import Foundation
import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// Arx's own passkey sheet (DEV-1442) and the Passkeys setting (DEV-1488). The engine is faked:
/// no authenticator, real or virtual, takes part.
@Suite(.dependencies)
@MainActor
internal struct PasskeySheetTests {
	private static let tab = BrowserCore.Tab.ID(rawValue: UUID(3))

	private static func mechanisms(token: UInt64 = 7, revision: UInt64 = 1) -> BrowserPasskeySheet {
		.init(
			token: token,
			revision: revision,
			step: .mechanisms,
			stage: "kMechanismSelection",
			site: "example.com",
			title: "Choose how to sign in to example.com",
			cancelTitle: "Cancel",
			mechanisms: [
				.init(name: "Apple Passwords", kind: .applePasswords),
				.init(name: "Use a phone, tablet, or security key", kind: .phone),
			]
		)
	}

	private static func pin(token: UInt64 = 7, revision: UInt64 = 2, mode: BrowserPasskeySheet.Pin.Mode) -> BrowserPasskeySheet {
		.init(
			token: token,
			revision: revision,
			step: .pin,
			stage: "kClientPinEntry",
			title: "Enter your security key PIN",
			acceptTitle: "Next",
			cancelTitle: "Cancel",
			pin: .init(mode: mode, minimumLength: 4)
		)
	}

	private static func state() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.main.viewer.item.tab = organization.tabs[id: tab]
		return state
	}

	@Test
	internal func aShownTabsRequestOpensTheSheetAndAChosenRouteAnswersTheStepItSaw() async throws {
		let actions = LockIsolated<[(UInt64, UInt64, BrowserPasskeySheetAction)]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, token, revision, action in
				actions.withValue { $0.append((token, revision, action)) }
				return true
			}
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.mechanisms()))))
		#expect(store.state.passkeySheet?.windowID == store.state.main.id)

		await store.send(.passkeySheet(.ui(.mechanismTapped(1))))
		await store.send(.passkeySheet(.ui(.mechanismTapped(9))))
		#expect(actions.value.map(\.2) == [.chooseMechanism(1)])
		#expect(actions.value.map(\.1) == [1])

		// The next step of the same request replaces the sheet's content, not the sheet.
		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.pin(mode: .entry)))))
		#expect(store.state.passkeySheet?.sheet.step == .pin)

		// Choosing Apple Passwords moves the request to macOS's prompt: the engine closes the sheet.
		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: nil))))
		#expect(store.state.passkeySheet == nil)
	}

	/// DEV-1482: the sheet belongs to the window, not to the page's web-modal dialogs, so only
	/// the engine ending the request or the person cancelling closes it. Another tab's request
	/// waits for nobody: it's cancelled at once, as device choosers are.
	private static func chooser(_ kinds: [BrowserPasskeySheet.Mechanism.Kind], token: UInt64 = 7) -> BrowserPasskeySheet {
		var sheet = mechanisms(token: token)
		sheet.mechanisms = kinds.map { .init(name: "\($0)", kind: $0) }
		return sheet
	}

	private static func qrCode(token: UInt64 = 7) -> BrowserPasskeySheet {
		.init(
			token: token,
			revision: 2,
			step: .phone,
			stage: "kCableV2QRCode",
			site: "example.com",
			cancelTitle: "Cancel",
			backTitle: "Back",
			phoneCode: "FIDO:/0123456789"
		)
	}

	/// Max (DEV-1487): a chooser whose one way is a phone, tablet or security key isn't shown. Arx
	/// picks it, the sheet opens on its step, and that step has no Back: Cancel ends the request.
	@Test(arguments: [BrowserPasskeySheet.Mechanism.Kind.phone, .securityKey])
	internal func aLoneWayToSignInOpensItsStepDirectly(kind: BrowserPasskeySheet.Mechanism.Kind) async throws {
		let actions = LockIsolated<[BrowserPasskeySheetAction]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, _, _, action in
				actions.withValue { $0.append(action) }
				return true
			}
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.chooser([kind])))))
		#expect(actions.value == [.chooseMechanism(0)])
		#expect(store.state.passkeySheet == nil)

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.qrCode()))))
		#expect(store.state.passkeySheet?.sheet.step == .phone)
		#expect(store.state.passkeySheet?.skippedChooser == true)

		// No way back to a chooser that was never shown.
		await store.send(.passkeySheet(.ui(.backButtonTapped)))
		#expect(actions.value == [.chooseMechanism(0)])

		await store.send(.passkeySheet(.ui(.cancelButtonTapped)))
		await store.receive(\.passkeySheet.delegate.dismissed)
		#expect(actions.value == [.chooseMechanism(0), .cancel])
		#expect(store.state.passkeySheet == nil)
	}

	/// Two ways or more, or one that signs in at once, keep the chooser for the person.
	@Test(arguments: [
		[BrowserPasskeySheet.Mechanism.Kind.applePasswords, .phone],
		[.phone, .securityKey],
		[.applePasswords],
	])
	internal func aChoiceKeepsTheChooser(kinds: [BrowserPasskeySheet.Mechanism.Kind]) async throws {
		let actions = LockIsolated<[BrowserPasskeySheetAction]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, _, _, action in
				actions.withValue { $0.append(action) }
				return true
			}
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.chooser(kinds)))))
		#expect(actions.value.isEmpty)
		#expect(store.state.passkeySheet?.sheet.step == .mechanisms)
		#expect(store.state.passkeySheet?.skippedChooser == false)
	}

	/// Should the engine refuse Arx's pick, the chooser shows after all.
	@Test
	internal func aRefusedPickShowsTheChooser() async throws {
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, _, _, _ in false }
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.chooser([.phone])))))
		#expect(store.state.passkeySheet?.sheet.step == .mechanisms)
		#expect(store.state.passkeySheet?.skippedChooser == false)
	}

	@Test
	internal func onlyTheEngineOrThePersonClosesTheSheet() async throws {
		let actions = LockIsolated<[(BrowserCore.Tab.ID, BrowserPasskeySheetAction)]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { tab, _, _, action in
				actions.withValue { $0.append((tab, action)) }
				return true
			}
		}
		store.exhaustivity = .off
		let other = BrowserCore.Tab.ID(rawValue: UUID(4))

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.mechanisms()))))
		await store.send(.passkeySheets(.changed(.init(tabID: other, sheet: Self.mechanisms(token: 8)))))
		#expect(store.state.passkeySheet?.tabID == Self.tab)
		#expect(actions.value.map(\.0) == [other])
		#expect(actions.value.map(\.1) == [.cancel])

		// Another tab's request ending leaves this one's sheet alone.
		await store.send(.passkeySheets(.changed(.init(tabID: other, sheet: nil))))
		#expect(store.state.passkeySheet?.tabID == Self.tab)
	}

	@Test
	internal func cancelClosesTheSheetAndTheRequestsLastChangesDontBringItBack() async throws {
		let actions = LockIsolated<[BrowserPasskeySheetAction]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, _, _, action in
				actions.withValue { $0.append(action) }
				return true
			}
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.mechanisms()))))
		await store.send(.passkeySheet(.ui(.cancelButtonTapped)))
		await store.receive(\.passkeySheet.delegate.dismissed)
		#expect(store.state.passkeySheet == nil)
		#expect(actions.value == [.cancel])

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.mechanisms(revision: 2)))))
		#expect(store.state.passkeySheet == nil)
		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: nil))))
		#expect(store.state.dismissedPasskeySheet == nil)

		// The page's next request opens a sheet again.
		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.mechanisms(token: 9)))))
		#expect(store.state.passkeySheet?.sheet.token == 9)
	}

	@Test
	internal func aNewPinIsAskedTwiceAndNeverKeptAfterItsSent() async throws {
		let actions = LockIsolated<[BrowserPasskeySheetAction]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { _, _, _, action in
				actions.withValue { $0.append(action) }
				return true
			}
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.changed(.init(tabID: Self.tab, sheet: Self.pin(mode: .setup)))))
		#expect(store.state.passkeySheet?.asksToConfirmPin == true)
		await store.send(.passkeySheet(.ui(.pinChanged("1234"))))
		await store.send(.passkeySheet(.ui(.pinConfirmationChanged("1243"))))
		await store.send(.passkeySheet(.ui(.acceptButtonTapped)))
		#expect(actions.value.isEmpty)

		await store.send(.passkeySheet(.ui(.pinConfirmationChanged("1234"))))
		await store.send(.passkeySheet(.ui(.acceptButtonTapped)))
		await store.receive(\.passkeySheet.ui.pinSubmitted)
		#expect(actions.value == [.enterPin("1234", confirmation: "1234")])
		#expect(store.state.passkeySheet?.pin == "")
		#expect(store.state.passkeySheet?.pinConfirmation == "")
	}

	@Test
	internal func aRequestNobodyCanSeeIsCancelledAtOnce() async throws {
		let actions = LockIsolated<[(BrowserCore.Tab.ID, BrowserPasskeySheetAction)]>([])
		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.act = { tab, _, _, action in
				actions.withValue { $0.append((tab, action)) }
				return true
			}
		}
		store.exhaustivity = .off
		let hidden = BrowserCore.Tab.ID(rawValue: UUID(4))

		await store.send(.passkeySheets(.changed(.init(tabID: hidden, sheet: Self.mechanisms()))))
		#expect(store.state.passkeySheet == nil)
		#expect(actions.value.map(\.0) == [hidden])
		#expect(actions.value.map(\.1) == [.cancel])
	}

	@Test
	internal func theSavedSignInChoicesReachTheEngineAtLaunchAndOnEveryChange() async throws {
		let applied = LockIsolated<[(BrowserSignInRoute, [Profile.ID: BrowserSignInRoute])]>([])
		let work = Profile.ID(rawValue: UUID())
		@Shared(.autofillSource) var autofill: AutofillSource
		@Shared(.passkeySource) var passkeys: PasskeySource
		@Shared(.signInOverrides) var overrides: SignInOverrides
		$autofill.withLock { $0 = .auto }
		$passkeys.withLock { $0 = .applePasswords }
		$overrides.withLock { $0[work].autofill = .chromium }

		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.signInRoutes.apply = { fallback, profiles in applied.withValue { $0.append((fallback, profiles)) } }
			$0.passkeySheets.events = { .finished }
		}
		store.exhaustivity = .off

		// At launch: the app's choices for every profile, and the work profile's own Autofill.
		await store.send(.passkeySheets(.observe))
		#expect(applied.value.count == 1)
		let chromium = SignInSources(.chromium).engineSuggestions
		#expect(applied.value.last?.0 == .init(passkeys: .applePasswords, suggestions: SignInSources(.auto).engineSuggestions))
		#expect(applied.value.last?.1 == [work: .init(passkeys: .applePasswords, suggestions: chromium)])

		// The work profile's passkeys go to Chromium; the app's choice stays.
		await store.send(.settings(.generalPane(.ui(.profilePasskeySource(work, .chromium)))))
		#expect(applied.value.last?.1 == [work: .init(passkeys: .chromium, suggestions: chromium)])
		#expect(overrides[work] == .init(autofill: .chromium, passkeys: .chromium))

		// The profile's own sources (DEV-1487) replace its preset in the route.
		let own = SignInSources(order: [.saved, .passkeys], enabled: [.saved], typedLimit: .one)
		await store.send(.settings(.generalPane(.ui(.signInSources(work, own)))))
		#expect(applied.value.last?.1 == [work: .init(passkeys: .chromium, suggestions: own.engineSuggestions)])

		// Back to the default: the profile has no route of its own any more.
		await store.send(.settings(.generalPane(.ui(.signInSourcesFollowDefault(work)))))
		await store.send(.settings(.generalPane(.ui(.profilePasskeySource(work, nil)))))
		#expect(applied.value.last?.1 == [:])
		#expect(overrides.profiles.isEmpty)

		// The default for profiles reaches the default route, in place of the app-wide preset.
		let passkeysOnly = SignInSources(.passkeys)
		await store.send(.settings(.generalPane(.ui(.signInSources(nil, passkeysOnly)))))
		#expect(applied.value.last?.0 == .init(passkeys: .applePasswords, suggestions: passkeysOnly.engineSuggestions))
		@Shared(.signInDefaultSources) var defaults: SignInDefaultSources
		#expect(defaults.sources == passkeysOnly)
		#expect(autofill == .auto)
		// Equal by its sources, whatever order JSON wrote the keys and the set in.
		#expect(SignInDefaultSources(rawValue: defaults.rawValue) == defaults)
		await store.finish()
	}

	@Test
	internal func iCloudPasswordsIsOfferedFromTheStoreInTheProfile() async throws {
		let work = Profile.ID(rawValue: UUID())
		let store = TestStore(initialState: SettingsGeneral.State()) { SettingsGeneral() }
		store.exhaustivity = .off

		await store.send(.ui(.getICloudPasswords(work)))
		await store.receive(\.delegate.openStorePage)
	}
}
