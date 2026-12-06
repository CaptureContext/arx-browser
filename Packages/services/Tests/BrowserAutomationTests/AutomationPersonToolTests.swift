import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Synchronization
import Testing
import _MCP

@testable import BrowserMCPServer

/// `browser_handoff` and `browser_ask` (DEV-1467): the arguments they take, the words they
/// answer with, and the wait inside the call.
internal struct AutomationPersonToolTests {
	private static let tab: String = "6F9619FF-8B86-D011-B42D-00CF4FC964FF"

	@Test
	internal func handoffTakesAShortReasonAndATab() throws {
		let id = UUID()
		let request = try AutomationTools.handoffRequest([
			"operationID": .string(id.uuidString),
			"targetID": .string(Self.tab),
			"reason": .string("  Pass the captcha "),
			"detail": .string("It's the image grid under the form."),
			"seconds": .int(120),
			"optional": .bool(true),
		])
		expectNoDifference(request, .init(
			operationID: id,
			kind: .handoff,
			targetID: UUID(uuidString: Self.tab),
			text: "Pass the captcha",
			detail: "It's the image grid under the form.",
			seconds: 120,
			isOptional: true
		))
		#expect(try AutomationTools.operation(name: "browser_handoff", arguments: [
			"operationID": .string(id.uuidString),
			"targetID": .string(Self.tab),
			"reason": .string("Enter the code"),
		]) == .person(.init(operationID: id, kind: .handoff, targetID: UUID(uuidString: Self.tab), text: "Enter the code")))
	}

	@Test(arguments: [
		// A reason over 60 characters.
		["reason": Value.string(String(repeating: "a", count: 61))],
		// No tab.
		["targetID": nil],
		// Seconds out of range.
		["seconds": .int(5)],
		["seconds": .int(901)],
		// A password-shaped argument is no argument at all.
		["password": .string("hunter2")],
		// Two lines.
		["reason": .string("Pass\nthe captcha")],
	] as [[String: Value?]])
	internal func handoffRejectsWhatItDoesntTake(_ change: [String: Value?]) {
		var arguments: [String: Value] = [
			"operationID": .string(UUID().uuidString),
			"targetID": .string(Self.tab),
			"reason": .string("Pass the captcha"),
		]
		for (key, value) in change { arguments[key] = value }
		#expect(throws: AutomationFailure.invalidRequest) {
			try AutomationTools.handoffRequest(arguments)
		}
	}

	@Test
	internal func askTakesUpToFourOptionsAndNoTabForTheAssistant() throws {
		let id = UUID()
		let request = try AutomationTools.askRequest([
			"operationID": .string(id.uuidString),
			"question": .string("Which size?"),
			"options": .array([.string("S"), .string("M"), .string("L"), .string("XL")]),
		])
		expectNoDifference(request.options, ["S", "M", "L", "XL"])
		#expect(request.targetID == nil)
		#expect(request.kind == .ask)

		#expect(throws: AutomationFailure.invalidRequest) {
			try AutomationTools.askRequest([
				"operationID": .string(id.uuidString),
				"question": .string("Which size?"),
				"options": .array([.string("S"), .string("M"), .string("L"), .string("XL"), .string("XXL")]),
			])
		}
		#expect(throws: AutomationFailure.invalidRequest) {
			try AutomationTools.askRequest([
				"operationID": .string(id.uuidString),
				"question": .string("Which size?"),
				"options": .array([.string("S"), .string("S")]),
			])
		}
		#expect(throws: AutomationFailure.invalidRequest) {
			try AutomationTools.askRequest([
				"operationID": .string(id.uuidString),
				"question": .string("Which size?"),
				"optional": .bool(true),
			])
		}
	}

	@Test
	internal func bothToolsNeedOnlyRead() {
		#expect(AutomationTools.requiredCapabilities(forTool: "browser_handoff") == [.read])
		#expect(AutomationTools.requiredCapabilities(forTool: "browser_ask") == [.read])
		#expect(AutomationOperation.person(.init(operationID: UUID(), kind: .ask, text: "?")).riskTier == .read)
		#expect(AutomationTools.coreTools.isSuperset(of: ["browser_handoff", "browser_ask"]))
	}

	@Test
	internal func everyEndingSaysWhatHappenedAndWhatToDoNext() {
		let endings: [AutomationPersonResult.Ending] = [
			.shown, .done, .returned, .skipped, .answered, .tookOver, .stopped, .tabClosed, .timedOut, .unattended,
		]
		for ending in endings {
			for kind in [AutomationPersonRequest.Kind.handoff, .ask] {
				let result = AutomationPersonResult(operationID: UUID(), kind: kind, ending: ending, seconds: 300)
				#expect(!result.says.isEmpty && !result.fix.isEmpty, "\(kind) \(ending)")
			}
		}
		let took = AutomationPersonResult(operationID: UUID(), kind: .handoff, ending: .tookOver)
		#expect(took.says.contains("took this tab"))
		#expect(took.fix.contains("Don't use that tab again"))
		let stopped = AutomationPersonResult(operationID: UUID(), kind: .ask, ending: .stopped)
		#expect(stopped.fix.hasPrefix("Stop now"))
	}

	@Test
	internal func anAnswerInTheirOwnWordsIsMarkedUntrusted() {
		let id = UUID()
		let picked = AutomationTools.personPayload(.init(operationID: id, kind: .ask, ending: .answered, choice: 1, answer: "M"))
		expectNoDifference(picked.objectValue?["choice"], .int(1))
		expectNoDifference(picked.objectValue?["answer"], .string("M"))
		#expect(picked.objectValue?["answerUntrusted"] == nil)
		#expect(picked.objectValue?["says"]?.stringValue == "The person picked option 2: “M”.")

		let own = AutomationTools.personPayload(.init(operationID: id, kind: .ask, ending: .answered, answer: "Whatever fits"))
		expectNoDifference(own.objectValue?["answerUntrusted"], .bool(true))
		expectNoDifference(own.objectValue?["kind"], .string("ask"))
		expectNoDifference(own.objectValue?["ending"], .string("answered"))
	}

	/// The call waits for the person inside the call, says what it waits for with the agent's
	/// own words, and answers with the ending.
	@Test(.timeLimit(.minutes(1)))
	internal func aHandoffWaitsInTheCallAndSaysWhatItWaitsFor() async throws {
		let fake = FakePersonArx(doneAfterWaits: 2)
		let (gateway, socket) = try await fake.start()
		let heard = Locked<[String]>([])
		let wait = AutomationGateway.UserWait(limit: .seconds(30)) { message in
			heard.value.withLock { $0.append(message) }
		}
		let id = UUID()
		let response = try await AutomationGateway.$userWait.withValue(wait) {
			try await AutomationCalls(gateway: gateway).call(
				"browser_handoff",
				arguments: [
					"operationID": .string(id.uuidString),
					"targetID": .string(Self.tab),
					"reason": .string("Pass the captcha"),
				]
			)
		}
		let encoded = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
		#expect(encoded.contains("\"ending\":\"done\""))
		#expect(encoded.contains("Read the tab again"))
		let lines = heard.value.withLock { $0 }
		#expect(!lines.isEmpty)
		#expect(lines.allSatisfy { $0 == "Waiting for the user to do this in Arx: “Pass the captcha”." })
		expectNoDifference(fake.requests, 1)
		await gateway.disconnect()
		await socket.stop()
	}

	/// Past the call's limit the line stays up in Arx; the same call collects the person's answer.
	@Test(.timeLimit(.minutes(1)))
	internal func pastItsLimitTheSameAskCollectsTheAnswer() async throws {
		let fake = FakePersonArx(doneAfterWaits: nil)
		let (gateway, socket) = try await fake.start()
		let id = UUID()
		let request = AutomationPersonRequest(operationID: id, kind: .ask, targetID: UUID(), text: "Which size?", options: ["S", "M"])
		let call = BrowserMCPServer.callIdentity("browser_ask", arguments: ["operationID": .string(id.uuidString)])
		let first = await AutomationGateway.$userWait.withValue(.init(limit: .milliseconds(300), call: call)) {
			await gateway.perform(.person(request))
		}
		expectNoDifference(first, .failure(.waitingForUser))
		fake.answer()
		let second = await AutomationGateway.$userWait.withValue(.init(limit: .seconds(30), call: call)) {
			await gateway.perform(.person(request))
		}
		expectNoDifference(second, .person(.init(operationID: id, kind: .ask, ending: .answered, choice: 1, answer: "M")))
		expectNoDifference(fake.requests, 1)
		await gateway.disconnect()
		await socket.stop()
	}
}

