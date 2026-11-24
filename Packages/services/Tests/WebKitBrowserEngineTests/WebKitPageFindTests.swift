import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Find in page on a WebKit page counts its matches and knows the current one (DEV-1358), as the
/// find bar shows for a Chromium page: "2/3", not WebKit's bare found or not.
@Suite(.serialized)
@MainActor
internal struct WebKitPageFindTests {
	private func loadedPage(_ html: String) async throws -> WebKitPage {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		let encoded = try #require(html.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
		page.load(try #require(URL(string: "data:text/html;charset=utf-8," + encoded)))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		return page
	}

	private func result(_ matches: Int, _ active: Int) -> BrowserNavigation.FindResult {
		.init(matches: matches, active: active)
	}

	private static let threeApples: String = """
	<p>An apple a day.</p>
	<p>Two APPLES, one <b>Ap</b>ple pie.</p>
	<p hidden>apple hidden by the attribute</p>
	<p style="display:none">apple out of display</p>
	<p style="visibility:hidden">apple out of sight</p>
	<script>const apple = 'apple in a script'</script>
	<style>.apple { color: red }</style>
	<textarea>apple in a field</textarea>
	"""

	@Test
	internal func itCountsTheRenderedMatchesWhateverTheirCase() async throws {
		let page = try await loadedPage(Self.threeApples)
		defer { page.close() }

		await page.find("apple", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))

		// The count is the same whichever case the query has.
		await page.find("APPLE", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))
	}

	@Test
	internal func stepsGoForwardAndBackAndWrap() async throws {
		let page = try await loadedPage(Self.threeApples)
		defer { page.close() }

		await page.find("apple", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))
		await page.find("apple", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(3, 2))
		await page.find("apple", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(3, 3))
		await page.find("apple", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(3, 1))
		await page.find("apple", forward: false, newSession: false)
		#expect(page.navigation.findResult == result(3, 3))
		await page.find("apple", forward: false, newSession: false)
		#expect(page.navigation.findResult == result(3, 2))
	}

	@Test
	internal func aQueryWithNoMatchShowsNone() async throws {
		let page = try await loadedPage(Self.threeApples)
		defer { page.close() }

		await page.find("pear", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(0, 0))

		// Hidden, scripted and field text isn't found.
		await page.find("attribute", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(0, 0))
	}

	@Test
	internal func anEmptyQueryOrStoppingEndsTheSearch() async throws {
		let page = try await loadedPage(Self.threeApples)
		defer { page.close() }

		await page.find("apple", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))
		await page.find("", forward: true, newSession: true)
		#expect(page.navigation.findResult == nil)

		await page.find("apple", forward: true, newSession: true)
		page.stopFind()
		#expect(page.navigation.findResult == nil)
	}

	@Test
	internal func aLongerQueryStaysOnTheCurrentMatch() async throws {
		let page = try await loadedPage("<p>ab x a y ab</p>")
		defer { page.close() }

		await page.find("a", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))
		await page.find("a", forward: true, newSession: false)
		await page.find("a", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(3, 3))

		// Typing "b" after the third "a": the last "ab", second of two.
		await page.find("ab", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(2, 2))
	}

	@Test
	internal func textThatChangedBetweenStepsIsCountedAsItIsNow() async throws {
		let page = try await loadedPage(Self.threeApples)
		defer { page.close() }

		await page.find("apple", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))

		_ = try await page.webView.evaluateJavaScript("""
		document.body.insertAdjacentHTML('afterbegin', '<p>A first apple.</p>'); true
		""")
		await page.find("apple", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(4, 3))
	}

	@Test
	internal func matchesAcrossElementsAndWhiteSpaceAreFoundOnce() async throws {
		let page = try await loadedPage("<p>red   <i>fox</i></p><p>red</p><p>fox and red fox</p>")
		defer { page.close() }

		await page.find("red fox", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(2, 1))
		await page.find("red fox", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(2, 2))
	}

	@Test
	internal func blocksLineBreaksAndPreservedSpacesKeepTheirBoundaries() async throws {
		// A trailing space doesn't join two paragraphs; preformatted spaces stay as they are.
		let page = try await loadedPage("<p>red </p><p>fox</p><pre>red   fox</pre><p>red fox</p>")
		defer { page.close() }

		await page.find("red fox", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(1, 1))
		await page.find("red   fox", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(1, 1))

		// A line break that isn't rendered doesn't split the text around it.
		let breaks = try await loadedPage("<p>foo<br hidden>bar</p><p>foo<br>bar</p><p>foobar</p>")
		defer { breaks.close() }

		await breaks.find("foobar", forward: true, newSession: true)
		#expect(breaks.navigation.findResult == result(2, 1))
	}

	@Test
	internal func textSplitAcrossElementsFoldsAsItWouldWhole() async throws {
		// Lowercased whole, "ΟΣ" ends in a final sigma; split, it doesn't.
		let page = try await loadedPage("<p>ΟΣ</p><p>Ο<b>Σ</b></p>")
		defer { page.close() }

		await page.find("ΟΣ", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(2, 1))
		await page.find("ΟΣ", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(2, 2))
	}

	@Test
	internal func aFrameInsideAShadowRootHasItsMatchPlaced() async throws {
		let page = try await loadedPage("""
		<p>plum one</p>
		<div id=host></div>
		<script>
		document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML =
			'<iframe srcdoc="<p>plum in a framed shadow</p>"></iframe>';
		</script>
		""")
		defer { page.close() }
		for _ in 0 ..< 100 {
			let ready = try await page.webView.evaluateJavaScript(
				"document.getElementById('host').shadowRoot.querySelector('iframe').contentDocument?.body?.textContent.includes('plum') === true"
			) as? Bool
			if ready == true { break }
			try await Task.sleep(for: .milliseconds(20))
		}

		await page.find("plum", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(2, 1))
		await page.find("plum", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(2, 2))
	}

	@Test
	internal func shadowRootsAndSameOriginFramesAreCounted() async throws {
		let page = try await loadedPage("""
		<p>kiwi one</p>
		<div id=host></div>
		<iframe srcdoc="<p>kiwi in a frame</p>"></iframe>
		<script>
		document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML = '<p>kiwi in a shadow</p>';
		</script>
		""")
		defer { page.close() }
		for _ in 0 ..< 100 {
			let ready = try await page.webView.evaluateJavaScript(
				"document.querySelector('iframe').contentDocument?.body?.textContent.includes('kiwi') === true"
			) as? Bool
			if ready == true { break }
			try await Task.sleep(for: .milliseconds(20))
		}

		await page.find("kiwi", forward: true, newSession: true)
		#expect(page.navigation.findResult == result(3, 1))
		await page.find("kiwi", forward: true, newSession: false)
		#expect(page.navigation.findResult?.matches == 3)
		#expect(page.navigation.findResult?.active == 2)
		await page.find("kiwi", forward: true, newSession: false)
		#expect(page.navigation.findResult == result(3, 3))
	}

	@Test
	internal func aMatchTheScriptCantSeeStepsTheNumberShown() {
		let count = WebKitPage.FindCount(matches: 4, active: 0)
		#expect(WebKitPage.findResult(count, previous: result(4, 4), forward: true) == result(4, 1))
		#expect(WebKitPage.findResult(count, previous: result(4, 1), forward: false) == result(4, 4))
		#expect(WebKitPage.findResult(count, previous: nil, forward: true) == result(4, 1))
		#expect(WebKitPage.findResult(nil, previous: nil, forward: true) == result(1, 1))
		#expect(WebKitPage.findResult(.init(matches: 0, active: 0), previous: nil, forward: true) == result(1, 1))
		#expect(WebKitPage.findResult(.init(matches: 5, active: 2), previous: nil, forward: true) == result(5, 2))
	}
}
