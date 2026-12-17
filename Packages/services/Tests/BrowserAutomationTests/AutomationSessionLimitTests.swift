import BrowserAutomationClient
import BrowserCore
import Foundation
import Testing
import _TestSupport

/// DEV-1456: a full session table names its cause, Settings can end one session, and `hello`
/// tells the host which helper a session is.
@MainActor
internal struct AutomationSessionLimitTests {
	@Test(.timeLimit(.minutes(1)))
	internal func oneClientMayFillTheTableAndThenHearsTooManySessionsUntilOneIsDisconnected() async throws {
		let directory = URL(fileURLWithPath: "/tmp/arx-mcp-cap-" + UUID().uuidString.prefix(12))
		defer { try? FileManager.default.removeItem(at: directory) }
		let client = BrowserAutomationTests.client(BrowserAutomationTests.organization())
		let preferences = AutomationPreferences(isEnabled: true, clients: [client])
		let host = BrowserAutomationHost(directory: directory)
		var connected: [AutomationSessionInfo] = []
		var disconnected: [UUID] = []
		host.configure(
			preferences: { preferences },
			receive: { event in
				switch event {
				case let .connected(clientID, sessionID, helper):
					connected.append(.init(clientID: clientID, sessionID: sessionID, helper: helper))
				case let .disconnected(sessionID):
					disconnected.append(sessionID)
				default:
					break
				}
			},
			authorizeResponse: { _, _ in nil }
		)
		let path = try await host.enable()
		func exchange(
			_ payload: AutomationIPC.Payload,
			session: UUID,
			epoch: UUID? = nil,
			helper: AutomationHelperInfo? = nil
		) async throws -> AutomationIPC.Reply {
			try await LocalAutomationSocket.exchange(
				path: path,
				envelope: .init(
					clientID: client.id,
					credential: String(repeating: "0", count: 64),
					sessionID: session,
					epoch: epoch,
					payload: payload,
					helper: helper
				)
			)
		}

		// No per-client limit: one client takes every place in the table.
		var epoch: UUID?
		let limit = AutomationIPC.maximumSessions
		#expect(limit >= 256)
		for index in 0..<limit {
			let helper = AutomationHelperInfo(
				processID: Int32(1000 + index),
				parentProcessID: 900,
				parentName: "claude",
				workingDirectory: "/Users/someone/project-\(index)"
			)
			guard case let .hello(value) = try await exchange(.hello, session: UUID(100 + index), helper: helper) else {
				Issue.record("Session \(index + 1) refused under the limit")
				await host.stop()
				return
			}
			epoch = value
		}
		#expect(connected.count == limit)
		#expect(connected.first?.helper?.workingDirectory == "/Users/someone/project-0")
		#expect(connected.first?.helper?.parentName == "claude")

		// One more: the failure says why, not `invalidRequest`.
		guard case .failure(.tooManySessions) = try await exchange(.hello, session: UUID(9999)) else {
			Issue.record("A session over the limit wasn't refused as tooManySessions")
			await host.stop()
			return
		}
		#expect(AutomationFailure.tooManySessions.message?.contains("Settings › MCP") == true)

		// Disconnect in Settings ends that session alone and frees its place.
		host.disconnect(session: UUID(100))
		#expect(disconnected == [UUID(100)])
		// Its helper hears its own error, which says not to reconnect (DEV-1558).
		guard case .failure(.sessionDisconnected) = try await exchange(.ping, session: UUID(100), epoch: epoch) else {
			Issue.record("A disconnected session still answered")
			await host.stop()
			return
		}
		guard case .acknowledged = try await exchange(.ping, session: UUID(101), epoch: epoch) else {
			Issue.record("Disconnecting one session ended another")
			await host.stop()
			return
		}
		guard case .hello = try await exchange(.hello, session: UUID(9999)) else {
			Issue.record("The freed place wasn't given to a new session")
			await host.stop()
			return
		}

		// An unknown session is ignored.
		host.disconnect(session: UUID(50_000))
		#expect(disconnected == [UUID(100)])
		await host.stop()
	}

	@Test
	internal func helperInfoLeavesOutWhatIsOverItsBound() {
		let info = AutomationHelperInfo(
			processID: 1,
			parentProcessID: 2,
			parentName: String(repeating: "n", count: AutomationHelperInfo.maximumNameBytes + 1),
			workingDirectory: "/" + String(repeating: "p", count: AutomationHelperInfo.maximumPathBytes)
		).bounded
		#expect(info.parentName == nil)
		#expect(info.workingDirectory == nil)
		#expect(info.processID == 1 && info.parentProcessID == 2)

		let control = AutomationHelperInfo(processID: 1, parentProcessID: 2, parentName: "a\nb", workingDirectory: "/ok").bounded
		#expect(control.parentName == nil)
		#expect(control.workingDirectory == "/ok")
	}

	/// Helpers and apps from before the field still understand each other.
	@Test
	internal func envelopesWithAndWithoutHelperInfoDecode() throws {
		let envelope = AutomationIPC.Envelope(
			clientID: UUID(1),
			credential: "x",
			sessionID: UUID(2),
			payload: .hello,
			helper: .init(processID: 3, parentProcessID: 4, parentName: "codex", workingDirectory: "/w")
		)
		let data = try JSONEncoder().encode(envelope)
		#expect(try JSONDecoder().decode(AutomationIPC.Envelope.self, from: data).helper == envelope.helper)

		var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		object["helper"] = nil
		let older = try JSONSerialization.data(withJSONObject: object)
		let decoded = try JSONDecoder().decode(AutomationIPC.Envelope.self, from: older)
		#expect(decoded.helper == nil)
		#expect(decoded.sessionID == UUID(2))
	}
}
