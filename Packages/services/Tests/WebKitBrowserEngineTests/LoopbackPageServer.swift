import Foundation
import Network
import Synchronization

/// A loopback HTTP server for page tests (DEV-1362): answers each path with its HTML, and an empty
/// page for any other, so a page has a real `http://127.0.0.1` origin, which site settings and
/// secure-context APIs need and a `data:` page lacks.
internal final class LoopbackPageServer: @unchecked Sendable {
	private let pages: [String: String]
	private let listener: NWListener
	private let queue: DispatchQueue = .init(label: "LoopbackPageServer")
	private let lock: NSLock = .init()
	private var paths: [String] = []

	internal init(pages: [String: String]) throws {
		self.pages = pages
		self.listener = try NWListener(using: .tcp, on: .any)
	}

	/// Starts listening on 127.0.0.1 and returns the server's base address.
	internal func start() async throws -> URL {
		listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
		let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
			let resumed = Mutex(false)
			listener.stateUpdateHandler = { [listener] state in
				switch state {
				case .ready:
					if resumed.withLock({ let was = $0; $0 = true; return !was }) {
						continuation.resume(returning: listener.port?.rawValue ?? 0)
					}
				case let .failed(error):
					if resumed.withLock({ let was = $0; $0 = true; return !was }) {
						continuation.resume(throwing: error)
					}
				default: break
				}
			}
			listener.start(queue: queue)
		}
		return URL(string: "http://127.0.0.1:\(port)")!
	}

	/// Every path requested, in order.
	internal var requestedPaths: [String] {
		lock.withLock { paths }
	}

	internal func stop() {
		listener.cancel()
	}

	private func serve(_ connection: NWConnection) {
		connection.start(queue: queue)
		receive(connection, buffer: Data())
	}

	private func receive(
		_ connection: NWConnection,
		buffer: Data
	) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
			guard let self else { return }
			var buffer = buffer
			if let data { buffer.append(data) }
			if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
				let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
				self.respond(to: head, on: connection)
			} else if error == nil, !isComplete {
				self.receive(connection, buffer: buffer)
			} else {
				connection.cancel()
			}
		}
	}

	private func respond(
		to head: String,
		on connection: NWConnection
	) {
		let path = head.components(separatedBy: "\r\n").first?
			.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
		lock.withLock { paths.append(path) }
		let body = Data((pages[path] ?? "<!doctype html><title>empty</title>").utf8)
		var response = "HTTP/1.1 200 OK\r\n"
		response += "Content-Type: text/html; charset=utf-8\r\n"
		response += "Content-Length: \(body.count)\r\n"
		response += "Connection: close\r\n\r\n"
		var data = Data(response.utf8)
		data.append(body)
		connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
	}
}
