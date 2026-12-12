import AppUI
import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1535: the developer header belongs to the page, so a Peek of a local page draws its own,
/// and its buttons act on the Peek's tab, not the pane's under it.
@Suite(.dependencies)
@MainActor
internal struct PeekDeveloperHeaderTests {
	@Test
	internal func theHeadersButtonsActOnThePeeksTab() async throws {
		let initial = fixture(developerMode: true)
		let peek = try #require(initial.peeks.first)
		let commands = LockIsolated<[(BrowserCore.Tab.ID, BrowserEngineClient.Command)]>([])
		let copied = LockIsolated<[String]>([])
		let store = Store(initialState: initial) { AppFeature() } withDependencies: {
			$0.browserEngine.command = { id, command in commands.withValue { $0.append((id, command)) } }
			$0.linkSharing.copy = { text in
				copied.withValue { $0.append(text) }
				return true
			}
		}

		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.console))))).finish()
		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.network))))).finish()
		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.inspectElement))))).finish()
		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.copyURL))))).finish()
		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.editAddress))))).finish()

		expectNoDifference(commands.value.map(\.0), [peek.tab.id, peek.tab.id, peek.tab.id])
		expectNoDifference(
			commands.value.map(\.1),
			[.showDeveloperToolsPanel(.console), .showDeveloperToolsPanel(.network), .inspectElementMode]
		)
		expectNoDifference(copied.value, ["http://localhost:3000/dashboard"])
		expectNoDifference(store.peeks[id: peek.id]?.locationFocusRequest, 1)

		// The pane under the Peek is left as it was.
		expectNoDifference(store.main.viewer, initial.main.viewer)
	}

	/// Developer mode off, the header isn't there, and nothing it sends does anything.
	@Test
	internal func withoutDeveloperModeTheHeaderDoesNothing() async throws {
		let initial = fixture(developerMode: false)
		let peek = try #require(initial.peeks.first)
		let store = Store(initialState: initial) { AppFeature() } withDependencies: {
			$0.browserEngine.command = { _, _ in Issue.record("No header, no command") }
		}
		await store.send(.peeks(.element(id: peek.id, action: .ui(.developerHeader(.console))))).finish()
	}

	/// Promoted, the page fills the pane with the header the card drew over it, so the header stays
	/// where it is; a site's page still fills the pane below the header the pane draws there.
	@Test
	internal func aLocalPagesCardGrowsToThePaneHeaderAndAll() {
		let pane = CGRect(x: 0, y: 0, width: 1_000, height: 800)
		let local = URL(string: "http://localhost:3000/")!
		let site = URL(string: "https://example.com/")!
		let developer = BrowserPeekPaneAnchors(headers: .init(showsDeveloperHeaders: true, isSplit: true))
		expectNoDifference(developer.page(inPane: pane, showing: local, headerInCard: true), pane)
		expectNoDifference(
			developer.page(inPane: pane, showing: site, headerInCard: true),
			CGRect(x: 0, y: BrowserMetrics.PaneHeader.height, width: 1_000, height: 800 - BrowserMetrics.PaneHeader.height)
		)

		// With developer headers off, the card has none, and the pane none over its page either.
		let off = BrowserPeekPaneAnchors(headers: .init(showsDeveloperHeaders: false, isSplit: false))
		expectNoDifference(off.page(inPane: pane, showing: local, headerInCard: false), pane)
	}

	private func fixture(developerMode: Bool) -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.settings.$general.withLock {
			$0.developerModeEnabled = developerMode
			$0.developerHeaderEnabled = true
		}
		state.main.viewer.item = .init(tab: organization.tabs[0])
		let tab = BrowserCore.Tab(
			id: .init(rawValue: UUID(90)),
			profileID: organization.profiles[0].id,
			restoration: .init(title: "Dashboard", url: URL(string: "http://localhost:3000/dashboard")!)
		)
		var peek = PeekFeature.State(
			id: UUID(91),
			source: .init(
				windowID: state.main.id,
				paneID: state.main.viewer.activePaneID,
				tabID: organization.tabs[0].id,
				spaceID: state.main.sidebar.spaceID,
				profileID: tab.profileID,
				identity: "Fixture"
			),
			tab: tab,
			isTemporary: true
		)
		peek.viewer = .init(tab: tab, navigation: .init(url: tab.restoration.url))
		state.peeks.append(peek)
		return state
	}
}
