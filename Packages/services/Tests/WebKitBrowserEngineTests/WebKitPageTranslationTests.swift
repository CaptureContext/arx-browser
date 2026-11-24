import BrowserCore
import BrowserEngineClient
import Foundation
import PageTranslationClient
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// DEV-1356: the app's own translation scripts, run in a real WebKit page's translation world
/// as the router runs them, read the page's sentences, replace them and put the original back.
@Suite(.serialized)
@MainActor
internal struct WebKitPageTranslationTests {
	private static let document = """
	data:text/html;charset=utf-8,<html lang=fr><title>Fixture</title>\
	<p id=first>Bonjour <a href=%23>le monde</a>.</p><p id=second>Merci beaucoup</p>\
	<script>var __arxTranslation = 'the page'</script></html>
	"""

	private func loadedPage() async throws -> WebKitPage {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)

		// A viewport, so the scripts find the text in view.
		page.webView.frame = .init(x: 0, y: 0, width: 800, height: 600)
		page.load(try #require(URL(string: Self.document)))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.title != "Fixture" {
			try await Task.sleep(for: .milliseconds(20))
		}
		return page
	}

	private func translation(_ script: String, on page: WebKitPage) async throws -> BrowserScriptOutcome {
		try await page.evaluate(script, in: WebKitPage.translationWorld, maximumBytes: 256 * 1024, timeout: .seconds(5))
	}

	private func text(_ id: String, on page: WebKitPage) async throws -> BrowserScriptOutcome {
		try await page.evaluate(
			"return document.getElementById('\(id)').textContent",
			in: WebKitPage.scriptWorld,
			maximumBytes: 1024,
			timeout: .seconds(5)
		)
	}

	@Test
	internal func theSampleReadsThePagesLanguageAndText() async throws {
		let page = try await loadedPage()
		defer { page.close() }

		guard case let .value(json) = try await translation(PageTranslationScripts.sample, on: page) else {
			Issue.record("The sample returns JSON")
			return
		}
		let sample = try JSONDecoder().decode(PageTranslationScripts.Sample.self, from: Data(json.utf8))
		#expect(sample.lang == "fr")
		#expect(sample.text.contains("Bonjour le monde."))
		#expect(sample.text.contains("Merci beaucoup"))
	}

	@Test
	internal func sentencesAreTranslatedWholeAndShowOriginalPutsThemBack() async throws {
		let page = try await loadedPage()
		defer { page.close() }

		guard case let .value(json) = try await translation(PageTranslationScripts.collectSegments(), on: page) else {
			Issue.record("Collecting returns JSON")
			return
		}
		let segments = try JSONDecoder().decode([PageTranslationScripts.Segment].self, from: Data(json.utf8))
		#expect(segments.map { $0.runs.map(\.text).joined() } == ["Bonjour le monde.", "Merci beaucoup"])

		// The page's own variable of the same name is no business of the translation world's.
		#expect(try await text("first", on: page) == .value("\"Bonjour le monde.\""))

		let translated = segments.map { segment in
			PageTranslationScripts.TranslatedSegment(id: segment.id, texts: segment.runs.map { $0.text.uppercased() })
		}
		for batch in PageTranslationScripts.segmentBatches(translated) {
			_ = try await translation(PageTranslationScripts.applySegments(batch), on: page)
		}
		#expect(try await text("first", on: page) == .value("\"BONJOUR LE MONDE.\""))
		#expect(try await text("second", on: page) == .value("\"MERCI BEAUCOUP\""))

		// The link is still a link, with its own words.
		let link = try await page.evaluate(
			"return document.querySelector('#first a').textContent",
			in: WebKitPage.scriptWorld,
			maximumBytes: 1024,
			timeout: .seconds(5)
		)
		#expect(link == .value("\"LE MONDE\""))

		// Nothing more to read until something new comes into view.
		#expect(try await translation(PageTranslationScripts.collectSegments(), on: page) == .value("[]"))

		#expect(try await translation(PageTranslationScripts.restore, on: page) != .value("0"))
		#expect(try await text("first", on: page) == .value("\"Bonjour le monde.\""))
		#expect(try await text("second", on: page) == .value("\"Merci beaucoup\""))
	}
}
