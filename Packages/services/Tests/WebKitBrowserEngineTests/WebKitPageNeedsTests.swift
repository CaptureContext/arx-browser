import BrowserAutomationClient
import BrowserCore
import BrowserEngineClient
import Foundation
import Testing

@testable import WebKitBrowserEngine

/// DEV-1377: the app's needs script on real windowless WebKit pages over loopback, run through the
/// router's translation world as the app runs it for an agent's read. It finds what the page shows
/// and reads no field's value.
@Suite(.serialized)
@MainActor
internal struct WebKitPageNeedsTests {
	private static let pages: [String: String] = [
		"/sign-in": """
		<!doctype html><title>Sign in</title>
		<form><input name=email><input type=password name=password value=secret></form>
		""",
		"/code": """
		<!doctype html><title>Code</title>
		<input autocomplete="one-time-code" name=x>
		<div class="g-recaptcha" data-sitekey="k" style="width:300px;height:80px"></div>
		""",
		"/named-code": """
		<!doctype html><title>Named code</title>
		<input name="verification_code" aria-label="Verification code">
		""",
		"/quiet": """
		<!doctype html><title>Quiet</title>
		<input type=password style="display:none">
		<input name=card autocomplete="cc-csc" placeholder="Security code">
		<iframe src="about:blank#recaptcha/api2/anchor?size=invisible" width=10 height=10></iframe>
		<div class="g-recaptcha" data-size="invisible"></div>
		<input name=postal placeholder="Postal code">
		""",
	]

	private func needs(at path: String) async throws -> [AutomationPageNeed]? {
		let server = try LoopbackPageServer(pages: Self.pages)
		defer { server.stop() }
		let base = try await server.start()
		let fixture = RouterFixture()
		fixture.preferences = .init(sites: ["127.0.0.1"])
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			restoration: .init(title: "", url: base.appending(path: path))
		)
		try await fixture.client.open(tab)
		let page = try #require(fixture.router.pages.page(tab.id))
		defer { page.close() }
		page.webView.frame = .init(x: 0, y: 0, width: 800, height: 600)
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.title?.isEmpty != false {
			try await Task.sleep(for: .milliseconds(20))
		}
		let outcome = try await fixture.client.evaluateTranslationScript(
			tab.id,
			AutomationPageNeeds.script,
			AutomationPageNeeds.maximumBytes,
			AutomationPageNeeds.timeoutMilliseconds
		)
		guard case let .value(json) = outcome else {
			Issue.record("The needs script answered \(outcome)")
			return nil
		}
		#expect(!json.contains("secret"))
		return AutomationPageNeeds.parse(json)
	}

	@Test
	internal func aPasswordFieldNeedsASignIn() async throws {
		#expect(try await needs(at: "/sign-in") == [.password])
	}

	@Test
	internal func aCodeFieldAndAVisibleCaptchaAreTheirOwnNeeds() async throws {
		#expect(try await needs(at: "/code") == [.oneTimeCode, .captcha])
		#expect(try await needs(at: "/named-code") == [.oneTimeCode])
	}

	@Test
	internal func hiddenFieldsCardCodesAndInvisibleCaptchasNeedNothing() async throws {
		#expect(try await needs(at: "/quiet") == [])
	}
}
