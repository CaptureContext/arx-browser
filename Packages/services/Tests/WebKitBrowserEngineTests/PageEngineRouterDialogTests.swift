import BrowserCore
import BrowserEngineClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Agents read and answer a WebKit page's alert, confirm and prompt through the engine client
/// (DEV-1375), as a Chromium page's: a windowless page waits for the answer instead of a modal
/// alert, and an answer binds to the dialog's token and the final authorization.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct PageEngineRouterDialogTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	/// A WebKit tab in no window whose page runs `script` once loaded.
	private func webKitPage(
		_ fixture: RouterFixture,
		script: String
	) async throws -> (Tab, WebKitPage) {
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com/browse")!)
		)
		try await fixture.client.open(tab)
		let page = try #require(fixture.router.pages.page(tab.id))
		page.webView.loadHTMLString(
			"<html><title>Loaded</title><body><script>setTimeout(() => { \(script) }, 0)</script></body></html>",
			baseURL: URL(string: "https://www.netflix.com/browse")!
		)
		return (tab, page)
	}

	private func dialog(
		_ fixture: RouterFixture,
		_ tab: Tab
	) async throws -> BrowserPageDialog {
		try await fixture.waitFor { fixture.client.pageDialog(tab.id) != nil }
		return try #require(fixture.client.pageDialog(tab.id))
	}

	private func title(
		_ fixture: RouterFixture,
		_ page: WebKitPage,
		startingWith prefix: String
	) async throws -> String? {
		try await fixture.waitFor { page.webView.title?.hasPrefix(prefix) == true }
		return page.webView.title
	}

	@Test
	internal func aPromptIsReadAndAnsweredWithTheAgentsText() async throws {
		let fixture = RouterFixture()
		let (tab, page) = try await webKitPage(fixture, script: "document.title = 'answer:' + prompt('Your name?', 'Ann')")
		defer { page.close() }

		let dialog = try await dialog(fixture, tab)
		#expect(dialog.kind == .prompt)
		#expect(dialog.message == "Your name?")
		#expect(dialog.defaultPrompt == "Ann")

		#expect(fixture.client.answerPageDialog(tab.id, dialog, true, "Bob", { true }) == .answered)
		#expect(try await title(fixture, page, startingWith: "answer:") == "answer:Bob")
		#expect(fixture.client.pageDialog(tab.id) == nil)
	}

	@Test
	internal func acceptingAPromptWithoutTextAnswersItsSuggestion() async throws {
		let fixture = RouterFixture()
		let (tab, page) = try await webKitPage(fixture, script: "document.title = 'answer:' + prompt('Your name?', 'Ann')")
		defer { page.close() }

		let dialog = try await dialog(fixture, tab)
		#expect(fixture.client.answerPageDialog(tab.id, dialog, true, nil, { true }) == .answered)
		#expect(try await title(fixture, page, startingWith: "answer:") == "answer:Ann")
	}

	@Test
	internal func confirmAndAlertAreReadByKindAndDismissed() async throws {
		let fixture = RouterFixture()
		let (tab, page) = try await webKitPage(
			fixture,
			script: "alert('Hello'); document.title = 'confirm:' + confirm('Sure?')"
		)
		defer { page.close() }

		let alert = try await dialog(fixture, tab)
		#expect(alert.kind == .alert)
		#expect(alert.message == "Hello")
		#expect(fixture.client.answerPageDialog(tab.id, alert, false, nil, { true }) == .answered)

		try await fixture.waitFor { fixture.client.pageDialog(tab.id)?.kind == .confirm }
		let confirm = try #require(fixture.client.pageDialog(tab.id))
		#expect(confirm.token != alert.token)
		#expect(fixture.client.answerPageDialog(tab.id, confirm, false, nil, { true }) == .answered)
		#expect(try await title(fixture, page, startingWith: "confirm:") == "confirm:false")
	}

	@Test
	internal func aStaleTokenDeniedAuthorizationOrTextForAConfirmLeaveTheDialogWaiting() async throws {
		let fixture = RouterFixture()
		let (tab, page) = try await webKitPage(fixture, script: "document.title = 'confirm:' + confirm('Sure?')")
		defer { page.close() }

		let dialog = try await dialog(fixture, tab)
		var stale = dialog
		stale.token = "0123456789abcdef"
		#expect(fixture.client.answerPageDialog(tab.id, stale, true, nil, { true }) == .stale)
		#expect(fixture.client.answerPageDialog(tab.id, dialog, true, "text", { true }) == .invalid)
		#expect(fixture.client.answerPageDialog(tab.id, dialog, true, nil, { false }) == .denied)
		#expect(fixture.client.pageDialog(tab.id) == dialog)

		#expect(fixture.client.answerPageDialog(tab.id, dialog, true, nil, { true }) == .answered)
		#expect(try await title(fixture, page, startingWith: "confirm:") == "confirm:true")
	}

	@Test
	internal func closingThePageEndsItsWait() async throws {
		let fixture = RouterFixture()
		let (tab, page) = try await webKitPage(fixture, script: "confirm('Sure?')")

		_ = try await dialog(fixture, tab)
		page.close()

		#expect(page.pendingDialog == nil)
	}
}
