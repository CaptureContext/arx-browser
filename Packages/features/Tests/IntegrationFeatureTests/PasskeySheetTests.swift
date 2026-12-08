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
	internal func theSavedPasskeySourceReachesTheEngineAtLaunchAndOnEveryChange() async throws {
		let sources = LockIsolated<[PasskeySource]>([])
		@Shared(.passkeySource)
		var saved: PasskeySource
		$saved.withLock { $0 = .applePasswords }

		let store = TestStore(initialState: Self.state()) { AppFeature() } withDependencies: {
			$0.passkeySheets.setSource = { source in sources.withValue { $0.append(source) } }
			$0.passkeySheets.events = { .finished }
		}
		store.exhaustivity = .off

		await store.send(.passkeySheets(.observe))
		#expect(sources.value == [.applePasswords])

		await store.send(.settings(.privacy(.ui(.passkeySource(.chromium)))))
		#expect(sources.value == [.applePasswords, .chromium])
		#expect(saved == .chromium)
		await store.finish()
	}
}
