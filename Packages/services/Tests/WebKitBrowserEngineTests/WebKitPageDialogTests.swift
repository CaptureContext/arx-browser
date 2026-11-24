import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page's JavaScript dialogs (DEV-1363): `window.prompt` shows the page's message with its
/// suggested text, and answers the text, or `null` for Cancel; `alert` and `confirm` keep theirs.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct WebKitPageDialogTests {
	private func page(answering answer: WebKitPageDialog.Answer) -> (WebKitPage, () -> [WebKitPageDialog]) {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		page.dialogButtons = { .init(ok: "Fine", cancel: "Never mind") }
		var shown: [WebKitPageDialog] = []
		page.presentDialog = { dialog in
			shown.append(dialog)
			var answer = answer
			if answer.text == nil { answer.text = dialog.text }
			return answer
		}
		return (page, { shown })
	}

	private func title(
		of page: WebKitPage,
		after script: String
	) async throws -> String? {
		page.load(URL(string: "data:text/html,<script>\(script)</script>".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)!)
		for _ in 0 ..< 200 where (page.webView.title ?? "").isEmpty {
			try await Task.sleep(for: .milliseconds(20))
		}
		return page.webView.title
	}

	@Test
	internal func okAnswersTheTypedText() async throws {
		let (page, shown) = page(answering: .init(button: 0, text: "Bob"))
		defer { page.close() }

		let title = try await title(of: page, after: "document.title = 'answer:' + prompt('Your name?', 'Ann')")

		#expect(title == "answer:Bob")
		#expect(shown() == [.init(message: "Your name?", host: "", buttons: ["Fine", "Never mind"], text: "Ann")])
	}

	@Test
	internal func okWithTheSuggestedTextAnswersIt() async throws {
		let (page, _) = page(answering: .init(button: 0))
		defer { page.close() }

		#expect(try await title(of: page, after: "document.title = 'answer:' + prompt('Your name?', 'Ann')") == "answer:Ann")
	}

	@Test
	internal func cancelAnswersNull() async throws {
		let (page, shown) = page(answering: .init(button: 1))
		defer { page.close() }

		#expect(try await title(of: page, after: "document.title = 'answer:' + prompt('Your name?')") == "answer:null")
		#expect(shown().first?.text == "")
	}

	@Test
	internal func confirmAndAlertKeepTheirButtons() async throws {
		let (page, shown) = page(answering: .init(button: 0))
		defer { page.close() }

		let title = try await title(of: page, after: "alert('Hello'); document.title = 'confirm:' + confirm('Sure?')")

		#expect(title == "confirm:true")
		#expect(shown().map(\.buttons) == [["Fine"], ["Fine", "Never mind"]])
		#expect(shown().allSatisfy { $0.text == nil })
	}
}
