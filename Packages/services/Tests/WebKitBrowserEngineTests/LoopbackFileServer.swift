import Foundation
import Network
import Synchronization

/// A loopback HTTP server for download tests (DEV-1357): `/file` answers an attachment of
/// `size` bytes, sent in `chunks` with `delay` between them, with byte ranges and an ETag, so
/// a paused transfer can ask for the rest. `/plain` sends the same file without ranges.
internal final class LoopbackFileServer: @unchecked Sendable {
	internal let size: Int
	internal let chunks: Int
	internal let delay: Duration
	private let listener: NWListener
	private let queue: DispatchQueue = .init(label: "LoopbackFileServer")
	private let lock: NSLock = .init()
	private var ranges: [Int] = []

	internal init(
		size: Int,
		chunks: Int = 1,
		delay: Duration = .zero
	) throws {
		self.size = size
		self.chunks = chunks
		self.delay = delay
		self.listener = try NWListener(using: .tcp, on: .any)
	}

	/// The first byte each request that asked for a range started from.
	internal var requestedRanges: [Int] {
		lock.withLock { ranges }
	}

	internal static func byte(at offset: Int) -> UInt8 {
		UInt8(ascii: "a") + UInt8(offset % 26)
	}

	internal static func payload(_ range: Range<Int>) -> Data {
		Data(range.map(byte(at:)))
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

	internal func stop() {
		listener.cancel()
	}

	private func serve(_ connection: NWConnection) {
		connection.start(queue: queue)
		receiveRequest(connection, buffer: Data())
	}

	private func receiveRequest(
		_ connection: NWConnection,
		buffer: Data
	) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
			guard let self else { return }
			var buffer = buffer
			if let data { buffer.append(data) }
			if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
				let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
				Task { await self.respond(to: head, on: connection) }
			} else if error == nil, !isComplete {
				self.receiveRequest(connection, buffer: buffer)
			} else {
				connection.cancel()
			}
		}
	}

	private func respond(
		to head: String,
		on connection: NWConnection
	) async {
		let lines = head.components(separatedBy: "\r\n")
		let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
		let rangeHeader = lines.first { $0.lowercased().hasPrefix("range:") }
		let ranged = path.hasPrefix("/file")
		var start = 0
		if ranged, let rangeHeader,
		   let value = rangeHeader.split(separator: "=").last?.split(separator: "-").first,
		   let offset = Int(value.trimmingCharacters(in: .whitespaces)), offset < size {
			start = offset
			lock.withLock { ranges.append(offset) }
		}

		var response = start > 0 ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
		response += "Content-Type: application/octet-stream\r\n"
		response += "Content-Disposition: attachment; filename=\"fixture.bin\"\r\n"
		response += "Content-Length: \(size - start)\r\n"
		if ranged {
			response += "Accept-Ranges: bytes\r\nETag: \"fixture-1\"\r\n"
			if start > 0 { response += "Content-Range: bytes \(start)-\(size - 1)/\(size)\r\n" }
		}
		response += "Connection: close\r\n\r\n"
		guard await send(Data(response.utf8), on: connection) else { return }

		let chunk = max(1, size / max(1, chunks))
		var offset = start
		while offset < size {
			let end = min(size, offset + chunk)
			guard await send(Self.payload(offset ..< end), on: connection) else { return }
			offset = end
			if delay > .zero { try? await Task.sleep(for: delay) }
		}
		connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
	}

	private func send(
		_ data: Data,
		on connection: NWConnection
	) async -> Bool {
		await withCheckedContinuation { continuation in
			connection.send(content: data, completion: .contentProcessed { error in
				continuation.resume(returning: error == nil)
			})
		}
	}
}
