import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _Dependencies
import _MCP

@testable import BrowserMCPServer

/// A bridge outlives Arx's restarts and its own expired sessions, and says hello again by itself;
/// Disconnect in Settings stays final (DEV-1558).
@MainActor
internal struct AutomationReconnectTests {
	@Test(.timeLimit(.minutes(1)))
	internal func aBridgeReconnectsAfterArxRestarts() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let first = fixture.host()
		let path = try await first.enable()
		let gateway = fixture.gateway(path)
		try await gateway.initialize()
		let focused1 = try await gateway.focusedTab().get()
		expectNoDifference(focused1, fixture.tab)

		// Arx quits and opens again: a new epoch, and an empty session table on the same socket.
		await first.stop()
		let second = fixture.host()
		#expect(try await second.enable() == path)
		let focused2 = try await gateway.focusedTab().get()
		expectNoDifference(focused2, fixture.tab)
		#expect(fixture.hellos == 2)
		#expect(await gateway.ended == nil)

		await gateway.disconnect()
		await second.stop()
	}

	@Test(.timeLimit(.minutes(1)))
	internal func aBridgeReconnectsAfterItsSessionExpires() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let clock: TestClock<Duration> = .init()
		let host = fixture.host(clock: AnyClock(clock))
		let path = try await host.enable()
		let gateway = fixture.gateway(path)
		try await gateway.initialize()
		let session = try #require(fixture.sessions.first)

		// Nothing polls while the Mac sleeps: Arx ends the session after 45 seconds idle.
		for _ in 0..<5 where !fixture.disconnected.contains(session) {
			await clock.advance(by: .seconds(15))
			for _ in 0..<20 { await Task.yield() }
		}
		#expect(fixture.disconnected.contains(session))

		let focused3 = try await gateway.focusedTab().get()
		expectNoDifference(focused3, fixture.tab)
		expectNoDifference(fixture.sessions, [session, session])

		await gateway.disconnect()
		await host.stop()
	}

	@Test(.timeLimit(.minutes(1)))
	internal func disconnectInSettingsStaysFinal() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let first = fixture.host()
		let path = try await first.enable()
		let gateway = fixture.gateway(path)
		try await gateway.initialize()
		let session = try #require(fixture.sessions.first)

		first.disconnect(session: session)
		guard case .failure(.sessionDisconnected) = await gateway.focusedTab() else {
			Issue.record("A disconnected bridge didn't hear its own error")
			await first.stop()
			return
		}
		#expect(await gateway.ended == .sessionDisconnected)
		#expect(fixture.hellos == 1)

		// A later restart doesn't bring it back either: the bridge never says hello again.
		await first.stop()
		let second = fixture.host()
		_ = try await second.enable()
		guard case .failure(.sessionDisconnected) = await gateway.focusedTab() else {
			Issue.record("A disconnected bridge reconnected after a restart")
			await second.stop()
			return
		}
		#expect(fixture.hellos == 1)
		await gateway.disconnect()
		await second.stop()
	}

	@Test(.timeLimit(.minutes(1)))
	internal func aDisconnectedSessionsHelloIsRefused() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let host = fixture.host()
		let path = try await host.enable()
		let session = UUID()
		var envelope = AutomationIPC.Envelope(
			clientID: fixture.client.id,
			credential: Fixture.credential,
			sessionID: session,
			payload: .hello
		)
		guard case .hello = try await LocalAutomationSocket.exchange(path: path, envelope: envelope) else {
			Issue.record("Handshake failed")
			await host.stop()
			return
		}
		host.disconnect(session: session)
		guard case .failure(.sessionDisconnected) = try await LocalAutomationSocket.exchange(path: path, envelope: envelope)
		else {
			Issue.record("A disconnected session said hello again")
			await host.stop()
			return
		}

		// An expired or revoked session isn't final: its helper may say hello again.
		let other = UUID()
		envelope.sessionID = other
		_ = try await LocalAutomationSocket.exchange(path: path, envelope: envelope)
		host.revoke(fixture.client.id)
		guard case .hello = try await LocalAutomationSocket.exchange(path: path, envelope: envelope) else {
			Issue.record("A revoked session couldn't reconnect")
			await host.stop()
			return
		}
		await host.stop()
	}

	@Test(.timeLimit(.minutes(1)))
	internal func aRequestArxRefusedBeforeRunningIsSentOnceAfterReconnecting() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let first = fixture.host()
		let path = try await first.enable()
		let gateway = fixture.gateway(path)
		try await gateway.initialize()
		await first.stop()
		let second = fixture.host()
		_ = try await second.enable()
		fixture.answer = { id in second.respond(id, result: .inventory(.init(items: []))) }

		let result = await gateway.perform(.inventory(cursor: nil, limit: 10))
		expectNoDifference(result, .inventory(.init(items: [])))
		#expect(fixture.requests.count == 1)
		#expect(fixture.hellos == 2)
		await gateway.disconnect()
		await second.stop()
	}

	@Test(.timeLimit(.minutes(1)))
	internal func aRequestThatMayHaveRunIsNeverSentAgain() async throws {
		let fixture = Fixture()
		defer { fixture.cleanUp() }
		let host = fixture.host()
		let path = try await host.enable()
		let gateway = fixture.gateway(path)
		try await gateway.initialize()

		// The click reaches Arx, which loses the session before answering.
		fixture.answer = { _ in host.revoke(fixture.client.id) }
		let click = AutomationClickTests.request()
		let result = await gateway.perform(.click(click))
		expectNoDifference(result, .click(.init(
			operationID: click.operationID,
			disposition: .notDispatched,
			failure: .disconnected
		)))
		#expect(fixture.requests.count == 1)

		// The bridge itself goes on: its next call reconnects.
		let focused4 = try await gateway.focusedTab().get()
		expectNoDifference(focused4, fixture.tab)
		#expect(fixture.requests.count == 1)
		await gateway.disconnect()
		await host.stop()
	}

	@Test
	internal func sessionErrorsNameTheBridge() throws {
		let helper = AutomationHelperInfo(
			processID: 4321,
			parentProcessID: 1,
			parentName: "claude",
			workingDirectory: "/Users/me/arx-browser",
			readsDenials: true
		)
		expectNoDifference(
			AutomationGateway.bridgeSentence(helper, client: "claude-code"),
			"This bridge is arx mcp process 4321, started by claude in arx-browser, for the MCP client claude-code."
		)
		for failure: AutomationFailure in [.staleSession, .sessionDisconnected, .invalidCredential] {
			let response = try BrowserMCPServer.toolResult(.failure(failure))
			let text = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
			#expect(text.contains("This bridge is arx mcp process \(getpid())"), "\(failure)")
			#expect(text.contains("\"bridge\""), "\(failure)")
		}
		let other = String(decoding: try JSONEncoder().encode(BrowserMCPServer.toolResult(.failure(.denied))), as: UTF8.self)
		#expect(!other.contains("\"bridge\""))
		#expect(AutomationFailure.sessionDisconnected.says != AutomationFailure.staleSession.says)
	}
}

