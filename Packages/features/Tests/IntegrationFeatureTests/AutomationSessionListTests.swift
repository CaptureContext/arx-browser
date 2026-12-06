@testable import AppFeature
import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1456: Settings › MCP › Clients › a client lists its open sessions, each with Disconnect.
extension IntegrationFeatureTests {
	@Test
	internal func automationSessionConnectRecordsItsHelperAndTime() async {
		let helper = AutomationHelperInfo(
			processID: 4242,
			parentProcessID: 4200,
			parentName: "claude",
			workingDirectory: "/Users/someone/arx-browser"
		)
		let store = TestStore(initialState: sessionListFixture()) { AppFeature() } withDependencies: {
			$0.date.now = Date(timeIntervalSince1970: 1_000)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.connected(clientID: UUID(80), sessionID: UUID(81), helper: helper)))))
		expectNoDifference(store.state.automation.sessions, [UUID(81): UUID(80)])
		expectNoDifference(
			store.state.automation.sessionDetails[UUID(81)],
			AutomationSession(
				id: UUID(81),
				clientID: UUID(80),
				connectedAt: Date(timeIntervalSince1970: 1_000),
				helper: helper
			)
		)
	}

	@Test
	internal func automationSessionListIsPerClientOldestFirstWithItsLastCall() async {
		let store = TestStore(initialState: sessionListFixture()) { AppFeature() } withDependencies: {
			$0.date = .init { Date(timeIntervalSince1970: 1_000) }
			$0.automationControl.respond = { _, _ in }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.connected(clientID: UUID(80), sessionID: UUID(91))))))
		store.dependencies.date = .init { Date(timeIntervalSince1970: 2_000) }
		await store.send(.automation(.event(.host(.connected(clientID: UUID(80), sessionID: UUID(81))))))
		await store.send(.automation(.event(.host(.connected(clientID: UUID(70), sessionID: UUID(71))))))

		// A call from the newer session marks it active; the older one hasn't called yet.
		store.dependencies.date = .init { Date(timeIntervalSince1970: 3_000) }
		await store.send(.automation(.event(.host(.request(.init(
			id: UUID(84),
			clientID: UUID(80),
			sessionID: UUID(81),
			operation: .inventory(cursor: nil, limit: 1)
		))))))
		await store.skipReceivedActions(strict: false)

		let listed = store.state.automation.sessions(of: UUID(80))
		expectNoDifference(listed.map(\.id), [UUID(91), UUID(81)])
		expectNoDifference(listed.map(\.lastCallAt), [nil, Date(timeIntervalSince1970: 3_000)])
		expectNoDifference(store.state.automation.sessions(of: UUID(70)).map(\.id), [UUID(71)])

		// A session the host opened without details still lists, with nothing else known.
		var state = sessionListFixture()
		state.automation.sessions[UUID(61)] = UUID(80)
		expectNoDifference(
			state.automation.sessions(of: UUID(80)),
			[AutomationSession(id: UUID(61), clientID: UUID(80), connectedAt: .distantPast)]
		)
	}

	@Test
	internal func automationDisconnectSessionEndsThatSessionThroughTheHost() async {
		var disconnected: [UUID] = []
		var state = sessionListFixture()
		for session in [UUID(81), UUID(91)] {
			state.automation.sessions[session] = UUID(80)
			state.automation.sessionDetails[session] = .init(
				id: session,
				clientID: UUID(80),
				connectedAt: Date(timeIntervalSince1970: 1_000)
			)
		}
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.disconnect = { disconnected.append($0) }
			$0.date.now = Date(timeIntervalSince1970: 1_000)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.ui(.disconnectSession(UUID(81)))))
		await store.finish()
		expectNoDifference(disconnected, [UUID(81)])

		// The host answers with `disconnected`, which takes the session off the list and leaves
		// the client's other session.
		await store.send(.automation(.event(.host(.disconnected(sessionID: UUID(81))))))
		await store.finish()
		expectNoDifference(store.state.automation.sessions, [UUID(91): UUID(80)])
		expectNoDifference(Array(store.state.automation.sessionDetails.keys), [UUID(91)])
		expectNoDifference(store.state.automation.sessions(of: UUID(80)).map(\.id), [UUID(91)])

		// Revoking the client clears its details with its sessions.
		await store.send(.automation(.ui(.revokeClient(UUID(80)))))
		await store.finish()
		#expect(store.state.automation.sessionDetails.isEmpty)
	}

	private func sessionListFixture() -> AppFeature.State {
		let organization = fixture()
		let clients = [
			AutomationClient(
				id: UUID(80),
				name: "Claude Code",
				credentialDigest: String(repeating: "0", count: 64),
				scopes: [.space(organization.spaces[0].id, profileID: organization.profiles[0].id)],
				allowsRead: true,
				grantRevision: UUID(82)
			),
			AutomationClient(
				id: UUID(70),
				name: "Codex",
				credentialDigest: String(repeating: "1", count: 64),
				scopes: [.space(organization.spaces[0].id, profileID: organization.profiles[0].id)],
				allowsRead: true,
				grantRevision: UUID(72)
			),
		]
		return AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: clients)
		)
	}
}
