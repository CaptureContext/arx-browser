import BrowserAutomationClient
import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport
@testable import AppFeature

/// `browser_handoff` and `browser_ask` in Arx (DEV-1467): a line at the tab's foot that the
/// call waits on, and how each way of ending it reaches the agent.
@Suite(.dependencies, .timeLimit(.minutes(10)))
@MainActor
internal struct AutomationPersonFeatureTests {
	@Test
	internal func aHandoffWaitsForThePersonAndEndsWhenTheyAreDone() async throws {
		let fixture = Fixture()
		let id = UUID(900)
		await fixture.request(.person(fixture.handoff(id)))
		#expect(fixture.responses.isEmpty)
		expectNoDifference(fixture.waits, [.init(kind: .handoff, question: "do this in Arx: “Pass the captcha”")])
		#expect(fixture.store.state.personRecord(onTab: fixture.tab.id)?.request.operationID == id)

		await fixture.store.send(.automation(.person(.ui(.done(id))))).finish()
		expectNoDifference(fixture.responses, [.person(.init(operationID: id, kind: .handoff, ending: .done))])
		#expect(fixture.store.state.personRecord(onTab: fixture.tab.id) == nil)

		// The same call again hears how it ended, and nothing new goes up.
		await fixture.request(.person(fixture.handoff(id)))
		expectNoDifference(fixture.responses.last, .person(.init(operationID: id, kind: .handoff, ending: .done)))
		expectNoDifference(fixture.waits.count, 1)
	}

	@Test
	internal func anOptionalHandoffReturnsAtOnceAndTheSameCallWaitsForIt() async throws {
		let fixture = Fixture()
		let id = UUID(901)
		await fixture.request(.person(fixture.handoff(id, isOptional: true)))
		expectNoDifference(fixture.responses, [.person(.init(operationID: id, kind: .handoff, ending: .shown))])
		#expect(fixture.waits.isEmpty)
		#expect(fixture.store.state.personRecord(onTab: fixture.tab.id)?.request.isOptional == true)

		// Waiting for the line that's up.
		await fixture.request(.person(fixture.handoff(id, isOptional: false)))
		expectNoDifference(fixture.waits.count, 1)
		await fixture.store.send(.automation(.person(.ui(.skip(id))))).finish()
		let skipped = AutomationPersonResult(operationID: id, kind: .handoff, ending: .skipped)
		expectNoDifference(fixture.responses.last, .person(skipped))
		#expect(skipped.fix.contains("Carry on without it"))
	}

	@Test
	internal func oneLineAtATabsFootAtATime() async throws {
		let fixture = Fixture()
		await fixture.request(.person(fixture.handoff(UUID(902), isOptional: true)))
		await fixture.request(.person(fixture.handoff(UUID(903))))
		expectNoDifference(fixture.responses.last, .failure(.busy))
	}

	@Test
	internal func stopEndsAWaitingHandoffAsThePersonStoppingTheAgent() async throws {
		let fixture = Fixture()
		let id = UUID(904)
		await fixture.request(.person(fixture.handoff(id)))
		await fixture.store.send(.automation(.ui(.stopClient(fixture.clientID)))).finish()
		expectNoDifference(fixture.responses, [.person(.init(operationID: id, kind: .handoff, ending: .stopped))])
		#expect(fixture.store.state.personRecord(onTab: fixture.tab.id) == nil)
	}

	@Test
	internal func aQuestionReturnsThePickOrThePersonsOwnWords() async throws {
		let fixture = Fixture()
		let picked = UUID(905)
		await fixture.request(.person(fixture.ask(picked)))
		expectNoDifference(fixture.waits, [.init(kind: .question, question: "answer in Arx: “Which size?”")])

		// An option that isn't there does nothing.
		await fixture.store.send(.automation(.person(.ui(.choose(picked, 7))))).finish()
		#expect(fixture.responses.isEmpty)
		await fixture.store.send(.automation(.person(.ui(.choose(picked, 1))))).finish()
		expectNoDifference(
			fixture.responses,
			[.person(.init(operationID: picked, kind: .ask, ending: .answered, choice: 1, answer: "M"))]
		)

		let own = UUID(906)
		await fixture.request(.person(fixture.ask(own)))
		await fixture.store.send(.automation(.person(.ui(.answer(own, "   ")))))
			.finish()
		await fixture.store.send(.automation(.person(.ui(.answer(own, "  Whichever is cheaper  "))))).finish()
		expectNoDifference(
			fixture.responses.last,
			.person(.init(operationID: own, kind: .ask, ending: .answered, answer: "Whichever is cheaper"))
		)
	}

	@Test
	internal func onlyTheInAppAssistantAsksWithoutATab() async throws {
		let fixture = Fixture()
		await fixture.request(.person(.init(operationID: UUID(907), kind: .ask, text: "Which account?")))
		expectNoDifference(fixture.responses, [.failure(.invalidRequest)])
	}

	@Test
	internal func nobodyAnsweringInTimeTakesTheLineDown() async throws {
		let fixture = Fixture()
		let id = UUID(908)
		await fixture.request(.person(fixture.handoff(id, seconds: 30)))
		fixture.now.setValue(fixture.now.value.addingTimeInterval(29))
		await fixture.store.send(.automation(.person(.event(.tick(id))))).finish()
		#expect(fixture.responses.isEmpty)
		fixture.now.setValue(fixture.now.value.addingTimeInterval(2))
		await fixture.store.send(.automation(.person(.event(.tick(id))))).finish()
		let result = AutomationPersonResult(operationID: id, kind: .handoff, ending: .timedOut, seconds: 30)
		expectNoDifference(fixture.responses, [.person(result)])
		#expect(result.says.contains("within 30 seconds"))
	}

