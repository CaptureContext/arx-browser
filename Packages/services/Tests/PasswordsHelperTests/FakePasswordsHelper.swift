import Foundation
@testable import PasswordsHelperClient
import Synchronization
import _ApplePasswordsHelper

/// Plays Apple's helper: answers the pairing with real SRP-6a for one code and the searches with
/// encrypted replies, from accounts the test gives it. It never starts a process. Each reply goes out
/// as a JSON frame and is read back the way Arx reads the helper's, so a reply shape Arx can't read
/// fails here as it would on a Mac.
internal final class FakePasswordsHelper: Sendable {
	internal struct Account: Equatable, Sendable {
		var site: String
		var username: String
		var password: String
	}

	/// What the fake saw, for the test to check.
	internal struct Request: Equatable, Sendable {
		var command: UInt16
		var browser: String?

		/// The decrypted body of a search.
		var body: JSONValue?
	}

	private struct State {
		var server: SRPServer?
		var paired: Bool = false
		var requests: [Request] = []
		var stopped: Int = 0

		/// The next search answers with this status instead.
		var nextStatus: HelperStatus?

		/// The next request finds the helper gone.
		var exitsOnNextRequest: Bool = false
	}

	/// A verification code the fake offers (DEV-1494). Fixtures only.
	internal struct OneTimeCode: Equatable, Sendable {
		var site: String
		var username: String
		var source: String
		var code: String
		var guid: String?
	}

	internal let code: String
	internal let accounts: [Account]
	internal let oneTimeCodes: [OneTimeCode]

	/// What the Hello reply says, at its top level as the helper sends it; nil answers it without
	/// capabilities, as an older helper might.
	internal let capabilities: [String: JSONValue]?

	/// The whole Hello frame instead, for a reply Arx can't read.
	internal let helloFrame: JSONValue?

	/// The capabilities the macOS 27.3 helper's 14 handler sends, read from its code on 12 Dec: five
	/// flags from `kCFBooleanTrue`, and `supportsAutomaticStrongPasswords` from an integer `@1`.
	internal static let macOS27Capabilities: [String: JSONValue] = [
		"shouldUseBase64": .bool(true),
		"canFillOneTimeCodes": .bool(true),
		"scanForOTPURI": .bool(true),
		"canSaveAccountWithEmptyUserName": .bool(true),
		"canOpenPasswordsAppToNewPasswordSheet": .bool(true),
		"supportsAutomaticStrongPasswords": .int(1),
		"operatingSystem": .object(["name": .string("macos"), "majorVersion": .int(27), "minorVersion": .int(3)]),
	]

	/// The helper's strong password suggestion, when it makes them.
	internal let strongPassword: String?

	/// Commands it never answers, as the helper seemed not to answer strong-password requests and
	/// reports on 12 Dec (DEV-1532): a request for one waits out its whole timeout.
	internal let unanswered: Set<UInt16>
	private let state: Mutex<State> = .init(State())

	/// The helper's one pipe: like the real one, it takes one request at a time.
	private let line: Line = .init()

	internal init(
		code: String = "123456",
		accounts: [Account] = [],
		oneTimeCodes: [OneTimeCode] = [],
		capabilities: [String: JSONValue]? = nil,
		helloFrame: JSONValue? = nil,
		strongPassword: String? = nil,
		unanswered: Set<UInt16> = []
	) {
		self.code = code
		self.accounts = accounts
		self.oneTimeCodes = oneTimeCodes
		self.capabilities = capabilities
		self.helloFrame = helloFrame
		self.strongPassword = strongPassword
		self.unanswered = unanswered
	}

	internal var requests: [Request] { state.withLock { $0.requests } }
	internal var stopCount: Int { state.withLock { $0.stopped } }

	internal func answerNextSearch(with status: HelperStatus) {
		state.withLock { $0.nextStatus = status }
	}

	internal func exitOnNextRequest() {
		state.withLock { $0.exitsOnNextRequest = true }
	}

