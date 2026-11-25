import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page's links for other apps go to the App Links prompt, as a Chromium page's do
/// (DEV-857): the page reports them, with the asking origin and whether the person clicked, and
/// follows none of them itself.
@Suite(.serialized)
@MainActor
internal struct WebKitPageExternalLinkTests {
	private static let html: String = """
	<title>Links</title>
	<a id="mail" href="mailto:someone@example.com">Write</a>
	"""

	private func loadedPage() async throws -> (WebKitPage, LoopbackPageServer, URL) {
		let server = try LoopbackPageServer(pages: ["/": Self.html])
		let base = try await server.start()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		page.load(base.appending(path: "/"))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		return (page, server, base)
	}

	private func wait(
		_ seconds: Double = 5,
		until condition: () -> Bool
	) async throws {
		for _ in 0 ..< Int(seconds * 50) where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	@Test
	internal func aClickedAppLinkIsReportedWithItsOriginAndFollowedNowhere() async throws {
		let (page, server, base) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}
		var requests: [WebKitExternalLinkRequest] = []
		page.onExternalLink = { requests.append($0) }

		_ = try await page.webView.callAsyncJavaScript(
			"document.getElementById('mail').click(); return true;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		try await wait { requests.count == 1 }
		let request = try #require(requests.first)
		#expect(request.url.absoluteString == "mailto:someone@example.com")
		#expect(request.sourceOrigin == "http://127.0.0.1:\(base.port ?? 0)")
		#expect(request.hasUserGesture)
		#expect(!request.isRedirect)

		// The page stays where it was.
		try await Task.sleep(for: .milliseconds(200))
		#expect(page.webView.url?.host() == "127.0.0.1")
	}

	@Test
	internal func aScriptsRedirectToAnAppIsReportedAsOne() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}
		var requests: [WebKitExternalLinkRequest] = []
		page.onExternalLink = { requests.append($0) }

		_ = try await page.webView.callAsyncJavaScript(
			"location.href = 'slack://channel?team=T1&id=C1'; return true;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		try await wait { requests.count == 1 }
		let request = try #require(requests.first)
		#expect(request.url.scheme == "slack")
		#expect(!request.hasUserGesture)
		#expect(request.isRedirect)
	}
}
