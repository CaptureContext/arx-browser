import BrowserCore
import ElementPicker
import Foundation
import Testing

@testable import BoostsStore

/// DEV-1555: each profile's Boosts, apart from every other profile's.
@MainActor
@Suite
internal struct BoostsStoreTests {
	private let directory: URL = FileManager.default.temporaryDirectory
		.appending(path: "boosts-\(UUID().uuidString)", directoryHint: .isDirectory)
	private let first: Profile.ID = .init(rawValue: UUID())
	private let second: Profile.ID = .init(rawValue: UUID())

	@Test
	internal func boostsStayWithTheirProfileAndLastOnDisk() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = BoostsStore(directory: directory)
		#expect(store.setTransparentFactor(0.6, selector: "aside.sidebar", site: "Example.com", in: first))
		#expect(store.setTransparentFactor(0, selector: ".banner", site: "example.com", in: first))
		#expect(store.setTransparentFactor(1, selector: "header", site: "news.example", in: first))
		#expect(store.boosts(for: first) == [
			"example.com": .init(site: "example.com", elements: [
				.init(selector: "aside.sidebar", transparentFactor: 0.6),
				.init(selector: ".banner", transparentFactor: 0),
			]),
			"news.example": .init(site: "news.example", elements: [.init(selector: "header", transparentFactor: 1)]),
		])
		#expect(store.boosts(for: second).isEmpty)
		store.flush()

		let reopened = BoostsStore(directory: directory)
		#expect(reopened.boosts(for: first)["example.com"]?.elements.map(\.selector) == ["aside.sidebar", ".banner"])
		#expect(reopened.boosts(for: second).isEmpty)

		// Changing one keeps its place; taking the last override away drops the element and site.
		#expect(reopened.setTransparentFactor(0.3, selector: "aside.sidebar", site: "example.com", in: first))
		#expect(reopened.boosts(for: first)["example.com"]?.elements.first == .init(selector: "aside.sidebar", transparentFactor: 0.3))
		#expect(reopened.setTransparentFactor(nil, selector: "header", site: "news.example", in: first))
		#expect(reopened.boosts(for: first)["news.example"] == nil)
		#expect(reopened.remove(selector: ".banner", site: "example.com", from: first))
		#expect(reopened.remove(selector: ".gone", site: "example.com", from: first))
		reopened.flush()
		#expect(BoostsStore(directory: directory).boosts(for: first) == [
			"example.com": .init(site: "example.com", elements: [.init(selector: "aside.sidebar", transparentFactor: 0.3)]),
		])
	}

	@Test
	internal func onlyASiteAndAPlainSelectorAreTakenAndFactorsAreClamped() {
		let store = BoostsStore(directory: nil)
		#expect(!store.setTransparentFactor(0.5, selector: "", site: "example.com", in: first))
		#expect(!store.setTransparentFactor(0.5, selector: ".ad", site: "", in: first))
		#expect(!store.setTransparentFactor(0.5, selector: ".ad:remove()", site: "example.com", in: first))
		#expect(!store.setTransparentFactor(0.5, selector: ".ad", site: "a#b", in: first))
		#expect(store.setTransparentFactor(4, selector: ".big", site: "example.com", in: first))
		#expect(store.setTransparentFactor(-1, selector: ".small", site: "example.com", in: first))
		#expect(store.boosts(for: first)["example.com"]?.elements.map(\.transparentFactor) == [1, 0])
	}

	@Test
	internal func aPrivateProfileKeepsNone() {
		let store = BoostsStore(directory: nil)
		store.setPrivate(first)
		#expect(!store.setTransparentFactor(0.5, selector: ".ad", site: "example.com", in: first))
		#expect(store.boosts(for: first).isEmpty)
	}

	@Test
	internal func aSiteListsItsParentDomainsThenItsOwn() {
		let store = BoostsStore(directory: nil)
		store.setTransparentFactor(0.5, selector: ".own", site: "www.example.com", in: first)
		store.setTransparentFactor(0.2, selector: ".parent", site: "example.com", in: first)
		store.setTransparentFactor(0.9, selector: ".other", site: "other.example", in: first)
		let listed = store.elements(for: first, site: "www.example.com")
		#expect(listed.map(\.site) == ["example.com", "www.example.com"])
		#expect(listed.map(\.element.selector) == [".parent", ".own"])
	}

	@Test
	internal func observersHearOnlyTheProfileThatChanged() {
		let store = BoostsStore(directory: nil)
		var heard: [Profile.ID] = []
		let observation = store.observe { heard.append($0) }
		store.setTransparentFactor(0.5, selector: ".a", site: "example.com", in: first)
		store.setTransparentFactor(0.5, selector: ".a", site: "example.com", in: first)
		store.setTransparentFactor(0.4, selector: ".a", site: "example.com", in: second)
		#expect(heard == [first, second])
		observation.cancel()
		store.setTransparentFactor(0.1, selector: ".a", site: "example.com", in: first)
		#expect(heard == [first, second])
	}

	@Test
	internal func retainForgetsProfilesThatAreGone() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = BoostsStore(directory: directory)
		store.setTransparentFactor(0.5, selector: ".a", site: "example.com", in: first)
		store.setTransparentFactor(0.5, selector: ".a", site: "example.com", in: second)
		store.flush()
		store.retain([first])
		store.flush()
		#expect(BoostsStore(directory: directory).boosts(for: first).count == 1)
		#expect(BoostsStore(directory: directory).boosts(for: second).isEmpty)
	}

	/// Round 3 (DEV-1505): a site's page look is part of its Boost, per profile, on disk.
	@Test
	internal func aPageLookStaysWithItsProfileAndSite() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = BoostsStore(directory: directory)
		#expect(store.setLook(.dark, site: "Railway.com", in: first))
		#expect(store.setLook(.system, site: "linear.app", in: first))
		#expect(store.setLook(.system, site: "linear.app", in: second))
		#expect(store.look(for: first, site: "railway.com") == .dark)
		#expect(store.look(for: second, site: "railway.com") == nil)
		store.flush()

		let reopened = BoostsStore(directory: directory)
		#expect(reopened.looksByProfile() == [
			first: ["linear.app": .system, "railway.com": .dark],
			second: ["linear.app": .system],
		])
		#expect(reopened.looks(in: first) == ["linear.app": .system, "railway.com": .dark])

		// Default takes the look away, and a Boost with nothing else goes.
		#expect(reopened.setLook(nil, site: "railway.com", in: first))
		#expect(reopened.boosts(for: first)["railway.com"] == nil)
		reopened.setPrivate(second)
		#expect(!reopened.setLook(.dark, site: "railway.com", in: second))
	}

	/// DEV-1562: a site's Transparency is kept beside its look, and neither changes the other.
	@Test
	internal func aTransparencyStaysBesideTheLook() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = BoostsStore(directory: directory)
		#expect(store.setLook(.dark, site: "railway.com", in: first))
		#expect(store.setTransparency(.off, site: "Railway.com", in: first))
		#expect(store.setTransparency(.on, site: "linear.app", in: first))
		#expect(store.look(for: first, site: "railway.com") == .dark)
		#expect(store.transparency(for: first, site: "railway.com") == .off)
		#expect(store.look(for: first, site: "linear.app") == nil)
		store.flush()

		let reopened = BoostsStore(directory: directory)
		#expect(reopened.transparenciesByProfile() == [first: ["linear.app": .on, "railway.com": .off]])
		#expect(reopened.looksByProfile() == [first: ["railway.com": .dark]])

		// Each goes back to Default alone; the Boost goes with the last of them.
		#expect(reopened.setLook(nil, site: "railway.com", in: first))
		#expect(reopened.transparency(for: first, site: "railway.com") == .off)
		#expect(reopened.setTransparency(nil, site: "railway.com", in: first))
		#expect(reopened.boosts(for: first)["railway.com"] == nil)
		#expect(reopened.setTransparency(nil, site: "linear.app", in: first))
		#expect(reopened.transparenciesByProfile().isEmpty)
		reopened.setPrivate(second)
		#expect(!reopened.setTransparency(.on, site: "railway.com", in: second))
	}

	/// A Boosts file from before DEV-1562 keeps how each site looked.
	@Test
	internal func anOlderFilesLooksReadAsLookAndTransparency() throws {
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = BoostsStore(directory: directory)
		#expect(store.setLook(.dark, site: "railway.com", in: first))
		store.flush()
		let file = try #require(
			try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" }
		)
		let text = try String(contentsOf: file, encoding: .utf8)
		#expect(text.contains(#""tone""#))
		try text
			.replacingOccurrences(of: #""tone""#, with: #""look""#)
			.write(to: file, atomically: true, encoding: .utf8)

		let reopened = BoostsStore(directory: directory)
		#expect(reopened.look(for: first, site: "railway.com") == .dark)
		#expect(reopened.transparency(for: first, site: "railway.com") == .off)
	}
}