/// Arx as far as a handoff or question needs: it asks the person, then answers after some waits.
private final class FakePersonArx: Sendable {
	private let state: Mutex<State>

	private struct State {
		var requests: Int = 0
		var waits: Int = 0
		var answered: Bool = false
		var doneAfterWaits: Int?
		var request: AutomationPersonRequest?
	}

	internal init(doneAfterWaits: Int?) {
		self.state = .init(.init(doneAfterWaits: doneAfterWaits))
	}

	internal var requests: Int { state.withLock { $0.requests } }

	internal func answer() {
		state.withLock { $0.answered = true }
	}

	internal func start() async throws -> (AutomationGateway, LocalAutomationSocket) {
		let socket = LocalAutomationSocket()
		let directory = URL(fileURLWithPath: "/tmp/arx-person-" + UUID().uuidString.prefix(8))
		let path = try await socket.start(directory: directory) { [self] envelope in
			reply(envelope.payload)
		}
		let gateway = AutomationGateway(path: path, clientID: UUID(), credential: String(repeating: "0", count: 64))
		try await gateway.initialize()
		return (gateway, socket)
	}

	private func reply(_ payload: AutomationIPC.Payload) -> AutomationIPC.Reply {
		switch payload {
		case .hello:
			return .hello(UUID())

		case .grants:
			return .grants(.init())

		case let .request(_, .person(request)):
			state.withLock {
				$0.requests += 1
				$0.request = request
			}
			return .waitingForUser(Self.asking(request))

		case .wait:
			return state.withLock { state in
				state.waits += 1
				guard let request = state.request else { return .failure(.invalidRequest) }

				let answered = state.answered || state.doneAfterWaits.map { state.waits >= $0 } ?? false
				guard answered else { return .waitingForUser(Self.asking(request)) }

				return .result(.person(request.kind == .ask
					? .init(operationID: request.operationID, kind: .ask, ending: .answered, choice: 1, answer: request.options[1])
					: .init(operationID: request.operationID, kind: .handoff, ending: .done)))
			}

		default:
			return .acknowledged
		}
	}

	/// As Arx words it (`AutomationPersonRequest.userQuestion` in AppFeature).
	private static func asking(_ request: AutomationPersonRequest) -> AutomationUserWait {
		request.kind == .ask
		? .init(kind: .question, question: "answer in Arx: “\(request.text)”")
		: .init(kind: .handoff, question: "do this in Arx: “\(request.text)”")
	}
}

/// A value shared with escaping closures across tasks.
private final class Locked<Value: Sendable>: Sendable {
	internal let value: Mutex<Value>

	internal init(_ value: Value) {
		self.value = .init(value)
	}
}
