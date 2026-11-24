import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page's before-unload (DEV-1361): Arx dispatches the event itself and asks the
/// question a Chromium page asks when the page cancels it.
@Suite(.serialized)
@MainActor
internal struct WebKitPageUnloadTests {
	/// A windowless page, which never has the person's activation: the tests that ask turn the
	/// activation check off, and record the question instead of showing it.
	private func page(
		_ body: String,
		requiresUse: Bool = false,
		leaves: Bool = false
	) async throws -> (WebKitPage, Questions) {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		let questions = Questions()
		page.unload.requiresUse = requiresUse
		page.unload.present = { question, _ in
			questions.asked.append(question)
			return leaves
		}
		page.load(URL(string: "data:text/html,<title>Fixture</title>\(body)")!)
		try await waitFor { !page.webView.isLoading && page.webView.url != nil && page.webView.title == "Fixture" }
		return (page, questions)
	}

	private func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 300 where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	/// How many times the page's own handler ran, read in the page's world.
	private func handlerRuns(_ page: WebKitPage) async throws -> Int {
		try await page.webView.evaluateJavaScript("window.runs || 0") as? Int ?? -1
	}

	@Test
	internal func aHandlerThatPreventsDefaultIsAskedAndStayKeepsThePage() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => { window.runs = (window.runs || 0) + 1; event.preventDefault(); })</script>"
		)
		defer { page.close() }

		#expect(await !page.permitsLeaving())
		#expect(questions.asked == [.untranslated(site: "")])
		#expect(try await handlerRuns(page) == 1)
	}

	@Test
	internal func aReturnValueOrAnOnbeforeunloadStringCancelsAndLeaveLetsItGo() async throws {
		let (setter, setterQuestions) = try await page(
			"<script>addEventListener('beforeunload', (event) => { event.returnValue = 'unsent'; })</script>",
			leaves: true
		)
		defer { setter.close() }
		#expect(await setter.permitsLeaving())
		#expect(setterQuestions.asked.count == 1)

		let (attribute, attributeQuestions) = try await page(
			"<script>onbeforeunload = () => 'unsent'</script>"
		)
		defer { attribute.close() }
		#expect(await !attribute.permitsLeaving())
		#expect(attributeQuestions.asked.count == 1)
	}

	@Test
	internal func aHandlerThatDoesntCancelOrNoneAtAllClosesWithoutAsking() async throws {
		let (quiet, quietQuestions) = try await page(
			"<script>addEventListener('beforeunload', () => { window.runs = (window.runs || 0) + 1; })</script>"
		)
		defer { quiet.close() }
		#expect(await quiet.permitsLeaving())
		#expect(quietQuestions.asked.isEmpty)
		#expect(try await handlerRuns(quiet) == 1)

		let (none, noneQuestions) = try await page("<p>Nothing to lose")
		defer { none.close() }
		#expect(await none.permitsLeaving())
		#expect(noneQuestions.asked.isEmpty)
	}

	@Test
	internal func aSameOriginFramesHandlerIsAskedToo() async throws {
		let frame = "<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>"
		let (page, questions) = try await page(
			"<iframe srcdoc=\"\(frame)\"></iframe>"
		)
		defer { page.close() }
		try await Task.sleep(for: .milliseconds(200))

		#expect(await !page.permitsLeaving())
		#expect(questions.asked.count == 1)
	}

	@Test
	internal func aPageThePersonNeverUsedRunsNoHandlers() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => { window.runs = (window.runs || 0) + 1; event.preventDefault(); })</script>",
			requiresUse: true
		)
		defer { page.close() }

		#expect(await page.permitsLeaving())
		#expect(questions.asked.isEmpty)
		#expect(try await handlerRuns(page) == 0)
	}

	@Test
	internal func aPageThatDoesntAnswerInTimeCloses() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => { const end = Date.now() + 1500; while (Date.now() < end) {} event.preventDefault(); })</script>"
		)
		defer { page.close() }
		page.unload.answerTimeLimit = .milliseconds(200)

		#expect(await page.permitsLeaving())
		#expect(questions.asked.isEmpty)
	}

	@Test
	internal func askersMeanwhileHearTheSameAnswerFromOneQuestion() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>",
			leaves: true
		)
		defer { page.close() }

		async let first = page.permitsLeaving()
		async let second = page.permitsLeaving()
		let answers = await [first, second]

		#expect(answers == [true, true])
		#expect(questions.asked.count == 1)
	}

	@Test
	internal func typingSetsTheFlagAndANewDocumentClearsIt() async throws {
		let (page, _) = try await page("<input id=field><textarea id=area></textarea>")
		defer { page.close() }
		#expect(!page.holdsTypedInput)
		#expect(page.formEdits == .clean)

		// A script's own events and values aren't the person's.
		_ = try await page.webView.evaluateJavaScript(
			"field.value = 'scripted'; field.dispatchEvent(new Event('input', { bubbles: true })); true"
		)
		try await Task.sleep(for: .milliseconds(200))
		#expect(!page.holdsTypedInput)

		// Editing as typing does, which WebKit reports as trusted input.
		_ = try await page.webView.evaluateJavaScript(
			"area.focus(); document.execCommand('insertText', false, 'draft'); true"
		)
		try await waitFor { page.holdsTypedInput }
		#expect(page.formEdits == .typed)

		page.load(URL(string: "data:text/html,<title>Next</title><p>Next")!)
		try await waitFor { page.webView.title == "Next" && !page.webView.isLoading }
		#expect(!page.holdsTypedInput)
		#expect(page.formEdits == .clean)
	}

	@Test
	internal func typedInputLetsAnUnusedPageBeAsked() async throws {
		let (page, questions) = try await page(
			"<textarea id=area></textarea><script>addEventListener('beforeunload', (event) => event.preventDefault())</script>",
			requiresUse: true
		)
		defer { page.close() }
		_ = try await page.webView.evaluateJavaScript(
			"area.focus(); document.execCommand('insertText', false, 'draft'); true"
		)
		try await waitFor { page.holdsTypedInput }

		#expect(await !page.permitsLeaving())
		#expect(questions.asked.count == 1)
	}

	@Test
	internal func leaveHoldsOnlyForTheDocumentItWasAskedAbout() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>"
		)
		defer { page.close() }

		// While the first question is up, the page replaces its document with another that cancels.
		var navigated = false
		page.unload.present = { question, _ in
			questions.asked.append(question)
			if !navigated {
				navigated = true
				page.load(URL(string: "data:text/html,<title>Second</title><script>addEventListener('beforeunload', (event) => event.preventDefault())</script>")!)
				try? await waitFor { page.webView.title == "Second" && !page.webView.isLoading }
			}
			return true
		}

		#expect(await page.permitsLeaving())
		#expect(questions.asked.count == 2)
	}

	@Test
	internal func cancelKeepsThePageThoughItsDocumentChanged() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>"
		)
		defer { page.close() }
		page.unload.present = { question, _ in
			questions.asked.append(question)
			page.load(URL(string: "data:text/html,<title>Second</title><p>Nothing to ask")!)
			try? await waitFor { page.webView.title == "Second" && !page.webView.isLoading }
			return false
		}

		#expect(await !page.permitsLeaving())
		#expect(questions.asked.count == 1)
	}

	@Test
	internal func aClosedPageLetsGo() async throws {
		let (page, questions) = try await page(
			"<script>addEventListener('beforeunload', (event) => event.preventDefault())</script>"
		)
		page.close()

		#expect(await page.permitsLeaving())
		#expect(questions.asked.isEmpty)
	}
}

@MainActor
private final class Questions {
	internal var asked: [WebKitLeaveQuestion] = []
}