	internal var transport: PasswordsHelperTransport {
		PasswordsHelperTransport(
			send: { [self] request, timeout in
				await line.enter()
				defer { Task { await line.leave() } }
				guard unanswered.contains(request.cmd) else { return try Self.frame(try respond(to: request)) }
				_ = try? respond(to: request)
				try await Task.sleep(for: timeout)
				throw PasswordsError.timeout(timeout)
			},
			post: { [self] request in
				// A write to the pipe: it doesn't wait for the line, and any answer is dropped.
				_ = try respond(to: request)
			},
			stop: { [self] in state.withLock { $0.stopped += 1 } }
		)
	}

	internal func session(
		timing: PasswordsHelperSession.Timing = .init(),
		diagnose: @escaping @Sendable (String) -> Void = { _ in },
		generatePassword: @escaping @Sendable () -> String? = { "fallback-abcdef-234567" }
	) -> PasswordsHelperSession {
		PasswordsHelperSession(transport: transport, timing: timing, diagnose: diagnose, generatePassword: generatePassword)
	}

	/// One request at a time, in order.
	private actor Line {
		private var busy: Bool = false
		private var waiting: [CheckedContinuation<Void, Never>] = []

		func enter() async {
			guard busy else {
				busy = true
				return
			}
			await withCheckedContinuation { waiting.append($0) }
		}

		func leave() {
			if waiting.isEmpty {
				busy = false
			} else {
				waiting.removeFirst().resume()
			}
		}
	}

	// MARK: - Helper side

	/// Sends a reply as a frame and reads it back as Arx's transport does.
	private static func frame(_ reply: JSONValue) throws -> HelperResponse {
		try PasswordsHelperTransport.reply(from: try JSONEncoder().encode(reply))
	}

	private func respond(to request: HelperRequest) throws -> JSONValue {
		try state.withLock { state in
			if state.exitsOnNextRequest {
				state.exitsOnNextRequest = false
				state.server = nil
				state.paired = false
				throw PasswordsError.helperExited
			}

			switch request.cmd {
			case HelperCommand.handshake.rawValue:
				state.requests.append(Request(command: request.cmd, browser: request.msg?.browser))
				return try handshake(request, state: &state)

			case HelperCommand.getCapabilities.rawValue:
				state.requests.append(Request(command: request.cmd))
				if let helloFrame { return helloFrame }
				guard let capabilities else { return .object(["cmd": .int(Int64(request.cmd))]) }
				return .object(["cmd": .int(Int64(request.cmd)), "capabilities": .object(capabilities)])

			default:
				return try search(request, state: &state)
			}
		}
	}

	private func handshake(_ request: HelperRequest, state: inout State) throws -> JSONValue {
		guard
			let message = request.msg,
			let pake = Data(base64Encoded: message.pake)
		else { throw PasswordsError.protocol("no PAKE") }
		let body: JSONValue = try JSONDecoder().decode(JSONValue.self, from: pake)
		guard let tid = body["TID"]?.stringValue else { throw PasswordsError.protocol("no TID") }

		switch message.qid {
		case "m0":
			guard let a = body["A"]?.stringValue else { throw PasswordsError.protocol("no A") }
			var server: SRPServer = .init(encoding: .base64, username: tid, pin: code)
			try server.deriveSharedKey(clientPublic: PasswordsCrypto.fromBytesBE(try server.decode(a)))
			state.server = server
			state.paired = false
			return try Self.pake([
				"TID": .string(tid),
				"MSG": .int(Int64(HandshakeMessageType.serverKeyExchange.rawValue)),
				"PROTO": .int(1),
				"VER": .string(HelperProtocol.version),
				"B": .string(server.encode(PasswordsCrypto.toBytesBE(server.serverPublic), prefix: true)),
				"s": .string(server.encode(PasswordsCrypto.toBytesBE(server.salt), prefix: true)),
			])

		case "m2":
			guard
				let server = state.server,
				let m = body["M"]?.stringValue
			else { throw PasswordsError.protocol("no handshake") }
			do {
				let hamk: Data = try server.verifyClient(m: try server.decode(m))
				state.paired = true
				return try Self.pake([
					"TID": .string(tid),
					"MSG": .int(Int64(HandshakeMessageType.serverVerification.rawValue)),
					"HAMK": .string(server.encode(hamk, prefix: false)),
				])
			} catch PasswordsError.incorrectPin {
				state.server = nil
				return try Self.pake([
					"TID": .string(tid),
					"MSG": .int(Int64(HandshakeMessageType.serverVerification.rawValue)),
					"ErrCode": .int(1),
				])
			}

		default:
			throw PasswordsError.protocol("unknown QID")
		}
	}

