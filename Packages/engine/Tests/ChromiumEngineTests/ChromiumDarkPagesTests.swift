import AppKit
import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1020: dark pages are an optional export outside the ABI table.
@Suite(.serialized)
@MainActor
internal struct ChromiumDarkPagesTests {
	@Test
	internal func olderEnginesDoNothing() async throws {
		let fixture = DarkPagesFixture(exports: false)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(!fixture.runtime.supportsDarkPages)
		#expect(!fixture.runtime.setDefaultDarkPages(enabled: true))
		#expect(!fixture.runtime.setDarkPages(page, enabled: true, offSites: []))
	}

	@Test
	internal func theDefaultAndEachPagesSitesReachTheEngine() async throws {
		let fixture = DarkPagesFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(fixture.runtime.supportsDarkPages)
		#expect(fixture.runtime.setDefaultDarkPages(enabled: true))
		#expect(fixture.runtime.setDarkPages(page, enabled: true, offSites: ["figma.com", "[::1]"]))
		#expect(fixture.runtime.setDarkPages(page, enabled: false, offSites: []))
		#expect(DarkPagesFixture.calls == [
			.init(page: 0, enabled: true, sites: []),
			.init(page: page.id, enabled: true, sites: ["figma.com", "[::1]"]),
			.init(page: page.id, enabled: false, sites: []),
		])
	}

	@Test
	internal func nothingBeforeTheEngineRunsOrForAClosedPage() async throws {
		let waiting = DarkPagesFixture(exports: true, running: false)
		#expect(!waiting.runtime.setDefaultDarkPages(enabled: true))

		let fixture = DarkPagesFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		page.close()

		#expect(!fixture.runtime.setDarkPages(page, enabled: true, offSites: []))
		#expect(!fixture.runtime.setPageTones(page, tone: .darken, sites: []))
		#expect(DarkPagesFixture.calls.isEmpty)
		#expect(DarkPagesFixture.tones.isEmpty)
	}

	/// DEV-1562: page tones are a second optional export, absent from engines built before it.
	@Test
	internal func enginesWithoutPageTonesKeepDarkPagesAlone() async throws {
		let fixture = DarkPagesFixture(exports: true, tones: false)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(fixture.runtime.supportsDarkPages)
		#expect(!fixture.runtime.supportsPageTones)
		#expect(!fixture.runtime.setDefaultPageTone(.lighten))
		#expect(!fixture.runtime.setPageTones(page, tone: .lighten, sites: []))
		#expect(DarkPagesFixture.tones.isEmpty)
	}

	@Test
	internal func theDefaultToneAndEachPagesSitesReachTheEngine() async throws {
		let fixture = DarkPagesFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(fixture.runtime.supportsPageTones)
		#expect(fixture.runtime.setDefaultPageTone(.darken))
		#expect(
			fixture.runtime.setPageTones(
				page,
				tone: .lighten,
				sites: [("docs.figma.com", .keepDark), ("figma.com", .original), ("railway.com", .darken), ("[::1]", .keepLight)]
			)
		)
		#expect(DarkPagesFixture.tones == [
			.init(page: 0, tone: 1, sites: []),
			.init(page: page.id, tone: 2, sites: ["3docs.figma.com", "0figma.com", "1railway.com", "4[::1]"]),
		])
	}

	/// DEV-1562: a site measured light under Dark is darkened over the dark rules it has.
	@Test
	internal func aSiteMeasuredLightReachesTheEngineAsItsOwnTone() async throws {
		let fixture = DarkPagesFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(fixture.runtime.setPageTones(page, tone: .darken, sites: [("mail.google.com", .darkenDrawnLight)]))
		#expect(DarkPagesFixture.tones == [.init(page: page.id, tone: 1, sites: ["5mail.google.com"])])
	}

	/// An engine built before that tone refuses the call, and darkens the site as it did.
	@Test
	internal func anEngineBuiltBeforeThatToneDarkensInstead() async throws {
		let fixture = DarkPagesFixture(exports: true, newestTone: 4)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(
			fixture.runtime.setPageTones(
				page,
				tone: .darken,
				sites: [("mail.google.com", .darkenDrawnLight), ("figma.com", .original), ("news.example", .keepDark)]
			)
		)
		#expect(DarkPagesFixture.tones == [
			.init(page: page.id, tone: 1, sites: ["1mail.google.com", "0figma.com", "3news.example"]),
		])

		// Nothing is sent twice when the engine refuses for another reason.
		DarkPagesFixture.tones = []
		DarkPagesFixture.newestTone = 0
		#expect(!fixture.runtime.setPageTones(page, tone: .darken, sites: [("figma.com", .keepDark)]))
		#expect(DarkPagesFixture.tones.isEmpty)
	}
}

@MainActor
private final class DarkPagesFixture {
	fileprivate struct Call: Equatable {
		var page: UInt64
		var enabled: Bool
		var sites: [String]
	}

	private static var view: NSView = .init()
	fileprivate struct Tones: Equatable {
		var page: UInt64
		var tone: Int32
		var sites: [String]
	}

	fileprivate static var calls: [Call] = []
	fileprivate static var tones: [Tones] = []
	/// The highest tone this engine knows. It refuses a call that holds a later one, as
	/// `ArxEngineSetPageTones` does.
	fileprivate static var newestTone: Int32 = 5
	fileprivate let runtime: ChromiumRuntime

	fileprivate init(
		exports: Bool,
		running: Bool = true,
		tones: Bool = true,
		newestTone: Int32 = 5
	) {
		Self.calls = []
		Self.tones = []
		Self.newestTone = newestTone
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { DarkPagesFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		if exports {
			runtime.optionalExports.darkPages = { page, enabled, sites, count in
				let names: [String] = (0 ..< count).compactMap { index in
					sites?[index].map { String(cString: $0) }
				}
				MainActor.assumeIsolated {
					DarkPagesFixture.calls.append(.init(page: page, enabled: enabled, sites: names))
				}
				return true
			}
		}
		if exports, tones {
			runtime.optionalExports.pageTones = { page, tone, sites, count in
				let names: [String] = (0 ..< count).compactMap { index in
					sites?[index].map { String(cString: $0) }
				}
				return MainActor.assumeIsolated {
					let newest = DarkPagesFixture.newestTone
					let known = tone <= newest
						&& names.allSatisfy { ($0.first?.wholeNumberValue).map { Int32($0) <= newest } ?? false }
					guard known else { return false }

					DarkPagesFixture.tones.append(.init(page: page, tone: tone, sites: names))
					return true
				}
			}
		}
		if running { runtime.didBecomeReady() }
	}
}
