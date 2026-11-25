import BrowserCore
import Foundation
import Testing

@testable import HiddenElementsStore

/// DEV-1019: each profile's hidden elements, apart from every other profile's.
@MainActor
@Suite
internal struct HiddenElementsStoreTests {
	private let directory: URL = FileManager.default.temporaryDirectory
		.appending(path: "hidden-elements-\(UUID().uuidString)", directoryHint: .isDirectory)
	private let first: Profile.ID = .init(rawValue: UUID())
	private let second: Profile.ID = .init(rawValue: UUID())

	@Test
	internal func linesStayWithTheirProfileAndLastOnDisk() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = HiddenElementsStore(directory: directory)
		#expect(store.add("example.com##.ad", to: first))
		#expect(store.add("example.com##.ad", to: first))
		#expect(store.add("news.example##aside.promo", to: first))
		#expect(store.lines(for: first) == ["example.com##.ad", "news.example##aside.promo"])
		#expect(store.lines(for: second).isEmpty)
		#expect(store.sites(for: first) == ["example.com": [".ad"], "news.example": ["aside.promo"]])
		store.flush()

		let reopened = HiddenElementsStore(directory: directory)
		#expect(reopened.lines(for: first) == ["example.com##.ad", "news.example##aside.promo"])
		#expect(reopened.lines(for: second).isEmpty)

		#expect(reopened.remove("example.com##.ad", from: first))
		#expect(reopened.remove("example.com##.gone", from: first))
		reopened.flush()
		#expect(HiddenElementsStore(directory: directory).lines(for: first) == ["news.example##aside.promo"])
	}

	@Test
	internal func onlyASiteAndAPlainSelectorAreTaken() {
		let store = HiddenElementsStore(directory: nil)
		for line in ["##.ad", "example.com", "example.com##+js(noop)", "example.com##.a:remove()", "a.com,b.com##.ad", "~a.com##.ad", "example.com##.a\n.b"] {
			#expect(!store.add(line, to: first), "\(line)")
		}
		#expect(store.lines(for: first).isEmpty)
		#expect(store.add("[::1]##main > p", to: first))
	}

	@Test
	internal func aPrivateProfileKeepsAndTakesNone() {
		let store = HiddenElementsStore(directory: nil)
		store.setPrivate(second)
		#expect(!store.add("example.com##.ad", to: second))
		#expect(store.lines(for: second).isEmpty)
		#expect(store.convertFromMyFilters(["example.com##.ad"], for: second).isEmpty)
	}

	@Test
	internal func aSitesListHoldsItsOwnAndItsParentDomainsLines() {
		let store = HiddenElementsStore(directory: nil)
		store.add("example.com##.ad", to: first)
		store.add("www.example.com###promo", to: first)
		store.add("other.example##.no", to: first)
		#expect(store.lines(for: first, site: "WWW.example.com") == ["example.com##.ad", "www.example.com###promo"])
		#expect(store.lines(for: first, site: "example.com") == ["example.com##.ad"])
		#expect(store.lines(for: second, site: "example.com").isEmpty)
	}

	@Test
	internal func observersHearOnlyTheProfileThatChanged() {
		let store = HiddenElementsStore(directory: nil)
		var heard: [Profile.ID] = []
		let observation = store.observe { heard.append($0) }
		store.add("example.com##.ad", to: first)
		store.add("example.com##.ad", to: first)
		store.remove("example.com##.ad", from: second)
		store.add("example.com##.ad", to: second)
		#expect(heard == [first, second])

		observation.cancel()
		store.remove("example.com##.ad", from: first)
		#expect(heard == [first, second])
	}

	@Test
	internal func myFiltersLinesComeOverOnceAfterTheProfilesOwn() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = HiddenElementsStore(directory: directory)
		store.add("example.com##.ad", to: first)
		#expect(!store.hasConvertedFromMyFilters(first))

		let converted = store.convertFromMyFilters(
			["example.com##.ad", "news.example##aside", "news.example##+js(noop)"],
			for: first
		)
		#expect(converted == ["news.example##aside"])
		#expect(store.lines(for: first) == ["example.com##.ad", "news.example##aside"])
		#expect(store.hasConvertedFromMyFilters(first))
		#expect(!store.hasConvertedFromMyFilters(second))
		#expect(store.convertFromMyFilters(["shop.example##.banner"], for: first).isEmpty)
		store.flush()

		#expect(HiddenElementsStore(directory: directory).hasConvertedFromMyFilters(first))
	}

	@Test
	internal func retainForgetsTheFilesOfProfilesThatAreGone() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = HiddenElementsStore(directory: directory)
		store.add("example.com##.ad", to: first)
		store.add("example.com##.ad", to: second)
		store.flush()

		store.retain([first])
		store.flush()
		let names = try FileManager.default.contentsOfDirectory(atPath: directory.path()).sorted()
		#expect(names == ["\(first.rawValue.uuidString.lowercased()).json"])
	}
}
