import Foundation
import _ApplePasswordsHelper

/// How a session reaches the helper: Arx's own child process, or a fake in tests.
internal struct PasswordsHelperTransport: Sendable {
	internal var send: @Sendable (HelperRequest) async throws -> HelperResponse
	internal var stop: @Sendable () -> Void
}

extension PasswordsHelperTransport {
	/// Starts Apple's helper on first use, as a child of Arx, and talks to it over its standard input
	/// and output the way a browser talks to a native messaging host. Nothing goes through a socket or
	/// a file.
	internal static func live(timeout: Duration = .seconds(30)) -> Self {
		let host: PasswordsHelperHost = .init(timeout: timeout)
		return Self(
			send: { request in try await host.send(request) },
			stop: { host.stop() }
		)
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

	func send(_ request: HelperRequest) async throws -> HelperResponse {
		try await withCheckedThrowingContinuation { continuation in
			queue.async {
				continuation.resume(with: Result { try self.exchange(request) })
			}
		}
	}

	func stop() {
		queue.async {
			self.bridge?.stop()
			self.bridge = nil
		}
	}

	private func exchange(_ request: HelperRequest) throws -> HelperResponse {
		let isFresh: Bool = bridge == nil
		let bridge: HelperBridge = try running()
		let reply: Data
		do {
			reply = try bridge.sendRaw(try JSONEncoder().encode(request))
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
		return try JSONDecoder().decode(HelperResponse.self, from: reply)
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

	private func running() throws -> HelperBridge {
		if let bridge { return bridge }

		let url: URL = try Self.locateHelper()
		let bridge: HelperBridge = try .init(helperURL: url, timeout: timeout)
		self.helperURL = url
		self.bridge = bridge
		return bridge
	}
}
