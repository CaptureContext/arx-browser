import BrowserAutomationClient
import BrowserCore
@testable import BrowserMCPServer
import CustomDump
import Foundation
import MCP
import Testing
import _Dependencies

/// Why a call was refused travels to the agent (DEV-1459), only to a helper that reads it, and
/// in a shape older helpers and apps still understand.
@MainActor
internal struct AutomationDenialIPCTests {
	private static let denial: AutomationDenial = .init(
		source: .profilePreset,
		missing: [.interact],
		preset: .readOnly,
		profiles: ["Work"],
		profileID: .init(rawValue: UUID()),
		site: "https://www.tripo3d.ai"
	)

	@Test(.timeLimit(.minutes(1)))
	internal func aHelperThatReadsRefusalsHearsWhyAndAnOlderOneHearsThePlainResult() async throws {
		let directory = URL(fileURLWithPath: "/tmp/arx-denial-" + UUID().uuidString.prefix(12))
		defer { try? FileManager.default.removeItem(at: directory) }
		let client = BrowserAutomationTests.client(BrowserAutomationTests.organization())
		let host = BrowserAutomationHost(directory: directory, clock: AnyClock(ContinuousClock()))
		let (events, continuation) = AsyncStream<AutomationHostEvent>.makeStream()
		host.configure(
			preferences: { .init(isEnabled: true, clients: [client]) },
			receive: { continuation.yield($0) },
			authorizeResponse: { _, _ in nil }
		)
		let path = try await host.enable()

		func session(readsDenials: Bool?) async throws -> AutomationIPC.Envelope {
			var envelope = AutomationIPC.Envelope(
				clientID: client.id,
				credential: String(repeating: "0", count: 64),
				sessionID: UUID(),
				payload: .hello,
				helper: readsDenials.map { .init(processID: 1, parentProcessID: 1, readsDenials: $0) }
			)
			guard case let .hello(epoch) = try await LocalAutomationSocket.exchange(path: path, envelope: envelope)
			else { throw AutomationFailure.staleSession }
			envelope.epoch = epoch
			envelope.helper = nil
			return envelope
		}

		var replies: [AutomationIPC.Reply] = []
		for reads in [true, nil] {
			var envelope = try await session(readsDenials: reads)
			let id = UUID()
			envelope.payload = .request(id, .inventory(cursor: nil, limit: 10))
			let sent = envelope
			let reply = Task { try await LocalAutomationSocket.exchange(path: path, envelope: sent) }
			for await event in events {
				if case let .request(request) = event, request.id == id { break }
			}
			host.respond(id, result: .failure(.deniedByProfile), denial: Self.denial)
			replies.append(try await reply.value)
		}
		await host.stop()

		guard
			case let .denied(result, denial) = replies[0],
			case let .result(plain) = replies[1]
		else {
			Issue.record("Unexpected replies: \(replies)")
			return
		}
		expectNoDifference(result, .failure(.deniedByProfile))
		expectNoDifference(denial, Self.denial)
		expectNoDifference(plain, .failure(.deniedByProfile))
	}

	@Test
	internal func refusalsDecodeAcrossVersions() throws {
		// A helper from before it says nothing about refusals.
		let older = #"{"processID":1,"parentProcessID":2}"#
		let info = try JSONDecoder().decode(AutomationHelperInfo.self, from: Data(older.utf8))
		expectNoDifference(info.readsDenials, nil)

		// A later version's source and class read as the plainest this one knows.
		let later = #"{"source":"somethingNew","missing":["interact","telepathy"],"profiles":["Work"]}"#
		let denial = try JSONDecoder().decode(AutomationDenial.self, from: Data(later.utf8))
		expectNoDifference(denial.source, .rule)
		expectNoDifference(denial.missing, [.interact])

		// The reply round-trips.
		let reply = AutomationIPC.Reply.denied(.failure(.denied), Self.denial)
		let decoded = try JSONDecoder().decode(AutomationIPC.Reply.self, from: JSONEncoder().encode(reply))
		guard case let .denied(result, carried) = decoded else {
			Issue.record("Reply.denied didn't round-trip")
			return
		}
		expectNoDifference(result, .failure(.denied))
		expectNoDifference(carried, Self.denial)
	}

	@Test
	internal func aBoundedRefusalLeavesOutWhatDoesNotFit() {
		let denial = AutomationDenial(
			source: .profilePreset,
			profiles: ["Work", "", String(repeating: "x", count: 81), "A", "B", "C", "D"],
			site: "https://www.tripo3d.ai/login?next=1"
		).bounded
		expectNoDifference(denial.profiles, ["Work", "A", "B", "C"])
		expectNoDifference(denial.site, nil)
	}

	@Test
	internal func theToolResultCarriesTheReasonBesideTheResult() async throws {
		let wait = AutomationGateway.UserWait()
		wait.note.denial.withLock { $0 = Self.denial }
		let response = try AutomationGateway.$userWait.withValue(wait) {
			try BrowserMCPServer.toolResult(.failure(.deniedByProfile))
		}
		guard
			case let .object(fields)? = response.structuredContent,
			case let .object(denial)? = fields["denial"]
		else {
			Issue.record("No denial in \(String(describing: response.structuredContent))")
			return
		}
		expectNoDifference(denial["source"], .string("profilePreset"))
		expectNoDifference(denial["missing"], .array([.string("interact")]))
		expectNoDifference(denial["preset"], .string("readOnly"))
		expectNoDifference(denial["profiles"], .array([.string("Work")]))
		expectNoDifference(denial["site"], .string("https://www.tripo3d.ai"))
		#expect(response.isError == true)

		// Without a reason from Arx, the result is as before.
		let plain = try BrowserMCPServer.toolResult(.failure(.denied))
		guard case let .object(plainFields)? = plain.structuredContent else { return }
		#expect(plainFields["denial"] == nil)
	}
}
