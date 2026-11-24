import BrowserCore
import BrowserEngineClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// The router asks a WebKit page's before-unload before it closes the tab or navigates it away
/// (DEV-1361), as it asks a Chromium page's.
@Suite(.serialized)
@MainActor
internal struct PageEngineRouterUnloadTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private static let cancels: String = "<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>"

	/// A WebKit tab at the listed address showing `body`, with no network, whose question is
	/// recorded and answered `leaves`.
	private func webKitPage(
		_ fixture: RouterFixture,
		body: String,
		leaves: Bool,
		asked: Asked
	) async throws -> (Tab, WebKitPage) {
		let netflix = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com/browse")!)
		)
		try await fixture.client.open(netflix)
		let page = try #require(fixture.router.pages.page(netflix.id))
		page.unload.requiresUse = false
		page.unload.present = { question, _ in
			asked.questions.append(question)
			return leaves
		}
		page.webView.loadHTMLString(
			"<html><title>Netflix</title><body>\(body)</body></html>",
			baseURL: URL(string: "https://www.netflix.com/browse")!
		)
		try await fixture.waitFor {
			!page.webView.isLoading && page.webView.url?.host() == "www.netflix.com" && page.webView.title == "Netflix"
		}
		return (netflix, page)
	}

	@Test
	internal func closingAWebKitPageThatCancelsAsksAndItsAnswerHolds() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (stays, _) = try await webKitPage(fixture, body: Self.cancels, leaves: false, asked: asked)

		#expect(await !fixture.client.permitsClosing(stays.id))
		#expect(asked.questions == [.untranslated(site: "www.netflix.com")])

		let (leaves, _) = try await webKitPage(fixture, body: Self.cancels, leaves: true, asked: asked)
		#expect(await fixture.client.permitsClosing(leaves.id))
		#expect(asked.questions.count == 2)

		// Chromium's pages are still Chromium's to ask.
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)
	}

	@Test
	internal func aWebKitPageWithNothingToAskClosesWithoutAQuestion() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (tab, _) = try await webKitPage(fixture, body: "<p>Nothing typed", leaves: false, asked: asked)

		#expect(await fixture.client.permitsClosing(tab.id))
		#expect(asked.questions.isEmpty)
	}

	@Test
	internal func aTypedAddressAsksAndStayKeepsTheDocument() async throws {
		let fixture = RouterFixture()
		fixture.preferences.sites.append("next.example")
		let asked = Asked()
		let (tab, page) = try await webKitPage(fixture, body: Self.cancels, leaves: false, asked: asked)

		try await fixture.client.command(tab.id, .navigate(URL(string: "https://next.example/")!))

		#expect(asked.questions.count == 1)
		#expect(page.webView.url?.host() == "www.netflix.com")
		#expect(fixture.router.engine(tab.id) == .webKit)
	}

	@Test
	internal func aFragmentOfTheSameDocumentAsksNothing() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (tab, page) = try await webKitPage(fixture, body: Self.cancels, leaves: false, asked: asked)

		try await fixture.client.command(tab.id, .navigate(URL(string: "https://www.netflix.com/browse#row")!))

		#expect(asked.questions.isEmpty)
		try await fixture.waitFor { page.webView.url?.fragment == "row" }

		// The same address without a fragment loads the document again, which asks.
		try await fixture.client.command(tab.id, .navigate(URL(string: "https://www.netflix.com/browse")!))
		#expect(asked.questions.count == 1)
	}

	@Test
	internal func aTypedAddressLoadsAfterLeave() async throws {
		let fixture = RouterFixture()
		fixture.preferences.sites.append("next.example")
		let asked = Asked()
		let (tab, page) = try await webKitPage(fixture, body: Self.cancels, leaves: true, asked: asked)

		try await fixture.client.command(tab.id, .navigate(URL(string: "https://next.example/")!))

		#expect(asked.questions.count == 1)
		#expect(page.webView.url?.host() == "next.example")
	}

	@Test
	internal func movingToChromiumAsksAndStayKeepsTheTabInWebKit() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (tab, page) = try await webKitPage(fixture, body: Self.cancels, leaves: false, asked: asked)
		let opened = fixture.chromium.opened

		// A typed address off the list, and the site menu's Open in Chromium.
		try await fixture.client.command(tab.id, .navigate(URL(string: "https://news.example/")!))
		#expect(await !fixture.router.move(tab.id, to: .chromium, url: nil))

		#expect(asked.questions.count == 2)
		#expect(fixture.router.engine(tab.id) == .webKit)
		#expect(fixture.router.pages.page(tab.id) === page)
		#expect(fixture.chromium.opened == opened)
	}

	@Test
	internal func movingToChromiumAfterLeaveGoes() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (tab, _) = try await webKitPage(fixture, body: Self.cancels, leaves: true, asked: asked)

		#expect(await fixture.router.move(tab.id, to: .chromium, url: nil))

		#expect(asked.questions.count == 1)
		#expect(fixture.router.engine(tab.id) == .chromium)
		#expect(fixture.router.pages.page(tab.id) == nil)
	}

	@Test
	internal func formEditsReportWhatThePersonTypedIntoAWebKitPage() async throws {
		let fixture = RouterFixture()
		let asked = Asked()
		let (tab, page) = try await webKitPage(fixture, body: "<textarea id=area></textarea>", leaves: false, asked: asked)

		#expect(await fixture.client.formEdits(tab.id) == .clean)
		_ = try await page.webView.evaluateJavaScript("area.focus(); document.execCommand('insertText', false, 'draft'); true")
		try await fixture.waitFor { page.holdsTypedInput }
		#expect(await fixture.client.formEdits(tab.id) == .typed)

		// Closing its window keeps a WebKit page loaded, with its draft: nothing to ask then.
		#expect(!fixture.client.tabHoldsUnsavedInput(tab.id))
	}
}

@MainActor
private final class Asked {
	internal var questions: [WebKitLeaveQuestion] = []
}
