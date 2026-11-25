import BrowserCore
import BrowserEngineClient
import ElementPicker
import Foundation
import HiddenElementsStore
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Hide Element on WebKit pages (DEV-1019): Arx's own picker runs in the page's `arx-scripts`
/// world and saves to the profile's store, and the profile's hidden elements hide as each
/// document starts and as they change, on real windowless pages served over loopback.
@Suite(.serialized)
@MainActor
internal struct WebKitPageHideElementTests {
	private static let html: String = """
	<!doctype html>
	<html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'"></head><body>
	<aside class="promo">Spring sale</aside>
	<footer class="site-footer">Footer</footer>
	<p>Text</p>
	</body></html>
	"""

	private let profile: Profile.ID = .init(rawValue: UUID())

	/// Every profile's store in memory, so nothing reaches the disk.
	private static var stores: WebKitDataStores {
		.init(make: { _ in .nonPersistent() }, identifiers: { [] }, remove: { _ in })
	}

	private func loaded(
		in pages: WebKitPages,
		profile: Profile.ID,
		isPrivate: Bool = false
	) async throws -> (WebKitPage, LoopbackPageServer) {
		let server = try LoopbackPageServer(pages: ["/": Self.html])
		let base = try await server.start()
		let tab = Tab(id: .init(rawValue: UUID()), profileID: profile, restoration: .init(title: "", url: base))
		let page = pages.make(tab, isPrivate: isPrivate, returnsToChromium: false)
		page.load(base.appending(path: "/"))
		try await waitForLoad(page)
		return (page, server)
	}

	private func waitForLoad(_ page: WebKitPage) async throws {
		try await Task.sleep(for: .milliseconds(50))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
	}

	private func display(
		_ selector: String,
		on page: WebKitPage
	) async throws -> String {
		let data = try JSONSerialization.data(withJSONObject: [selector])
		let literal = String(decoding: data, as: UTF8.self).dropFirst().dropLast()
		let outcome = try await page.evaluate(
			"return getComputedStyle(document.querySelector(\(literal))).display;",
			in: .page,
			maximumBytes: 1_024,
			timeout: .seconds(2)
		)
		guard case let .value(json) = outcome else { return "" }
		return try JSONDecoder().decode(String.self, from: Data(json.utf8))
	}

	private func wait(
		for expected: String,
		_ selector: String,
		on page: WebKitPage
	) async throws {
		for _ in 0 ..< 100 {
			if try await display(selector, on: page) == expected { return }
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(try await display(selector, on: page) == expected)
	}

	@Test
	internal func aPickHidesTheElementAndSavesItsLineToTheProfile() async throws {
		let store = HiddenElementsStore(directory: nil)
		let pages = WebKitPages(stores: Self.stores)
		pages.hiddenElements = store
		let (page, server) = try await loaded(in: pages, profile: profile)
		defer {
			pages.close(page.tabID)
			server.stop()
		}
		#expect(page.canPickElements)

		var events: [ElementPicker.HidingEvent] = []
		let style = ElementPicker.Style.hiding(accent: .init(red: 0.91, green: 0.26, blue: 0.25), zoom: 1)
		let session = Task {
			await ElementPicker.hideElements(
				on: page,
				style: style,
				save: { store.add($0, to: profile) },
				events: { events.append($0) }
			)
		}
		for _ in 0 ..< 100 where !events.contains(.opened) {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(events.contains(.opened))
		#expect(ElementPicker.inputView(over: page.webView) != nil)

		// The picker's own hook, the same pick a click makes, in the picker's world.
		let picked = try await page.evaluate(
			"""
			const picker = globalThis.__arxElementPicker;
			return picker.pickForTesting(document.querySelector('aside')).state;
			""",
			in: WebKitPage.scriptWorld,
			maximumBytes: 1_024,
			timeout: .seconds(2)
		)
		#expect(picked == .value("\"active\""))
		for _ in 0 ..< 100 where store.lines(for: profile).isEmpty {
			try await Task.sleep(for: .milliseconds(20))
		}
		let host = try #require(page.webView.url.flatMap(ElementPicker.site(of:)))
		#expect(store.lines(for: profile) == ["\(host)##aside.promo"])
		#expect(events.contains { if case .hidden("\(host)##aside.promo", _) = $0 { true } else { false } })
		try await wait(for: "none", "aside", on: page)

		#expect(ElementPicker.send(.close, over: page.webView))
		#expect(await session.value)
		#expect(ElementPicker.inputView(over: page.webView) == nil)

		// After a reload, the profile's sheet hides it as the document starts.
		page.webView.reload()
		try await waitForLoad(page)
		#expect(try await display("aside", on: page) == "none")
		#expect(try await display("footer", on: page) == "block")
	}

	@Test
	internal func theProfilesLinesHideAtOnceAndShowAgainWhenTakenOut() async throws {
		let store = HiddenElementsStore(directory: nil)
		let pages = WebKitPages(stores: Self.stores)
		pages.hiddenElements = store
		let other: Profile.ID = .init(rawValue: UUID())
		let (page, server) = try await loaded(in: pages, profile: profile)
		let (elsewhere, otherServer) = try await loaded(in: pages, profile: other)
		defer {
			pages.close(page.tabID)
			pages.close(elsewhere.tabID)
			server.stop()
			otherServer.stop()
		}
		let host = try #require(page.webView.url.flatMap(ElementPicker.site(of:)))
		#expect(try await display("footer", on: page) == "block")

		store.add("\(host)##footer.site-footer", to: profile)
		try await wait(for: "none", "footer", on: page)
		// Profiles are sandboxes: the other profile's page on the same site still shows it.
		#expect(try await display("footer", on: elsewhere) == "block")

		store.remove("\(host)##footer.site-footer", from: profile)
		try await wait(for: "block", "footer", on: page)
	}

	@Test
	internal func aPrivatePageNeitherPicksNorHides() async throws {
		let store = HiddenElementsStore(directory: nil)
		let pages = WebKitPages(stores: Self.stores)
		pages.hiddenElements = store
		let (page, server) = try await loaded(in: pages, profile: profile, isPrivate: true)
		defer {
			pages.close(page.tabID)
			server.stop()
		}
		#expect(!page.canPickElements)
		#expect(page.hiddenElementsScript == nil)
	}
}
