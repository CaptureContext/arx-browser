import Foundation
@testable import PasswordsHelperClient
import Synchronization
import _ApplePasswordsHelper

/// Plays Apple's helper: answers the pairing with real SRP-6a for one code and the searches with
/// encrypted replies, from accounts the test gives it. It never starts a process.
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

	internal let code: String
	internal let accounts: [Account]
	private let state: Mutex<State> = .init(State())

	internal init(
		code: String = "123456",
		accounts: [Account] = []
	) {
		self.code = code
		self.accounts = accounts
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
			send: { [self] request in try respond(to: request) },
			stop: { [self] in state.withLock { $0.stopped += 1 } }
		)
	}

	internal func session() -> PasswordsHelperSession {
		PasswordsHelperSession(transport: transport)
	}

	// MARK: - Helper side

	private func respond(to request: HelperRequest) throws -> HelperResponse {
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

			default:
				return try search(request, state: &state)
			}
		}
	}

	private func handshake(_ request: HelperRequest, state: inout State) throws -> HelperResponse {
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

	private func search(_ request: HelperRequest, state: inout State) throws -> HelperResponse {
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
			default:
				reply = ["STATUS": .int(HelperStatus.unknownAction.code)]
			}
		}

		return HelperResponse(
			cmd: Int64(request.cmd),
			payload: .object([
				"SMSG": .object([
					"TID": .string(tid),
					"SDATA": .string(server.encode(try server.sealReply(reply), prefix: true)),
				]),
			])
		)
	}

	private static func pake(_ body: [String: JSONValue]) throws -> HelperResponse {
		let data: Data = try JSONEncoder().encode(JSONValue.object(body))
		return HelperResponse(
			cmd: Int64(HelperCommand.handshake.rawValue),
			payload: .object(["PAKE": .string(data.base64EncodedString())])
		)
	}
}
