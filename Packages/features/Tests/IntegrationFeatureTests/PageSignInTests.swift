import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// HTTP sign-in prompts in Arx's own sheet (#8).
@Suite(.dependencies)
@MainActor
internal struct PageSignInTests {
	private static let tab = BrowserCore.Tab.ID(rawValue: UUID(3))
	private static let hidden = BrowserCore.Tab.ID(rawValue: UUID(4))

	private static func prompt(token: UInt64 = 7, realm: String = "Sunshine") -> BrowserPageSignIn {
		.init(token: token, origin: "http://127.0.0.1:47990", host: "127.0.0.1:47990", realm: realm, isSecure: true)
	}

	private static func state() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.main.viewer.item.tab = organization.tabs[id: tab]
		return state
	}

	private typealias Answer = (tab: BrowserCore.Tab.ID, token: UInt64, credentials: BrowserPageSignInCredentials?)

	private static func store(answers: LockIsolated<[Answer]>) -> TestStoreOf<AppFeature> {
		let store = TestStore(initialState: state()) { AppFeature() } withDependencies: {
			$0.pageSignIns.answer = { tab, token, credentials in
				answers.withValue { $0.append((tab, token, credentials)) }
				return true
			}
		}
		store.exhaustivity = .off
		return store
	}

	@Test
	internal func aShownTabsPromptOpensASheetAndSignInAnswersIt() async throws {
		let answers = LockIsolated<[Answer]>([])
		let store = Self.store(answers: answers)

		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: Self.prompt()))))
		#expect(store.state.pageSignIn?.windowID == store.state.main.id)
		#expect(store.state.pageSignIn?.prompt.realm == "Sunshine")

		await store.send(.pageSignIn(.ui(.usernameChanged("admin"))))
		await store.send(.pageSignIn(.ui(.passwordChanged("secret"))))

		// The engine repeats the same prompt: what the person typed stays.
		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: Self.prompt()))))
		#expect(store.state.pageSignIn?.username == "admin")

		await store.send(.pageSignIn(.ui(.signInButtonTapped)))
		await store.receive(\.pageSignIn.delegate.answered)
		#expect(store.state.pageSignIn == nil)
		#expect(answers.value.map(\.token) == [7])
		#expect(answers.value.map(\.credentials) == [.init(username: "admin", password: "secret")])
	}

	@Test
	internal func cancelAnswersWithoutCredentialsAndTheEngineClosingThePromptClosesTheSheet() async throws {
		let answers = LockIsolated<[Answer]>([])
		let store = Self.store(answers: answers)

		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: Self.prompt()))))
		await store.send(.pageSignIn(.ui(.cancelButtonTapped)))
		await store.receive(\.pageSignIn.delegate.answered)
		#expect(answers.value.count == 1)
		#expect(answers.value.first?.credentials == nil)

		// The tab's next prompt starts empty; the engine withdrawing it closes the sheet.
		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: Self.prompt(token: 8)))))
		#expect(store.state.pageSignIn?.id == 8)
		#expect(store.state.pageSignIn?.username == "")
		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: nil))))
		#expect(store.state.pageSignIn == nil)
		#expect(answers.value.count == 1)
	}

	@Test
	internal func aPromptNobodyCanSeeIsCancelledAtOnce() async throws {
		let answers = LockIsolated<[Answer]>([])
		let store = Self.store(answers: answers)

		await store.send(.pageSignIns(.changed(.init(tabID: Self.hidden, prompt: Self.prompt()))))
		#expect(store.state.pageSignIn == nil)
		#expect(answers.value.map(\.tab) == [Self.hidden])
		#expect(answers.value.first?.credentials == nil)
	}

	@Test
	internal func anotherTabsPromptWaitsForTheShownOne() async throws {
		let answers = LockIsolated<[Answer]>([])
		let store = Self.store(answers: answers)

		await store.send(.pageSignIns(.changed(.init(tabID: Self.tab, prompt: Self.prompt()))))
		await store.send(.pageSignIns(.changed(.init(tabID: Self.hidden, prompt: Self.prompt(token: 9)))))
		#expect(store.state.pageSignIn?.tabID == Self.tab)
		#expect(store.state.waitingPageSignIns[Self.hidden]?.token == 9)
		#expect(answers.value.isEmpty)

		// Once the shown one closes, the waiting one comes up; no window shows its tab, so it's
		// cancelled rather than left waiting.
		await store.send(.pageSignIn(.ui(.cancelButtonTapped)))
		await store.receive(\.pageSignIn.delegate.answered)
		#expect(store.state.waitingPageSignIns.isEmpty)
		#expect(answers.value.map(\.token) == [7, 9])
		#expect(answers.value.map(\.tab) == [Self.tab, Self.hidden])
	}
}
