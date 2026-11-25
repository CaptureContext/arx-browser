import Foundation
import Network
import Synchronization

/// A loopback HTTP server for page tests (DEV-1362): answers each path with its HTML, and an empty
/// page for any other, so a page has a real `http://127.0.0.1` origin, which site settings and
/// secure-context APIs need and a `data:` page lacks. A file (DEV-1366) answers with its type and
/// byte ranges, as WebKit's media loader asks for them.
internal final class LoopbackPageServer: @unchecked Sendable {
	internal struct File: Sendable {
		internal var type: String
		internal var data: Data
	}

	private let pages: [String: String]
	private let files: [String: File]
	private let listener: NWListener
	private let queue: DispatchQueue = .init(label: "LoopbackPageServer")
	private let lock: NSLock = .init()
	private var paths: [String] = []

	internal init(
		pages: [String: String],
		files: [String: File] = [:]
	) throws {
		self.pages = pages
		self.files = files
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
		let lines = head.components(separatedBy: "\r\n")
		let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
		lock.withLock { paths.append(path) }
		var response: String
		let body: Data
		if let file = files[path] {
			let range = lines.lazy
				.first { $0.lowercased().hasPrefix("range: bytes=") }
				.flatMap { Self.range($0, count: file.data.count) }
			if let range {
				body = file.data.subdata(in: range)
				response = "HTTP/1.1 206 Partial Content\r\n"
				response += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(file.data.count)\r\n"
			} else {
				body = file.data
				response = "HTTP/1.1 200 OK\r\n"
			}
			response += "Content-Type: \(file.type)\r\n"
			response += "Accept-Ranges: bytes\r\n"
		} else {
			body = Data((pages[path] ?? "<!doctype html><title>empty</title>").utf8)
			response = "HTTP/1.1 200 OK\r\n"
			response += "Content-Type: text/html; charset=utf-8\r\n"
		}
		response += "Content-Length: \(body.count)\r\n"
		response += "Connection: close\r\n\r\n"
		var data = Data(response.utf8)
		data.append(body)
		connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
	}

	/// The byte range a `Range: bytes=a-b` line asks for, within `count` bytes.
	private static func range(
		_ line: String,
		count: Int
	) -> Range<Int>? {
		let spec = line.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
		let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
		guard parts.count == 2, count > 0 else { return nil }

		let start = parts[0] ?? max(count - (parts[1] ?? count), 0)
		let end = parts[0] == nil ? count - 1 : min(parts[1] ?? count - 1, count - 1)
		guard start <= end, start < count else { return nil }

		return start ..< end + 1
	}
}
