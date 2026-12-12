import Foundation
import _ApplePasswordsHelper

/// How a session reaches the helper: Arx's own child process, or a fake in tests.
internal struct PasswordsHelperTransport: Sendable {
	/// Sends a request and waits up to the given time for its reply.
	internal var send: @Sendable (HelperRequest, Duration) async throws -> HelperResponse

	/// Sends a request without waiting for a reply, as Apple's extension sends reports and saves
	/// (DEV-1532): the helper answers some of them late or never, and a request waiting for that
	/// answer held up every request after it.
	internal var post: @Sendable (HelperRequest) async throws -> Void
	internal var stop: @Sendable () -> Void
}

extension PasswordsHelperTransport {
	/// Starts Apple's helper on first use, as a child of Arx, and talks to it over its standard input
	/// and output the way a browser talks to a native messaging host. Nothing goes through a socket or
	/// a file.
	///
	/// The helper process stays up between requests, and pairing with it, until it quits or Arx
	/// disconnects.
	internal static func live(timeout: Duration = .seconds(30)) -> Self {
		let host: PasswordsHelperHost = .init(timeout: timeout)
		return Self(
			send: { request, timeout in try await host.send(request, timeout: timeout) },
			post: { request in try await host.post(request) },
			stop: { host.stop() }
		)
	}
}

/// A frame that doesn't read as a helper reply (DEV-1532). It carries the frame's shape for the log:
/// its `cmd`, `STATUS` and key names, never a value.
internal struct PasswordsHelperUnreadableReply: Error, Sendable, Equatable {
	internal let shape: String
}

extension PasswordsHelperTransport {
	/// Reads a reply frame as the helper sent it, or throws ``PasswordsHelperUnreadableReply``.
	internal static func reply(from frame: Data) throws -> HelperResponse {
		do {
			return try JSONDecoder().decode(HelperResponse.self, from: frame)
		} catch {
			throw PasswordsHelperUnreadableReply(shape: shape(of: frame))
		}
	}

	/// A frame's `cmd`, its `STATUS` (at the top or in `payload`), its key names and those of each
	/// object in it, one level down: `cmd 14, STATUS none, keys [capabilities, cmd], capabilities [...]`.
	/// Never a value: no URL, account, password or code.
	internal static func shape(of frame: Data) -> String {
		guard let decoded = try? JSONDecoder().decode(JSONValue.self, from: frame) else { return "not JSON" }
		guard let object = decoded.objectValue else { return "not an object" }

		let command: String = object["cmd"]?.int64Value.map(String.init) ?? (object["cmd"] == nil ? "none" : "not a number")
		let status: String = (object["STATUS"] ?? object["payload"]?["STATUS"])?.int64Value.map(String.init) ?? "none"
		var parts: [String] = ["cmd \(command)", "STATUS \(status)", "keys \(PasswordsHelperSession.keys(of: decoded))"]
		for key in object.keys.sorted() {
			guard let nested = object[key]?.objectValue else { continue }
			parts.append("\(key) [" + nested.keys.sorted().joined(separator: ", ") + "]")
		}
		return parts.joined(separator: ", ")
	}
}

/// Owns the helper process. Requests run one at a time on their own queue: the helper's pipe
/// answers in order, and a reply may take as long as a Touch ID prompt.
private final class PasswordsHelperHost: @unchecked Sendable {
	private let timeout: Duration
	private let queue: DispatchQueue = .init(label: "dev.capturecontext.arx.passwords-helper")

	/// Touched on `queue` only.
	private var bridge: HelperBridge?
	private var helperURL: URL?

	init(timeout: Duration) {
		self.timeout = timeout
	}

	func send(_ request: HelperRequest, timeout: Duration) async throws -> HelperResponse {
		try await withCheckedThrowingContinuation { continuation in
			queue.async {
				continuation.resume(with: Result { try self.exchange(request, timeout: timeout) })
			}
		}
	}

	func post(_ request: HelperRequest) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
			queue.async {
				continuation.resume(with: Result {
					let bridge: HelperBridge = try self.running()
					do {
						try bridge.post(try JSONEncoder().encode(request))
					} catch PasswordsError.helperExited {
						self.bridge = nil
						bridge.stop()
						throw PasswordsError.helperExited
					}
				})
			}
		}
	}

	func stop() {
		queue.async {
			self.bridge?.stop()
			self.bridge = nil
		}
	}

	private func exchange(_ request: HelperRequest, timeout: Duration) throws -> HelperResponse {
		let isFresh: Bool = bridge == nil
		let bridge: HelperBridge = try running()
		let reply: Data
		do {
			reply = try bridge.sendRaw(try JSONEncoder().encode(request), timeout: timeout)
		} catch PasswordsError.helperExited {
			self.bridge = nil
			bridge.stop()

			// Ended before its first answer: the launch constraint is the likely reason. Reading the
			// helper's signature from disk says whether it has one.
			if isFresh, let helperURL, HelperDiscovery.hasParentLaunchConstraint(at: helperURL) == true {
				throw PasswordsError.helperBlockedByLaunchConstraint
			}
			throw PasswordsError.helperExited
		}
		return try PasswordsHelperTransport.reply(from: reply)
	}

	/// Where macOS keeps the helper when no native messaging manifest names it (macOS 27.3).
	private static let systemHelperPath: String =
		"/System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app/Contents/MacOS/PasswordManagerBrowserExtensionHelper"

	/// The helper the Chrome and Firefox native messaging manifests name, or the system's copy.
	private static func locateHelper() throws -> URL {
		if let url = try? HelperDiscovery.discoverHelper() { return url }
		guard FileManager.default.isExecutableFile(atPath: systemHelperPath) else { throw PasswordsError.helperMissing }
		return URL(fileURLWithPath: systemHelperPath)
	}

	/// A frame no request took (DEV-1532 diagnostics): a push, a late reply, or a reply under another
	/// `cmd` than the request's. Its `cmd` and top-level key names only.
	private static let logSkipped: @Sendable (Data) -> Void = { frame in
		let decoded: JSONValue? = try? JSONDecoder().decode(JSONValue.self, from: frame)
		let command: String = HelperBridge.command(of: frame).map { HelperCommand.describe($0) } ?? "no cmd"
		helperLog.notice("helper: skipped a frame, \(command, privacy: .public), keys \(PasswordsHelperSession.keys(of: decoded), privacy: .public)")
	}

	private func running() throws -> HelperBridge {
		if let bridge { return bridge }

		let url: URL = try Self.locateHelper()
		let bridge: HelperBridge = try .init(helperURL: url, timeout: timeout, skipped: Self.logSkipped)
		self.helperURL = url
		self.bridge = bridge
		return bridge
	}
}