@MainActor
private final class Fixture {
	static let credential: String = .init(repeating: "0", count: 64)

	let directory: URL = .init(fileURLWithPath: "/tmp/arx-reconnect-" + UUID().uuidString.prefix(8))
	let client: AutomationClient
	let tab: AutomationFocusedTab = .init(tabID: UUID(), revision: String(repeating: "f", count: 64))
	var sessions: [UUID] = []
	var disconnected: Set<UUID> = []
	var requests: [UUID] = []
	var answer: @MainActor (UUID) -> Void = { _ in }

	var hellos: Int { sessions.count }

	init() {
		var client = BrowserAutomationTests.client(BrowserAutomationTests.organization())
		client.allowsFocusedTab = true
		client.allowsPageInteraction = true
		self.client = client
	}

	func host(clock: AnyClock<Duration> = AnyClock(ContinuousClock())) -> BrowserAutomationHost {
		let host = BrowserAutomationHost(directory: directory, clock: clock)
		let preferences = AutomationPreferences(isEnabled: true, clients: [client])
		host.configure(
			preferences: { preferences },
			receive: { [weak self] event in
				guard let self else { return }
				switch event {
				case let .connected(_, sessionID, _): sessions.append(sessionID)
				case let .disconnected(sessionID): disconnected.insert(sessionID)
				case let .request(request):
					requests.append(request.id)
					let answer = self.answer
					Task { @MainActor in answer(request.id) }
				default: break
				}
			},
			authorizeResponse: { _, _ in nil },
			focusedTab: { [tab] _ in tab }
		)
		return host
	}

	func gateway(_ path: String) -> AutomationGateway {
		.init(path: path, clientID: client.id, credential: Self.credential, grantInterval: .seconds(3600))
	}

	func cleanUp() {
		try? FileManager.default.removeItem(at: directory)
	}
}
