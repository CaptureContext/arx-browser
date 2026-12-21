import Foundation
import Testing

@testable import BrowserCore

/// DEV-1539: how hard Arx saves memory for hidden tabs.
internal struct MemoryOptimizationTests {
	private static func id(_ value: Int) -> Tab.ID {
		.init(rawValue: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!)
	}

	private static func plan(
		_ level: MemoryOptimization,
		recent: [Int] = [3, 4],
		isShortOfMemory: Bool = false
	) -> PageKeepPlan {
		.plan(for: level, mainTabs: [id(1), id(2)], recent: recent.map(id), isShortOfMemory: isShortOfMemory)
	}

	@Test
	internal func noOptimizationKeepsEveryPageRunningAndTheLikelyOnesDrawn() {
		let plan = Self.plan(.none)

		#expect(plan.keepsRunning(Self.id(99)))
		#expect(plan.drawn == [Self.id(1), Self.id(2), Self.id(3), Self.id(4)])
	}

	@Test
	internal func softKeepsTheMainTabsAndTheRecentOnes() {
		let plan = Self.plan(.soft)

		#expect(plan.running == [Self.id(1), Self.id(2), Self.id(3), Self.id(4)])
		#expect(plan.drawn == plan.running)
		#expect(!plan.keepsRunning(Self.id(99)))
	}

	@Test
	internal func regularKeepsOnlyTheMainTabsRunningAndNoneDrawn() {
		#expect(Self.plan(.regular) == .init(running: [Self.id(1), Self.id(2)]))
	}

	@Test
	internal func chromiumKeepsNothing() {
		#expect(Self.plan(.chromium) == .init())
	}

	@Test(arguments: MemoryOptimization.allCases)
	internal func memoryPressureKeepsNothingDrawn(level: MemoryOptimization) {
		let plan = Self.plan(level, isShortOfMemory: true)

		#expect(plan.drawn.isEmpty)
		#expect(plan.keepsAllRunning == (level == .none))
		#expect(plan.running == (level == .chromium ? [] : [Self.id(1), Self.id(2)]))
	}

	/// Window-sized buffers add up: the main tabs come first, then the last hidden.
	@Test
	internal func onlySoManyPagesStayDrawn() {
		let recent = Array(3...40)
		let plan = Self.plan(.none, recent: recent)

		#expect(plan.drawn.count == MemoryOptimization.maximumDrawnPages)
		#expect(plan.drawn.isSuperset(of: [Self.id(1), Self.id(2), Self.id(3)]))
		#expect(!plan.drawn.contains(Self.id(40)))
	}

	@Test
	internal func onlyNoOptimizationOverridesTheUnloadDelay() {
		#expect(MemoryOptimization.none.unloadDelay(.oneHour) == .never)
		for level in MemoryOptimization.allCases where level != .none {
			#expect(level.unloadDelay(.oneHour) == .oneHour)
		}
	}

	@Test
	internal func aSpaceShowsItsSelectedTabAndThePanesOfItsSplit() throws {
		let profile = Profile.ID(rawValue: UUID())
		let spaces = [Space.ID(rawValue: UUID()), Space.ID(rawValue: UUID())]
		let tabs = (1...5).map { value in
			Tab(
				id: Self.id(value),
				profileID: profile,
				restoration: .init(title: "\(value)", url: URL(string: "https://capturecontext.dev/\(value)")!)
			)
		}
		var organization = BrowserOrganization(
			profiles: [.init(id: profile, name: "Default")],
			spaces: [
				.init(id: spaces[0], profileID: profile, name: "One", unpinnedTabs: [Self.id(1), Self.id(2), Self.id(3)], selectedTabID: Self.id(1)),
				.init(id: spaces[1], profileID: profile, name: "Two", unpinnedTabs: [Self.id(4), Self.id(5)], selectedTabID: Self.id(4)),
			],
			tabs: tabs
		)
		#expect(organization.tabsSpacesShow == [Self.id(1), Self.id(4)])

		organization.splits = [.init(id: .init(rawValue: UUID()), spaceID: spaces[0], tabIDs: [Self.id(1), Self.id(2)])]
		#expect(organization.tabsSpacesShow == [Self.id(1), Self.id(2), Self.id(4)])
	}

	@Test
	internal func theLevelIsRegularUntilChosenAndSurvivesSavingAndUnknownValues() throws {
		#expect(BrowserPreferences().memoryOptimization == .regular)
		#expect(BrowserPreferences().general.memoryOptimization == .regular)

		var preferences = BrowserPreferences()
		preferences.general.memoryOptimization = .soft
		let data = try JSONEncoder().encode(preferences)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: data).memoryOptimization == .soft)

		var values = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		values["memoryOptimization"] = "extreme"
		let unknown = try JSONSerialization.data(withJSONObject: values)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: unknown).memoryOptimization == .regular)

		values.removeValue(forKey: "memoryOptimization")
		let older = try JSONSerialization.data(withJSONObject: values)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: older).memoryOptimization == .regular)
	}
}
