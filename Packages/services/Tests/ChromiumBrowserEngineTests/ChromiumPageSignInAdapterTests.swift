import AppKit
import BrowserCore
import BrowserEngineClient
import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumBrowserEngine
@testable import ChromiumEngine

/// #8: the engine's HTTP sign-in prompts as the app reads them.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct ChromiumPageSignInAdapterTests {
	@Test
	internal func promptsReachTheirTabAndAPageThatGoesClosesItsPrompt() async throws {
		let fixture = SignInFixture()
		defer { fixture.runtime.finish() }
		let engine = ChromiumBrowserEngine(runtime: fixture.runtime, profileID: .init(rawValue: UUID()))
		let page = try fixture.runtime.makePage()
		let tab = Tab.ID(rawValue: UUID())
		engine.setPage(page, for: tab)

		var events = engine.pageSignIns.events().makeAsyncIterator()
		let handler = try #require(SignInFixture.handler)
		SignInFixture.json = """
		{"token":"5","origin":"http://10.0.0.2","host":"10.0.0.2","realm":"Router","scheme":"digest","proxy":false,"secure":false}
		"""
		handler(SignInFixture.context, page.identifier, 5)
		let opened = await events.next()
		#expect(opened == .init(
			tabID: tab,
			prompt: .init(token: 5, origin: "http://10.0.0.2", host: "10.0.0.2", realm: "Router", scheme: "digest", isSecure: false)
		))

		// The page leaves before the engine's posted withdrawal can name its tab.
		engine.removePage(tab)
		let closed = await events.next()
		#expect(closed == .init(tabID: tab, prompt: nil))
	}
}

@MainActor
private final class SignInFixture {
	fileprivate static var view: NSView = .init()
	fileprivate static var handler: ChromiumHttpAuthPromptHandler?
	fileprivate static var context: UnsafeMutableRawPointer?
	nonisolated(unsafe) fileprivate static var json: String = ""
	fileprivate let runtime: ChromiumRuntime

	fileprivate init() {
		Self.handler = nil
		Self.context = nil
		Self.json = ""
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { SignInFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		runtime.optionalExports.httpAuthPrompts = .init(
			setHandler: { handler, context in
				MainActor.assumeIsolated {
					SignInFixture.handler = handler
					SignInFixture.context = context
				}
			},
			copy: { _, buffer, capacity in
				let bytes = Array(SignInFixture.json.utf8)
				if let buffer, capacity > bytes.count {
					for (index, byte) in bytes.enumerated() { buffer[index] = CChar(bitPattern: byte) }
					buffer[bytes.count] = 0
				}
				return bytes.count
			},
			answer: { _, _, _, _ in true }
		)
		runtime.didBecomeReady()
	}
}