	private func search(_ request: HelperRequest, state: inout State) throws -> JSONValue {
		guard
			state.paired,
			let server = state.server,
			let payload = request.payload
		else { throw PasswordsError.protocol("not paired") }

		let envelope: JSONValue = try JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8))
		guard
			let tid = envelope["SMSG"]?["TID"]?.stringValue,
			let sdata = envelope["SMSG"]?["SDATA"]?.stringValue
		else { throw PasswordsError.protocol("no SMSG") }
		let body: JSONValue = try JSONDecoder().decode(
			JSONValue.self,
			from: try server.openRequest(try server.decode(sdata))
		)
		state.requests.append(Request(command: request.cmd, body: body))

		let site: String = body["URL"]?.stringValue ?? ""
		var reply: [String: JSONValue]
		if let status = state.nextStatus {
			state.nextStatus = nil
			reply = ["STATUS": .int(status.code)]
		} else {
			let matches: [Account] = accounts.filter { $0.site == site }
			switch request.cmd {
			case HelperCommand.getLoginNamesForURL.rawValue:
				reply = [
					"STATUS": .int(matches.isEmpty ? HelperStatus.noResults.code : 0),
					"Entries": .array(matches.map { .object(["USR": .string($0.username), "sites": .array([.string($0.site)])]) }),
				]
			case HelperCommand.getPasswordForLoginName.rawValue:
				let username: String = body["USR"]?.stringValue ?? ""
				let found: [Account] = matches.filter { $0.username == username }
				reply = [
					"STATUS": .int(found.isEmpty ? HelperStatus.noResults.code : 0),
					"Entries": .array(found.map {
						.object(["USR": .string($0.username), "PWD": .string($0.password), "sites": .array([.string($0.site)])])
					}),
				]
			case HelperCommand.getOneTimeCodes.rawValue:
				let frames: [String] = body["frameURLs"]?.arrayValue?.compactMap(\.stringValue) ?? []
				let found: [OneTimeCode] = oneTimeCodes.filter { frames.contains("https://\($0.site)") }
				let reveals: Bool = body["ACT"]?.int64Value == Int64(HelperAction.search.rawValue)
				reply = [
					"STATUS": .int(found.isEmpty ? HelperStatus.noResults.code : 0),
					"Entries": .array(found.map { item in
						var entry: [String: JSONValue] = [
							"username": .string(item.username), "domain": .string(item.site), "source": .string(item.source),
						]
						if let guid = item.guid { entry["guid"] = .string(guid) }
						if reveals { entry["code"] = .string(item.code) }
						return .object(entry)
					}),
				]
			case HelperCommand.getStrongPasswordSuggestions.rawValue:
				// As the macOS 27.3 helper answers (DEV-1532): the two passwords, and no STATUS.
				reply = strongPassword.map { ["typablePassword": .string($0), "alphanumericPassword": .string("alnum0fixture1x")] }
					?? ["STATUS": .int(HelperStatus.unknownAction.code)]
			case HelperCommand.didFillOneTimeCode.rawValue,
				HelperCommand.didFillGeneratedPassword.rawValue,
				HelperCommand.newAccountForURL.rawValue,
				HelperCommand.setPasswordForLoginNameAndURL.rawValue:
				reply = ["STATUS": .int(0)]
			default:
				reply = ["STATUS": .int(HelperStatus.unknownAction.code)]
			}
		}

		return .object([
			"cmd": .int(Int64(request.cmd)),
			"payload": .object([
				"SMSG": .object([
					"TID": .string(tid),
					"SDATA": .string(server.encode(try server.sealReply(reply), prefix: true)),
				]),
			]),
		])
	}

	private static func pake(_ body: [String: JSONValue]) throws -> JSONValue {
		let data: Data = try JSONEncoder().encode(JSONValue.object(body))
		return .object([
			"cmd": .int(Int64(HelperCommand.handshake.rawValue)),
			"payload": .object(["PAKE": .string(data.base64EncodedString())]),
		])
	}
}
