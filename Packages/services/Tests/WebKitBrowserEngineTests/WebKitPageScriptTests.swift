import BrowserCore
import BrowserEngineClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Arx's scripts in a WebKit page (DEV-1353) keep Chromium's contract: the body of an async
/// function, its awaited return value as JSON, in a world of its own.
@Suite(.serialized)
@MainActor
internal struct WebKitPageScriptTests {
	private func loadedPage() async throws -> WebKitPage {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		page.load(URL(string: "data:text/html,<title>Fixture</title><p id=x>Hello</p><script>var pageSecret = 1</script>")!)
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		return page
	}

	private func run(_ script: String, on page: WebKitPage, maximumBytes: Int = 10_000) async throws -> BrowserScriptOutcome {
		try await page.evaluate(script, in: WebKitPage.scriptWorld, maximumBytes: maximumBytes, timeout: .seconds(5))
	}

	@Test
	internal func aScriptReadsTheDocumentAndReturnsJSON() async throws {
		let page = try await loadedPage()
		defer { page.close() }

		#expect(try await run("return document.getElementById('x').textContent", on: page) == .value("\"Hello\""))
		#expect(try await run("await new Promise(r => setTimeout(r, 10)); return { n: 2 }", on: page) == .value("{\"n\":2}"))
		#expect(try await run("return", on: page) == .undefined)
	}

	@Test
	internal func itRunsApartFromThePagesScripts() async throws {
		let page = try await loadedPage()
		defer { page.close() }

		#expect(try await run("return typeof pageSecret", on: page) == .value("\"undefined\""))
	}

	@Test
	internal func exceptionsSyntaxErrorsAndLimitsAreReported() async throws {
		let page = try await loadedPage()
		defer { page.close() }

		#expect(try await run("throw new TypeError('nope')", on: page) == .exception(name: "TypeError", message: "nope"))
		guard case .syntaxError = try await run("return (", on: page) else {
			Issue.record("A script that doesn't parse is a syntax error")
			return
		}
		await #expect(throws: BrowserDeveloperFailure.limitExceeded) {
			try await run("return 'x'.repeat(100)", on: page, maximumBytes: 10)
		}
		await #expect(throws: BrowserDeveloperFailure.timedOut) {
			try await page.evaluate("await new Promise(() => {})", in: WebKitPage.scriptWorld, maximumBytes: 100, timeout: .milliseconds(200))
		}
	}
}
