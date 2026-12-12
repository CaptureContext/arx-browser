import AppFeature
import BrowserCore
import Foundation
import MainFeature
import PageTranslationClient
import SettingsFeature
import Testing
import ViewerItemFeature
import _ComposableArchitecture
import _TestSupport

/// What one action costs on its way through the reducers, before any view hears of it: the same
/// engine navigation event, which changes nothing the second time it arrives, sent to the page's
/// own feature, to its window's and to the app's, so each layer's share shows; the same event
/// sent to an additional window; an app-level action that changes nothing; and two Settings
/// actions that change nothing, a Links preference set to what it is and no panel, sent to a
/// Settings store and through the app; and the app-level action again once every tab's page
/// language has been read, as after a session that visited them all (DEV-1547).
///
/// Off unless `ARX_REDUCER_COST` is set: it prints numbers rather than asserting them. Debug
/// numbers are several times a Release build's; compare like with like.
@MainActor
@Suite(.dependencies, .serialized)
internal struct ReducerCostTests {
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_REDUCER_COST"] != nil))
	internal func anUnchangedNavigationEvent() throws {
		let environment = ProcessInfo.processInfo.environment
		let sends: Int = environment["ARX_REDUCER_COST_SENDS"].flatMap(Int.init) ?? 2_000
		let sizes: [Int] = environment["ARX_REDUCER_COST_TABS"]
			.map { $0.split(separator: ",").compactMap { Int($0) } }
			?? [30, 300]

		var lines: [String] = ["tabs  layer   µs/action  (median of 5 rounds of \(sends) sends)"]
		for tabs in sizes {
			let fixture = Fixture(tabs: tabs)
			let navigation = fixture.navigation
			let id = fixture.active.id

			let item = Store(initialState: fixture.item) { ViewerItemFeature().cached() } withDependencies: {
				Self.quiet(&$0)
			}
			let main = Store(initialState: fixture.main) { MainFeature().cached() } withDependencies: {
				Self.quiet(&$0)
			}
			let app = Store(initialState: fixture.app) { AppFeature().cached() } withDependencies: {
				Self.quiet(&$0)
			}
			let visited = Store(initialState: fixture.visited) { AppFeature().cached() } withDependencies: {
				Self.quiet(&$0)
			}
			let window = fixture.windowID
			let settings = Store(initialState: SettingsFeature.State()) { SettingsFeature().cached() } withDependencies: {
				Self.quiet(&$0)
			}
			let shiftClick = settings.linkClicks.shiftClickLinkAction

			let costs: [(String, Double)] = [
				("item", Self.cost(sends) { item.send(.event(.navigation(id, 1, navigation))) }),
				("main", Self.cost(sends) { main.send(.viewer(.item(.event(.navigation(id, 1, navigation))))) }),
				("app", Self.cost(sends) { app.send(.main(.viewer(.item(.event(.navigation(id, 1, navigation)))))) }),
				("window", Self.cost(sends) {
					app.send(.windows(.element(id: window, action: .viewer(.item(.event(.navigation(id, 1, navigation)))))))
				}),
				("no-op", Self.cost(sends) { app.send(.linkActions(.ui(.dismissLinkFeedback))) }),
				("root no-op", Self.cost(sends) { app.send(.ui(.focusWindow(UUID(99)))) }),
				("no-op, pages read", Self.cost(sends) { visited.send(.linkActions(.ui(.dismissLinkFeedback))) }),
				("settings links", Self.cost(sends) { settings.send(.links(.ui(.shiftClickLinkAction(shiftClick)))) }),
				("settings navigation", Self.cost(sends) { settings.send(.ui(.panelPresented(nil))) }),
				("app settings links", Self.cost(sends) { app.send(.settings(.links(.ui(.shiftClickLinkAction(shiftClick))))) }),
				("app settings navigation", Self.cost(sends) { app.send(.settings(.ui(.panelPresented(nil)))) }),
			]
			for (layer, cost) in costs {
				lines.append(
					String(format: "%4d  %@  %9.1f", tabs, layer.padding(toLength: 24, withPad: " ", startingAt: 0), cost)
				)
			}
		}

		let report: String = lines.joined(separator: "\n")
		print(report)
		if let path = environment["ARX_REDUCER_COST_OUT"] {
			try (report + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}

	/// Microseconds a send takes: the median of five rounds, after one that warms everything up.
	private static func cost(
		_ sends: Int,
		_ send: () -> Void
	) -> Double {
		let clock = ContinuousClock()
		for _ in 0..<min(sends, 200) { send() }

		var rounds: [Double] = []
		for _ in 0..<5 {
			let elapsed: Duration = clock.measure {
				for _ in 0..<sends { send() }
			}
			let (seconds, attoseconds) = elapsed.components
			let microseconds: Double = Double(seconds) * 1e6 + Double(attoseconds) / 1e12
			rounds.append(microseconds / Double(sends))
		}
		return rounds.sorted()[rounds.count / 2]
	}

	private static func quiet(_ dependencies: inout DependencyValues) {
		dependencies.continuousClock = TestClock()
		dependencies.uuid = .incrementing
		dependencies.browserEngine.events = { _ in .finished }
		dependencies.browserEngine.open = { _ in }
		dependencies.browserEngine.close = { _ in }
		dependencies.pageTranslation.targetLanguage = { "en" }
		dependencies.pageTranslation.targetLanguages = { _ in ["de", "en", "fr"] }
	}
}

/// One profile with three spaces of `tabs / 3` tabs each, the middle space shown and its first
/// tab loaded.
@MainActor
private struct Fixture {
	let main: MainFeature.State
	let item: ViewerItemFeature.State
	let app: AppFeature.State

	/// `app` with every tab's page language read, a fifth of them in another language.
	let visited: AppFeature.State
	let windowID: UUID = UUID(2)
	let active: BrowserCore.Tab
	let navigation: BrowserNavigation

	init(tabs count: Int) {
		let profile = Profile.ID(rawValue: UUID(1))
		let perSpace: Int = max(1, count / 3)
		var tabs: [BrowserCore.Tab] = []
		let spaces: [Space] = (0..<3).map { space in
			let ids: [BrowserCore.Tab.ID] = (0..<perSpace).map { index in
				let id = BrowserCore.Tab.ID(rawValue: UUID(10_000 * (space + 1) + index))
				let url = URL(string: "https://example.com/\(space)/\(index)")!
				tabs.append(.init(id: id, profileID: profile, restoration: .init(title: "Tab \(index)", url: url)))
				return id
			}
			return Space(
				id: .init(rawValue: UUID(100 + space)),
				profileID: profile,
				name: "Space \(space)",
				unpinnedTabs: ids,
				selectedTabID: ids[0]
			)
		}
		let organization = BrowserOrganization(
			profiles: [.init(id: profile, name: "Default")],
			spaces: spaces,
			tabs: tabs
		)

		let active: BrowserCore.Tab = organization.tabs[id: spaces[1].unpinnedTabs[0]]!
		let navigation = BrowserNavigation(
			url: active.restoration.url,
			title: active.restoration.title,
			isLoading: false,
			canGoBack: true
		)
		let item = ViewerItemFeature.State(tab: active, navigation: navigation, generation: 1)
		var main = MainFeature.State(organization: organization, spaceID: spaces[1].id)
		main.viewer.item = item

		var window = MainFeature.State(organization: organization, spaceID: spaces[1].id, id: windowID)
		window.viewer.item = item
		var app = AppFeature.State(main: main)
		app.windows.append(window)

		var visited = app
		visited.translationFeatureFlag = true
		for (index, tab) in tabs.enumerated() {
			visited.pageLanguages[tab.id] = PageLanguage(
				url: tab.restoration.url,
				source: index % 5 == 0 ? "fr" : "en",
				target: "en",
				options: .init(),
				availability: .ready
			)
		}

		self.main = main
		self.app = app
		self.visited = visited
		self.item = item
		self.active = active
		self.navigation = navigation
	}
}