	/// A sign-in handed over leaves for the provider and comes back: the handoff ends by itself.
	@Test
	internal func aSignInThatComesBackToTheSiteEndsTheHandoff() async throws {
		let fixture = Fixture()
		let id = UUID(909)
		await fixture.request(.person(fixture.handoff(id)))

		// Still on the site: nothing ends.
		fixture.snapshot.navigation.url = URL(string: "https://capturecontext.dev/login?step=2")
		await fixture.store.send(.automation(.person(.event(.tick(id))))).finish()
		fixture.snapshot.navigation.url = URL(string: "https://accounts.example.com/oauth")
		await fixture.store.send(.automation(.person(.event(.tick(id))))).finish()
		#expect(fixture.responses.isEmpty)

		fixture.snapshot.navigation.url = URL(string: "https://capturecontext.dev/home")
		await fixture.store.send(.automation(.person(.event(.tick(id))))).finish()
		expectNoDifference(fixture.responses, [.person(.init(operationID: id, kind: .handoff, ending: .returned))])
	}

	@Test
	internal func anUnattendedRunHearsSoAtOnce() async throws {
		let fixture = Fixture()
		await fixture.store.send(.automation(.ui(.unattended))).finish()
		let id = UUID(910)
		await fixture.request(.person(fixture.handoff(id)))
		expectNoDifference(fixture.responses, [.person(.init(operationID: id, kind: .handoff, ending: .unattended))])
		#expect(fixture.waits.isEmpty)
		#expect(fixture.store.state.personRecord(onTab: fixture.tab.id) == nil)
	}

	@MainActor
	private final class Fixture {
		internal let clientID: UUID = UUID(851)
		internal let sessionID: UUID = UUID(852)
		internal let tab: BrowserCore.Tab
		internal let now: LockIsolated<Date> = .init(Date(timeIntervalSince1970: 100))
		internal let replies: LockIsolated<[AutomationResult]> = .init([])
		internal let asked: LockIsolated<[AutomationUserWait]> = .init([])
		internal var snapshot: BrowserSessionSnapshot
		internal var store: StoreOf<AppFeature>!
		private var nextRequest: Int = 950

		internal init() {
			let organization = IntegrationFeatureTests().fixture()
			let tab = organization.tabs[0]
			self.tab = tab
			self.snapshot = .init(
				navigation: .init(url: URL(string: "https://capturecontext.dev/login")),
				revision: 8,
				documentRevision: 3,
				isVisibleForCapture: true,
				nativePageID: 7,
				nativeProfileID: tab.profileID
			)
			var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
			state.automationPreferences = .init(isEnabled: true, clients: [
				.init(
					id: clientID,
					name: "Controlled",
					credentialDigest: String(repeating: "a", count: 64),
					scopes: [.space(organization.spaces[0].id, profileID: tab.profileID)],
					allowsRead: true,
					allowsPageContent: true,
					grantRevision: UUID(853)
				),
			])
			state.automation.sessions[sessionID] = clientID
			self.store = Store(initialState: state) { AppFeature() } withDependencies: { [weak self, now, replies, asked] in
				$0.uuid = .incrementing
				$0.date = .init { now.value }
				$0.continuousClock = TestClock()
				$0.browserEngine.snapshot = { _ in self?.snapshot }
				$0.browserEngine.open = { _ in }
				$0.automationControl.revoke = { _ in }
				$0.automationControl.respond = { _, result in replies.withValue { $0.append(result) } }
				$0.automationControl.waitForUser = { _, wait in asked.withValue { $0.append(wait) } }
			}
		}

		internal var responses: [AutomationResult] { replies.value }

		internal var waits: [AutomationUserWait] { asked.value }

		internal func handoff(
			_ id: UUID,
			isOptional: Bool = false,
			seconds: Int = 300
		) -> AutomationPersonRequest {
			.init(
				operationID: id,
				kind: .handoff,
				targetID: tab.id.rawValue,
				text: "Pass the captcha",
				seconds: seconds,
				isOptional: isOptional
			)
		}

		internal func ask(_ id: UUID) -> AutomationPersonRequest {
			.init(operationID: id, kind: .ask, targetID: tab.id.rawValue, text: "Which size?", options: ["S", "M", "L"])
		}

		/// Sends a request and waits until Arx answers it or starts waiting for the person.
		internal func request(_ operation: AutomationOperation) async {
			nextRequest += 1
			let request: AutomationRequest = .init(
				id: UUID(nextRequest),
				clientID: clientID,
				sessionID: sessionID,
				operation: operation
			)
			let replyCount = replies.value.count
			let waitCount = asked.value.count
			store.send(.automation(.event(.host(.request(request)))))

			// Generous for a loaded parallel test run; replies normally arrive within milliseconds.
			let end = ContinuousClock.now.advanced(by: .seconds(40))
			while replies.value.count == replyCount, asked.value.count == waitCount, ContinuousClock.now < end {
				await Task.yield()
				try? await Task.sleep(for: .milliseconds(5))
			}
		}
	}
}
