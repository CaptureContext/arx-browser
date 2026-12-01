import AppKit
import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumEngine

/// #8: HTTP sign-in prompts' exports sit outside the ABI table.
@Suite(.serialized)
@MainActor
internal struct ChromiumHttpAuthPromptTests {
	@Test
	internal func promptsAreReadAndAnswered() async throws {
		let fixture = HttpAuthPromptFixture()
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		#expect(fixture.runtime.supportsHttpAuthPrompts)

		var heard: [(UInt64, UInt64)] = []
		fixture.runtime.observeHttpAuthPrompts { page, token in heard.append((page.identifier, token)) }
		let handler = try #require(HttpAuthPromptFixture.handler)
		handler(HttpAuthPromptFixture.context, page.identifier, 7)
		handler(HttpAuthPromptFixture.context, 99, 8)
		handler(HttpAuthPromptFixture.context, page.identifier, 0)
		#expect(heard.map(\.1) == [7, 0])

		HttpAuthPromptFixture.json = """
		{"token":"18446744073709551615","origin":"http://127.0.0.1:8080","host":"127.0.0.1:8080",\
		"realm":"Sunshine","scheme":"basic","proxy":false,"secure":true}
		"""
		let prompt = try #require(fixture.runtime.httpAuthPrompt(on: page))
		#expect(prompt == .init(
			token: .max,
			origin: "http://127.0.0.1:8080",
			host: "127.0.0.1:8080",
			realm: "Sunshine",
			scheme: "basic",
			proxy: false,
			secure: true
		))

		#expect(fixture.runtime.answerHttpAuthPrompt(on: page, token: 7, credentials: ("admin", "pässword")))
		#expect(fixture.runtime.answerHttpAuthPrompt(on: page, token: 8, credentials: nil))
		#expect(HttpAuthPromptFixture.answers.map(\.token) == [7, 8])
		#expect(HttpAuthPromptFixture.answers.map(\.username) == ["admin", nil])
		#expect(HttpAuthPromptFixture.answers.map(\.password) == ["pässword", nil])

		fixture.runtime.observeHttpAuthPrompts(nil)
		#expect(HttpAuthPromptFixture.handler == nil)
	}

	@Test
	internal func aPageWithoutAPromptReadsNil() async throws {
		let fixture = HttpAuthPromptFixture()
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		#expect(fixture.runtime.httpAuthPrompt(on: page) == nil)
	}
}

@MainActor
private final class HttpAuthPromptFixture {
	fileprivate static var view: NSView = .init()
	fileprivate static var handler: ChromiumHttpAuthPromptHandler?
	fileprivate static var context: UnsafeMutableRawPointer?
	nonisolated(unsafe) fileprivate static var json: String = ""
	fileprivate static var answers: [(token: UInt64, username: String?, password: String?)] = []
	fileprivate let runtime: ChromiumRuntime

	fileprivate init() {
		Self.handler = nil
		Self.context = nil
		Self.json = ""
		Self.answers = []
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { HttpAuthPromptFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		runtime.optionalExports.httpAuthPrompts = .init(
			setHandler: { handler, context in
				MainActor.assumeIsolated {
					HttpAuthPromptFixture.handler = handler
					HttpAuthPromptFixture.context = context
				}
			},
			copy: { _, buffer, capacity in HttpAuthPromptFixture.copy(buffer, capacity) },
			answer: { _, token, username, password in
				let username = username.map { String(cString: $0) }
				let password = password.map { String(cString: $0) }
				MainActor.assumeIsolated { HttpAuthPromptFixture.answers.append((token, username, password)) }
				return true
			}
		)
		runtime.didBecomeReady()
	}

	nonisolated fileprivate static func copy(
		_ buffer: UnsafeMutablePointer<CChar>?,
		_ capacity: Int
	) -> Int {
		let bytes = Array(json.utf8)
		if let buffer, capacity > bytes.count {
			for (index, byte) in bytes.enumerated() { buffer[index] = CChar(bitPattern: byte) }
			buffer[bytes.count] = 0
		}
		return bytes.count
	}
}
