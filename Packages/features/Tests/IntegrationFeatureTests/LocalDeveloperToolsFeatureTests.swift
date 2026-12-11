import BrowserCore
import CommandBarFeature
import CustomDump
import Foundation
import MainFeature
import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1515: with developer mode off, a loopback page gets Developer Tools, Inspect Element and
/// the JavaScript Console in the menu bar, the window's command bar and a link's menu, while
/// Settings › Developer › Developer tools on local development pages is on. A public page doesn't.
@Suite(.dependencies)
@MainActor
internal struct LocalDeveloperToolsFeatureTests {
	private nonisolated static let loopback: URL = URL(string: "http://localhost:5173/")!
	private nonisolated static let publicPage: URL = URL(string: "https://example.com/")!
	private static let commands: [BrowserCommand] = [.developerTools, .inspectElement, .javaScriptConsole]

	private func state(
		showing url: URL,
		localTools: Bool,
		developerMode: Bool = false
	) -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.main.viewer.item = .init(tab: organization.tabs[0], generation: 1)
		state.main.viewer.item.navigation = .init(url: url, title: "Page", isLoading: false)
		state.settings.$general.withLock {
			$0.developerModeEnabled = developerMode
			$0.localDeveloperToolsEnabled = localTools
		}
		_ = state.reconcileDeveloperMode()
		return state
	}

	/// Which of the developer commands the menu bar's context and the window's command bar have.
	private func offered(in state: AppFeature.State) -> (menu: [BrowserCommand], commandBar: [BrowserCommand]) {
		let routed = state.commandContext(for: state.commandTarget(in: state.main.id))
		let menu = Self.commands.filter { command in routed.map(command.isEnabled(in:)) == true }
		let entries = CommandBarFeature.Entry.commands(in: state.main.commandContext, bindings: [])
		let listed: Set<BrowserCommand> = Set(entries.compactMap { entry -> BrowserCommand? in
			guard case let .command(command) = entry.intent else { return nil }
			return command
		})
		return (menu, Self.commands.filter(listed.contains))
	}

	@Test
	internal func aLoopbackPageGetsThemWithDeveloperModeOff() async {
		let local = state(showing: Self.loopback, localTools: true)
		#expect(!local.settings.general.developerModeEnabled)
		let offered = offered(in: local)
		expectNoDifference(offered.menu, Self.commands)
		expectNoDifference(offered.commandBar, Self.commands)
	}

	@Test
	internal func aPublicPageDoesnt() async {
		let offered = offered(in: state(showing: Self.publicPage, localTools: true))
		expectNoDifference(offered.menu, [])
		expectNoDifference(offered.commandBar, [])
	}

	@Test
	internal func theSettingOffTakesThemFromTheLoopbackPage() async {
		let offered = offered(in: state(showing: Self.loopback, localTools: false))
		expectNoDifference(offered.menu, [])
		expectNoDifference(offered.commandBar, [])
	}

	/// Chromium's page menus offer Inspect Element while the window in front shows the loopback
	/// page, by the engine's one switch.
	@Test(arguments: [(loopback, true, true), (loopback, false, false), (publicPage, true, false)])
	internal func thePageMenusFollowTheWindowInFront(page: URL, localTools: Bool, inspects: Bool) async {
		expectNoDifference(state(showing: page, localTools: localTools).frontPageHasLocalDeveloperTools, inspects)
	}

	/// Developer mode and the MCP developer tier stay as they were: only the page's commands change.
	@Test
	internal func developerModeStaysOff() async {
		let local = state(showing: Self.loopback, localTools: true)
		#expect(!local.main.developerModeEnabled)
		#expect(!local.main.showsDeveloperHeader)
		#expect(!local.settings.extensions.developerModeEnabled)
	}

	@Test(arguments: [false, true])
	internal func developerModeGivesEveryPageThem(localTools: Bool) async {
		let offered = offered(in: state(showing: Self.publicPage, localTools: localTools, developerMode: true))
		expectNoDifference(offered.menu, Self.commands)
		expectNoDifference(offered.commandBar, Self.commands)
	}

	/// A link's menu ends with Inspect Element on the loopback page only.
	@Test(arguments: [(loopback, true, true), (loopback, false, false), (publicPage, true, false)])
	internal func aLinksMenuOffersInspectElementOnTheLoopbackPage(
		page: URL,
		localTools: Bool,
		offersInspection: Bool
	) async throws {
		let state = state(showing: page, localTools: localTools)
		let tab = state.workspace.tabs[0]
		let context = BrowserLinkContext(
			token: 1,
			tabID: tab.id,
			profileID: tab.profileID,
			sessionRevision: 1,
			documentRevision: 1,
			isPrivate: false,
			item: .init(title: "Link", url: URL(string: "https://example.org/linked")!),
			x: 4,
			y: 5
		)
		let placement = try #require(state.linkContextPlacement(context))
		expectNoDifference(state.linkContextOffersInspection(placement), offersInspection)
	}

	/// Settings › Developer's switch stores the preference.
	@Test
	internal func theSettingsSwitchStoresIt() async {
		let store = TestStore(initialState: SettingsDeveloper.State()) { SettingsDeveloper() }
		#expect(store.state.general.localDeveloperToolsEnabled)
		await store.send(.ui(.localDeveloperToolsEnabled(false))) {
			$0.$general.withLock { $0.localDeveloperToolsEnabled = false }
		}
		await store.send(.ui(.localDeveloperToolsEnabled(true))) {
			$0.$general.withLock { $0.localDeveloperToolsEnabled = true }
		}
	}
}
