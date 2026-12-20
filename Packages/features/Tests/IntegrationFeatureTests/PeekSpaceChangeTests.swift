import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import CustomDump
import Foundation
@testable import MainFeature
import PeekFeature
import SwiftUI
import Testing
import ViewerFeature
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1426: a Peek belongs to the tab it was opened over, in that tab's space. Going to another
/// space parks it, with no close and no animation of one, and coming back shows it again; closing
/// its space or its source tab ends it.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekSpaceChangeTests {
	private static let otherProfile: Profile.ID = .init(rawValue: UUID(40))
	private static let otherProfileSpace: Space.ID = .init(rawValue: UUID(41))

	@Test
	internal func aSpaceChangeParksThePeekAndComingBackShowsIt() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		let peek = fixture.peek
		let work = fixture.organization.spaces[0].id
		let personal = fixture.organization.spaces[1].id

		await store.send(.main(.sidebar(.ui(.spaceSelected(personal)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let parked = try #require(store.state.peeks[id: peek.id], "the space change closed the Peek")
		#expect(parked.isHidden)

		// Nothing closed it: no close was asked, no transition began, its page is the engine's still.
		expectNoDifference(parked.phase, .idle)
		expectNoDifference(store.state.peekTransitions[peek.id] == nil, true)
		expectNoDifference(fixture.closed.value, [])
		expectNoDifference(parked.viewer.tab?.id, peek.tab.id)

		// The window is the other space's: its commands and clicks aren't the Peek's.
		expectNoDifference(store.state.frontPeek(in: store.state.main.id)?.id, nil)
		expectNoDifference(store.state.commandTarget(in: store.state.main.id), .window(store.state.main.id, paneID: store.state.main.viewer.activePaneID))

		await store.send(.main(.sidebar(.ui(.spaceSelected(work)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let shown = try #require(store.state.peeks[id: peek.id])
		#expect(!shown.isHidden)
		expectNoDifference(shown.phase, .idle)
		expectNoDifference(store.state.frontPeek(in: store.state.main.id)?.id, peek.id)
		expectNoDifference(store.state.commandTarget(in: store.state.main.id), .peek(peek.id))
		expectNoDifference(shown.tab, peek.tab)
		expectNoDifference(fixture.closed.value, [])

		// It's over the pane that shows its tab now, and nothing else about its source moved.
		let pane = try #require(store.state.main.viewer.panes.first { $0.item.tab?.id == peek.source.tabID })
		expectNoDifference(shown.source.paneID, pane.id)
		expectNoDifference(shown.source.tabID, peek.source.tabID)
		expectNoDifference(shown.source.spaceID, work)
		expectNoDifference(shown.source.profileID, peek.source.profileID)
	}

	/// DEV-1517: coming back to its space during a space transition, a parked Peek moves in with
	/// the page area coming in, over the tab it was opened over, instead of showing in its place at
	/// the hand-off. The Peek in front as the transition set out moves with the page area leaving,
	/// and nothing else moves.
	@Test
	internal func aParkedPeekComesBackWithThePageAreaOfItsTab() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		let peek = fixture.peek
		let work = fixture.organization.spaces[0].id
		let personal = fixture.organization.spaces[1].id
		let tabID = try #require(peek.source.tabID)

		// In front as the page area sets out: it's in its tab's content in the pane, which leaves
		// with its page (DEV-1529), and isn't in any content coming in.
		let front = try #require(store.state.peeks[id: peek.id])
		let toPersonal = BrowserPageAreaArrival(spaceID: personal.rawValue, tabID: nil)
		let windowID = store.state.main.id
		let headers = BrowserPeekPaneHeaders(showsDeveloperHeaders: false, isSplit: false)
		let inPane = BrowserTabPeekPlacement(paneID: peek.source.paneID, tabID: tabID, headers: headers)
		let comingIn = BrowserTabPeekPlacement(paneID: tabID.rawValue, tabID: tabID, headers: headers, isArriving: true)
		#expect(PeekTabContent.shows(front, in: inPane, windowID: windowID))
		#expect(!PeekTabContent.shows(front, in: comingIn, windowID: windowID, arrival: toPersonal))
		#expect(!front.arrives(with: .init(spaceID: work.rawValue, tabID: tabID.rawValue)))

		await store.send(.main(.sidebar(.ui(.spaceSelected(personal)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let parked = try #require(store.state.peeks[id: peek.id])
		#expect(parked.isHidden)

		// Coming back to its space, over its tab: it moves in with that page area, and only then.
		let back = BrowserPageAreaArrival(spaceID: work.rawValue, tabID: tabID.rawValue)
		#expect(parked.arrives(with: back))
		#expect(PeekTabContent.shows(parked, in: comingIn, windowID: windowID, arrival: back))
		#expect(!PeekTabContent.shows(parked, in: inPane, windowID: windowID))
		#expect(!parked.arrives(with: nil))
		#expect(!parked.arrives(with: .init(spaceID: work.rawValue, tabID: UUID(999))))
		#expect(!parked.arrives(with: .init(spaceID: work.rawValue, tabID: nil)))
		#expect(!parked.arrives(with: .init(spaceID: personal.rawValue, tabID: tabID.rawValue)))
		#expect(!PeekTabContent.shows(parked, in: comingIn, windowID: windowID, arrival: toPersonal))

		// One on its way out stays parked: it doesn't come back to be closed again.
		var closing = parked
		closing.phase = .releasing
		#expect(!closing.arrives(with: back))
		var dismissed = parked
		dismissed.isDismissed = true
		#expect(!dismissed.arrives(with: back))

		// Shown again at the hand-off, it's in front and rests in its place: the page area that
		// brought it is at rest by then.
		await store.send(.main(.sidebar(.ui(.spaceSelected(work)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let shown = try #require(store.state.peeks[id: peek.id])
		#expect(!shown.isHidden)
		#expect(!shown.arrives(with: back))
		// Drawn by its tab's content in the pane from then on, never by the content coming in.
		#expect(PeekTabContent.shows(shown, in: inPane, windowID: windowID))
		#expect(!PeekTabContent.shows(shown, in: comingIn, windowID: windowID, arrival: back))
	}

	@Test
	internal func aPeekNeverShowsOverASpaceOfAnotherProfile() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store

		await store.send(.main(.sidebar(.ui(.spaceSelected(Self.otherProfileSpace)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.main.sidebar.spaceID, Self.otherProfileSpace)
		expectNoDifference(store.state.peeks[id: fixture.peek.id]?.isHidden, true)
		expectNoDifference(store.state.frontPeek(in: store.state.main.id)?.id, nil)
	}

	@Test
	internal func aParkedPeekStillClosesOnPurposeOnceItIsBack() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		// Parked, the window's Close Peek has nothing to close.
		await store.send(.peekPresentation(.ui(.dismissPeek(windowID: store.state.main.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.peeks[id: fixture.peek.id] != nil)

		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[0].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await store.send(.peekPresentation(.ui(.dismissPeek(windowID: store.state.main.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks.count, 0)
		expectNoDifference(fixture.closed.value, [fixture.peek.tab.id])
	}

	@Test
	internal func closingTheSourceTabEndsAParkedPeek() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.peeks[id: fixture.peek.id]?.isHidden == true)

		var organization = store.state.workspace
		let source = try #require(fixture.peek.source.tabID)
		organization.tabs.remove(id: source)
		organization.spaces[0].unpinnedTabs.removeAll { $0 == source }
		organization.spaces[0].selectedTabID = organization.spaces[0].unpinnedTabs.first
		await store.send(.main(.reconcile(organization)))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await store.send(.main(.delegate(.organizationChanged(organization))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		expectNoDifference(store.state.peeks.count, 0)
		expectNoDifference(fixture.closed.value, [fixture.peek.tab.id])

		// It ended without asking its page: there was no card to ask from.
		expectNoDifference(fixture.asked.value, [])
	}

	@Test
	internal func closingItsSpaceEndsAParkedPeek() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		var organization = store.state.workspace
		let space = organization.spaces[0]
		for tab in space.unpinnedTabs { organization.tabs.remove(id: tab) }
		organization.spaces.remove(id: space.id)
		await store.send(.main(.reconcile(organization)))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await store.send(.main(.delegate(.organizationChanged(organization))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		expectNoDifference(store.state.peeks.count, 0)
		expectNoDifference(fixture.closed.value, [fixture.peek.tab.id])
	}

	/// The review round: a closed window's own actions stop, so nothing else ends its parked Peek.
	@Test
	internal func closingAnAdditionalWindowEndsItsParkedPeek() async throws {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[1].id)
		main.viewer.item.tab = nil
		var state = AppFeature.State(main: main)
		let windowID = UUID(77)
		var additional = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id, id: windowID)
		additional.viewer.item.tab = organization.tabs[0]
		state.windows.append(additional)
		let closed: LockIsolated<[BrowserCore.Tab.ID]> = .init([])
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { id in closed.withValue { $0.append(id) } }
			$0.browserEngine.permitsClosing = { _ in true }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		let paneID = try #require(state.windows[id: windowID]?.viewer.activePaneID)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: windowID,
			sourcePaneID: paneID
		))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let peek = try #require(store.state.peeks.first)
		expectNoDifference(peek.source.windowID, windowID)

		await store.send(.windows(.element(id: windowID, action: .sidebar(.ui(.spaceSelected(organization.spaces[1].id))))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: peek.id]?.isHidden, true)

		await store.send(.ui(.closeAdditionalWindow(windowID)))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.windows[id: windowID] == nil, true)
		expectNoDifference(store.state.peeks.count, 0)
		expectNoDifference(closed.value.contains(peek.tab.id), true)
	}

	/// DEV-1536 (b), Max, 12 Dec 2026: each pane of a Split View has its own Peek, side by side. A
	/// Peek parked over the second pane's tab shows as soon as that tab is on screen, beside the
	/// first pane's, and a Peek kept up because its page refused to close keeps its own pane only.
	@Test
	internal func eachPaneShowsItsOwnPeekSideBySide() async throws {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		let otherPane = UUID(70)
		main.viewer.panes.append(.init(id: otherPane, item: .init(tab: organization.tabs[1])))
		var state = AppFeature.State(main: main)
		let firstPane = state.main.viewer.activePaneID

		// A Peek parked over the second pane's tab, waiting its turn.
		let waitingTab = BrowserCore.Tab(
			id: .init(rawValue: UUID(90)),
			profileID: organization.profiles[0].id,
			restoration: .init(title: "Waiting", url: URL(string: "https://waiting.example/")!)
		)
		var waiting = PeekFeature.State(
			id: UUID(91),
			source: .init(
				windowID: state.main.id,
				paneID: otherPane,
				tabID: organization.tabs[1].id,
				spaceID: organization.spaces[0].id,
				profileID: organization.profiles[0].id,
				identity: "Default · Work"
			),
			tab: waitingTab,
			isTemporary: true
		)
		waiting.isHidden = true
		state.peeks.append(waiting)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.permitsClosing = { _ in false }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: firstPane
		))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await store.send(.main(.viewer(.ui(.focus(firstPane)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks.filter { !$0.isHidden }.count, 2)
		expectNoDifference(store.state.peeks[id: waiting.id]?.isHidden, false)

		// The window's commands reach the active pane's Peek.
		expectNoDifference(store.state.frontPeek(in: state.main.id)?.source.paneID, firstPane)

		// Its pane closes and its page refuses: it stays, and the other pane keeps its own.
		await store.send(.main(.viewer(.ui(.closePane(firstPane)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await store.send(.main(.viewer(.ui(.focus(store.state.main.viewer.activePaneID)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks.count, 2)
		expectNoDifference(store.state.peeks[id: waiting.id]?.isHidden, false)
		expectNoDifference(store.state.frontPeek(in: state.main.id)?.id, waiting.id)
	}

	/// Max, 20 Dec 2026 (DEV-1536): with a Peek open over one pane of a split, a link in the other
	/// pane didn't open a Peek there. A window with any Peek up gave every pane's page no place
	/// for its links, and no commands; only the pane under the Peek gives its own up now.
	@Test
	internal func aLinkInAnotherPaneOpensItsOwnPeek() async throws {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		let otherPane = UUID(70)
		main.viewer.panes.append(.init(id: otherPane, item: .init(tab: organization.tabs[1])))
		let state = AppFeature.State(main: main)
		let firstPane = state.main.viewer.activePaneID
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		let other = organization.tabs[1]
		let placementBefore = try #require(
			store.state.nativeContentPlacement(tabID: other.id, profileID: other.profileID, isPrivate: false)
		)

		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://first.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: firstPane
		))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let first = try #require(store.state.peeks.first)
		expectNoDifference(first.source.paneID, firstPane)

		// The pane under the Peek hands its links and commands to the Peek; the other keeps its own.
		let covered = organization.tabs[0]
		#expect(store.state.nativeContentPlacement(tabID: covered.id, profileID: covered.profileID, isPrivate: false) == nil)
		#expect(store.state.commandContext(for: .window(state.main.id, paneID: firstPane)) == nil)
		#expect(store.state.commandContext(for: .window(state.main.id, paneID: otherPane)) != nil)
		let placement = try #require(
			store.state.nativeContentPlacement(tabID: other.id, profileID: other.profileID, isPrivate: false)
		)
		expectNoDifference(placement, placementBefore)

		// A link there opens a Peek over that pane, beside the first.
		let action = try #require(store.state.linkOpenAction(
			URL(string: "https://second.example/")!,
			route: .peek,
			placement: placement,
			origin: nil
		))
		await store.send(action)
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let shown = store.state.peeks.filter { !$0.isHidden }
		expectNoDifference(shown.count, 2)
		expectNoDifference(Set(shown.map(\.source.paneID)), [firstPane, otherPane])
		expectNoDifference(store.state.peeks[id: first.id]?.isHidden, false)
	}

	@Test
	internal func closingTheMainWindowEndsItsParkedPeek() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: fixture.peek.id]?.isHidden, true)

		await store.send(.ui(.closeWindow))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.windowIsOpen, false)
		expectNoDifference(store.state.peeks.count, 0)
		expectNoDifference(fixture.closed.value, [fixture.peek.tab.id])
	}

	@Test
	internal func aPeekOfAnExistingTabStillEndsWhenItsSpaceIsLeft() async throws {
		let fixture = try await Self.openPeek(ofExistingTab: true)
		let store = fixture.store
		#expect(!fixture.peek.isTemporary)

		await store.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks.count, 0)

		// The tab is its space's again; its page was never closed.
		expectNoDifference(fixture.closed.value, [])
	}

	/// The card over the window: gone with its page while the Peek is parked, back with it after.
	@Test
	internal func aParkedPeeksPageIsOutOfTheWindowAndBackWithItsSpace() async throws {
		let fixture = try await Self.openPeek()
		let store = fixture.store
		var hosts: [BrowserCore.Tab.ID: NSView] = [:]
		let surface = BrowserSurfaceClient(
			attach: { id, view in hosts[id] = view },
			detach: { view in hosts = hosts.filter { $0.value !== view } }
		)
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 900, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let viewer = fixture.viewStore.scope(state: \.main.viewer, action: \.main.viewer)
		let content = NSHostingView(
			rootView: ViewerView(store: viewer, surface: surface)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.modifier(PeekHostPresentation(store: fixture.viewStore, windowID: store.state.main.id, surface: surface))
		)
		window.contentView = content
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		try await pollUntil("the Peek's page in the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts[page]?.window === window
		}

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		try await pollUntil("the parked Peek's page out of the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == true } && hosts[page] == nil
		}

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[0].id)))))
		try await pollUntil("the Peek's page back in the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == false } && hosts[page]?.window === window
		}
	}

	/// DEV-1534 (Max, 12 Dec 2026): Peeks nest without a limit, and only the top Peek and the page
	/// right behind it are live. Three levels over each pane of a split leave two pages per pane in
	/// the window, the top two levels: the first level and the pane's own page have left it. Closing
	/// the top brings the level under the new page behind back as soon as it starts to close.
	@Test
	internal func aStackKeepsTwoLivePagesPerPane() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let windowID = fixture.store.state.main.id
		let rightPane = UUID(62)
		fixture.viewStore.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://right.example/1")!,
			sourceWindowID: windowID,
			sourcePaneID: rightPane
		))))
		func top(over tabID: BrowserCore.Tab.ID) throws -> PeekFeature.State {
			try #require(fixture.viewStore.withState { state in
				state.peeks.filter { $0.source.tabID == tabID && !$0.isDismissed }.max { $0.depth < $1.depth }
			})
		}
		let panes = [fixture.organization.tabs[0].id, fixture.organization.tabs[1].id]
		for level in 2 ... 3 {
			for tabID in panes {
				let below = try top(over: tabID)
				fixture.viewStore.send(.peekPresentation(.ui(.peekURLOverPeek(
					URL(string: "https://level.example/\(tabID.rawValue)/\(level)")!,
					peekID: below.id,
					origin: nil
				))))
				expectNoDifference(try top(over: tabID).depth, level)
			}
		}
		let levels = fixture.viewStore.withState { state in
			Dictionary(grouping: state.peeks, by: { $0.source.tabID! }).mapValues { $0.sorted { $0.depth < $1.depth }.map(\.tab.id) }
		}
		func live() -> Set<BrowserCore.Tab.ID> {
			content.layoutSubtreeIfNeeded()
			return Set(hosts.value.filter { $0.value.window === window }.keys)
		}
		let expected: Set<BrowserCore.Tab.ID> = Set(panes.flatMap { levels[$0]!.suffix(2) })
		try await pollUntil("the top two levels over each pane live, nothing else", within: .seconds(5)) {
			live() == expected
		}
		expectNoDifference(live().count, 4)

		// Both levels under each top are covered; only the tops aren't.
		let covered = fixture.viewStore.withState { state in state.peeks.filter(\.isCovered).map(\.tab.id) }
		expectNoDifference(Set(covered), Set(panes.flatMap { levels[$0]!.prefix(2) }))

		// The left pane's top closes: its first level is its page behind again, drawn at once.
		fixture.viewStore.send(.main(.viewer(.ui(.focus(UUID(61))))))
		fixture.viewStore.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
		try await pollUntil("the left pane's first level live again", within: .seconds(5)) {
			live().contains(levels[panes[0]]![0])
		}
		#expect(!live().contains(panes[0]))
	}

	/// DEV-1529 (Max, 12 Dec 2026): coming back to a Split View with a Peek open over one of its
	/// panes, the Peek's page is back in its card, as the page behind it is in its pane.
	@Test
	internal func aParkedPeekInASplitIsBackWithItsPage() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		let behind = fixture.organization.tabs[0].id
		let other = fixture.organization.tabs[1].id
		try await pollUntil("the Peek's page and both panes' in the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return [page, behind, other].allSatisfy { hosts.value[$0]?.window === window }
		}

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		try await pollUntil("the parked Peek's page out of the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == true } && hosts.value[page] == nil
		}

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[0].id)))))
		try await pollUntil("the Peek's page back in its card", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == false }
			&& [page, behind, other].allSatisfy { hosts.value[$0]?.window === window }
		}
	}

	/// Max's recording of 12 Dec 2026 (rec-1933, f42-f139): coming back to a split with a Peek
	/// parked over one pane, the Peek came in with its buttons and no page, and once the window
	/// showed the space its page stayed gray. Here the window comes back as a space transition
	/// brings it: the Peek arrives in the tab content coming in, then the window shows the space
	/// and its pane's own tab content takes the Peek over, then the transition ends.
	@Test
	internal func aParkedPeekComingBackWithATransitionKeepsItsPage() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let motionBox: LockIsolated<BrowserPageAreaMotion?> = .init(nil)
		let engine = EnginePages()
		let (window, content, hosts) = Self.host(fixture, arriving: true, motion: motionBox, engine: engine)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		let behind = fixture.organization.tabs[0].id
		let other = fixture.organization.tabs[1].id
		let space = fixture.organization.spaces[0].id
		try await pollUntil("the Peek's page and both panes' in the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return [page, behind, other].allSatisfy { hosts.value[$0]?.window === window }
		}
		let motion = try #require(motionBox.value)

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		try await pollUntil("the parked Peek's page out of the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == true } && hosts.value[page] == nil
		}

		// The transition sets out for the space: its panes and the Peek over one come in, laid out
		// over the page card as the transition lays the split out, from the window's top-left.
		let card = CGRect(x: 0, y: 0, width: content.bounds.width, height: content.bounds.height)
		let cardOffset = CGPoint(x: 30, y: 52)
		let panes = MainSpaceTransitionCardContent.SplitCards(orientation: .horizontal, fractions: [0.5, 0.5]).frames(in: card.size)
		motion.isMoving = true
		motion.cardFrame = card.offsetBy(dx: cardOffset.x, dy: cardOffset.y)
		motion.arrival = .init(spaceID: space.rawValue, tabID: behind.rawValue, panes: [
			.init(tabID: behind.rawValue, frame: panes[0].offsetBy(dx: cardOffset.x, dy: cardOffset.y)),
			.init(tabID: other.rawValue, frame: panes[1].offsetBy(dx: cardOffset.x, dy: cardOffset.y)),
		])
		try await pollUntil("the Peek's page coming in with its space", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page]?.window === window
		}
		let arriving = try #require(hosts.value[page].map { $0.convert($0.bounds, to: nil) })

		// The window shows the space, then the transition ends.
		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(space)))))
		try await pollUntil("the Peek back in front", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.first?.isHidden == false }
		}
		motion.arrival = nil
		motion.cardFrame = nil
		motion.isMoving = false
		for _ in 0..<10 {
			content.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(hosts.value[page]?.window === window)
		#expect(hosts.value[behind]?.window === window)
		#expect(hosts.value[other]?.window === window)

		// The page's own view, as the engine moves it: in the window, in the host the Peek's tab
		// content in its pane draws, and never out of the window since it came in.
		let view = try #require(engine.pages[page])
		#expect(view.window === window)
		#expect(view.superview === hosts.value[page])
		#expect(engine.leftWindow[page, default: 0] == 1, "\(engine.leftWindow)")

		// Where it came in is where its pane puts it: nothing jumps at the hand-off.
		let shown = try #require(hosts.value[page].map { $0.convert($0.bounds, to: nil) })
		#expect(abs(arriving.minX - shown.minX) < 1 && abs(arriving.minY - shown.minY) < 1, "\(arriving) then \(shown)")
		#expect(abs(arriving.width - shown.width) < 1 && abs(arriving.height - shown.height) < 1, "\(arriving) then \(shown)")
	}

	/// DEV-1534 (Max, 12 Dec 2026): a stack of Peeks travels with its tab. Two levels over a split
	/// pane go with their space and come back with a transition: both levels' pages come in with
	/// the space and stay through the hand-off, each leaving the window only once, and the pane's
	/// own page stays out, under the covered level.
	@Test
	internal func aStackComingBackWithATransitionKeepsBothLevels() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let motionBox: LockIsolated<BrowserPageAreaMotion?> = .init(nil)
		let engine = EnginePages()
		let (window, content, hosts) = Self.host(fixture, arriving: true, motion: motionBox, engine: engine)
		defer {
			window.contentView = nil
			window.close()
		}
		let first = fixture.peek.tab.id
		let behind = fixture.organization.tabs[0].id
		let other = fixture.organization.tabs[1].id
		let space = fixture.organization.spaces[0].id
		fixture.viewStore.send(.peekPresentation(.ui(.peekURLOverPeek(
			URL(string: "https://second.example/")!,
			peekID: fixture.peek.id,
			origin: nil
		))))
		let second = try #require(fixture.viewStore.withState { $0.peeks.first { $0.depth == 2 }?.tab.id })
		try await pollUntil("both levels and the other pane in the window, the pane's own page out", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return [first, second, other].allSatisfy { hosts.value[$0]?.window === window } && hosts.value[behind]?.window !== window
		}
		let motion = try #require(motionBox.value)

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(fixture.organization.spaces[1].id)))))
		try await pollUntil("both parked levels out of the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.allSatisfy(\.isHidden) } && hosts.value[first] == nil && hosts.value[second] == nil
		}

		let card = CGRect(x: 0, y: 0, width: content.bounds.width, height: content.bounds.height)
		let cardOffset = CGPoint(x: 30, y: 52)
		let panes = MainSpaceTransitionCardContent.SplitCards(orientation: .horizontal, fractions: [0.5, 0.5]).frames(in: card.size)
		motion.isMoving = true
		motion.cardFrame = card.offsetBy(dx: cardOffset.x, dy: cardOffset.y)
		motion.arrival = .init(spaceID: space.rawValue, tabID: behind.rawValue, panes: [
			.init(tabID: behind.rawValue, frame: panes[0].offsetBy(dx: cardOffset.x, dy: cardOffset.y)),
			.init(tabID: other.rawValue, frame: panes[1].offsetBy(dx: cardOffset.x, dy: cardOffset.y)),
		])
		try await pollUntil("both levels coming in with their space", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return [first, second].allSatisfy { hosts.value[$0]?.window === window }
		}

		fixture.viewStore.send(.main(.sidebar(.ui(.spaceSelected(space)))))
		try await pollUntil("the stack back in front", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return fixture.viewStore.withState { $0.peeks.allSatisfy { !$0.isHidden } }
		}
		motion.arrival = nil
		motion.cardFrame = nil
		motion.isMoving = false
		for _ in 0..<10 {
			content.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		for page in [first, second, other] {
			#expect(hosts.value[page]?.window === window, "\(page)")
		}
		#expect(hosts.value[behind]?.window !== window)
		for page in [first, second] {
			let view = try #require(engine.pages[page])
			#expect(view.window === window)
			#expect(view.superview === hosts.value[page])
			#expect(engine.leftWindow[page, default: 0] == 1, "\(engine.leftWindow)")
		}
	}

	#if DEBUG
	/// 12 Dec 2026, Max: "there should be no re-layout ... we are working with final layout
	/// states with just transforms", and no child re-rendered. The page area setting out between
	/// spaces and coming to rest renders no pane, page or Peek body: only the leaf modifiers that
	/// hide the card's own parts and free its clip.
	@Test
	internal func thePageAreaMovingRendersNoPaneOrPeek() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let motionBox: LockIsolated<BrowserPageAreaMotion?> = .init(nil)
		let (window, content, hosts) = Self.host(fixture, arriving: true, motion: motionBox)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		try await pollUntil("the Peek's page in the window", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page]?.window === window
		}
		let motion = try #require(motionBox.value)
		for _ in 0..<5 {
			content.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}

		let moving = RenderTrace.recording {
			motion.isMoving = true
			content.layoutSubtreeIfNeeded()
			motion.isMoving = false
			content.layoutSubtreeIfNeeded()
		}
		for name in ["ViewerView", "ViewerPane", "ViewerItemView", "PeekTabContent", "PeekCard", "PeekView"] {
			#expect(moving[name] == nil, "\(name): \(moving)")
		}
	}
	#endif

	/// DEV-1536 (b), Max, 12 Dec 2026: "I cannot open two peaks side by side in split view". Each
	/// pane opens its own Peek; both cards and their pages are up, each pane's page behind recedes
	/// and blurs under its own Peek, and Escape's close reaches the active pane's only.
	@Test
	internal func twoPeeksOpenSideBySideInASplit() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let left = fixture.organization.tabs[0].id
		let right = fixture.organization.tabs[1].id
		let rightPane = try #require(fixture.viewStore.withState { $0.main.viewer.panes.last?.id })
		fixture.viewStore.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://second.example/")!,
			sourceWindowID: fixture.store.state.main.id,
			sourcePaneID: rightPane
		))))
		let peeks = fixture.viewStore.withState { $0.peeks.filter { !$0.isHidden }.map(\.tab.id) }
		try #require(peeks.count == 2, "\(peeks)")
		try await pollUntil("both Peeks' pages up and both pages behind blurred", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			let pagesUp = peeks.allSatisfy { hosts.value[$0]?.window === window }
			let behind = [left, right].allSatisfy { tab in
				hosts.value[tab].map(Self.blurRadius) == BrowserMetrics.Peek.backgroundBlurRadius
			}
			return pagesUp && behind
		}

		// The window's close reaches the active pane's Peek, the right one, alone.
		fixture.viewStore.send(.main(.viewer(.ui(.focus(rightPane)))))
		fixture.viewStore.send(.peekPresentation(.ui(.dismissPeek(windowID: fixture.store.state.main.id))))
		try await pollUntil("the right Peek closing, the left one up", within: .seconds(5)) {
			fixture.viewStore.withState { state in
				state.peeks.first { $0.source.paneID == rightPane }.map { $0.isDismissed || $0.phase != .idle } ?? true
				&& state.peeks.first { $0.source.tabID == left }?.phase == .idle
			}
		}
	}

	/// DEV-1536 (a), Max, 12 Dec 2026: a click in the other pane of a Split View reaches it and
	/// leaves the Peek open; only the page behind the Peek stops taking input.
	@Test
	internal func aClickInAnotherPaneLeavesThePeekOpen() async throws {
		let fixture = try await Self.openPeek(inSplit: true)
		let other = try #require(fixture.store.state.main.viewer.panes.last?.id)
		await fixture.store.send(.main(.viewer(.ui(.focus(other)))))
		await fixture.store.finish()
		await fixture.store.skipReceivedActions(strict: false)
		expectNoDifference(fixture.store.state.main.viewer.activePaneID, other)
		let peek = try #require(fixture.store.state.peeks.first)
		#expect(!peek.isHidden)
		#expect(!peek.isDismissed)
		#expect(peek.phase == .idle)

		#expect(ViewerView.paneIsInteractive(windowIsInteractive: true, isBehindPeek: false))
		#expect(!ViewerView.paneIsInteractive(windowIsInteractive: true, isBehindPeek: true))
		#expect(!ViewerView.paneIsInteractive(windowIsInteractive: false, isBehindPeek: false))

		// The click-outside area is the pane less the card.
		let pane = CGRect(x: 0, y: 0, width: 442, height: 784)
		let card = BrowserMetrics.Peek.frame(inPane: pane)
		let area = PeekClickOutsideShape(hole: card).path(in: pane)
		#expect(area.contains(CGPoint(x: 2, y: 2), eoFill: true))
		#expect(!area.contains(CGPoint(x: card.midX, y: card.midY), eoFill: true))
	}

	/// DEV-1528: the page behind a Peek is its tab, not its pane. Switching the Peek's pane to
	/// another tab shows that tab as it is on the first frame: full size, undimmed and with no
	/// engine blur, not easing out of the Peek's. Coming back finds the Peek's tab behind it
	/// already, scaled back, dimmed and blurred on the first frame, not receding again.
	@Test
	internal func switchingTabsTakesThePeeksPageBehindWithItsTab() async throws {
		let fixture = try await Self.openPeek()
		let peekTab = fixture.organization.tabs[0].id
		let otherTab = fixture.organization.tabs[1].id
		var hosts: [BrowserCore.Tab.ID: NSView] = [:]
		let surface = BrowserSurfaceClient(
			attach: { id, view in hosts[id] = view },
			detach: { view in hosts = hosts.filter { $0.value !== view } }
		)
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 900, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let viewer = fixture.viewStore.scope(state: \.main.viewer, action: \.main.viewer)
		let content = NSHostingView(
			rootView: ViewerView(store: viewer, surface: surface)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.modifier(PeekHostPresentation(store: fixture.viewStore, windowID: fixture.store.state.main.id, surface: surface))
		)
		window.contentView = content
		defer {
			window.contentView = nil
			window.close()
		}
		func frame() {
			content.layoutSubtreeIfNeeded()
			window.displayIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
			content.layoutSubtreeIfNeeded()
			window.displayIfNeeded()
		}

		// The Peek's tab behind it, receded all the way once the open has settled.
		try await pollUntil("the Peek's tab receded behind it", within: .seconds(5)) {
			frame()
			guard let host = hosts[peekTab] else { return false }
			return Self.blurRadius(of: host) > 0 && abs(Self.opacity(of: host, in: content) - BrowserMetrics.Peek.backgroundOpacity) < 0.01
		}
		let paneHost = try #require(hosts[peekTab])

		fixture.viewStore.send(.main(.sidebar(.ui(.sidebar(.select(.tab(otherTab.rawValue)))))))
		frame()
		#expect(fixture.viewStore.withState { $0.peeks.first?.isHidden } == true)
		#expect(hosts[otherTab] === paneHost, "the pane keeps its host from tab to tab")
		expectNoDifference(Self.blurRadius(of: paneHost), 0)
		#expect(abs(Self.opacity(of: paneHost, in: content) - 1) < 0.01, "the other tab is dimmed: \(Self.opacity(of: paneHost, in: content))")

		// Settled, it's still the other tab's own look: nothing came back after the switch.
		for _ in 0..<10 { frame() }
		expectNoDifference(Self.blurRadius(of: paneHost), 0)
		#expect(abs(Self.opacity(of: paneHost, in: content) - 1) < 0.01)

		fixture.viewStore.send(.main(.sidebar(.ui(.sidebar(.select(.tab(peekTab.rawValue)))))))
		frame()
		#expect(fixture.viewStore.withState { $0.peeks.first?.isHidden } == false)
		#expect(hosts[peekTab] === paneHost)
		#expect(Self.blurRadius(of: paneHost) > 0)
		#expect(
			abs(Self.opacity(of: paneHost, in: content) - BrowserMetrics.Peek.backgroundOpacity) < 0.01,
			"the Peek's tab recedes again: \(Self.opacity(of: paneHost, in: content))"
		)
	}

	/// DEV-1529: the Peek is drawn in the tab content of the pane that shows its tab. Switching the
	/// pane to another tab takes the card and its page away with the tab; coming back brings them
	/// with it. With the Peek open and nothing changing, nothing renders, frame after frame, so a
	/// scroll in either page costs no SwiftUI work.
	@Test
	internal func thePeekIsInItsTabsContentAndGoesWithItsTab() async throws {
		let fixture = try await Self.openPeek()
		let peekPage = fixture.peek.tab.id
		let peekTab = fixture.organization.tabs[0].id
		let otherTab = fixture.organization.tabs[1].id
		var hosts: [BrowserCore.Tab.ID: NSView] = [:]
		let surface = BrowserSurfaceClient(
			attach: { id, view in hosts[id] = view },
			detach: { view in hosts = hosts.filter { $0.value !== view } }
		)
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 900, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let viewer = fixture.viewStore.scope(state: \.main.viewer, action: \.main.viewer)
		let content = NSHostingView(
			rootView: ViewerView(store: viewer, surface: surface)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.modifier(PeekHostPresentation(store: fixture.viewStore, windowID: fixture.store.state.main.id, surface: surface))
		)
		window.contentView = content
		defer {
			window.contentView = nil
			window.close()
		}
		func frame() {
			content.layoutSubtreeIfNeeded()
			window.displayIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
			content.layoutSubtreeIfNeeded()
			window.displayIfNeeded()
		}

		// The card's page is in the window, inside the pane showing the Peek's tab.
		try await pollUntil("the Peek's page in its tab's content", within: .seconds(5)) {
			frame()
			return hosts[peekPage]?.window === window && hosts[peekTab] != nil
		}
		let card = try #require(hosts[peekPage]).convert(try #require(hosts[peekPage]).bounds, to: nil)
		let pane = try #require(hosts[peekTab]).convert(try #require(hosts[peekTab]).bounds, to: nil)
		// It keeps its pane's height and leaves the pane's sides free: across, it's within the page
		// behind, which recedes about its centre.
		#expect(card.minX > pane.minX && card.maxX < pane.maxX, "the card is in its pane: \(card) in \(pane)")

		// Open and still, nothing renders.
		for _ in 0..<10 { frame() }
		#if DEBUG
		RenderTrace.startRecording()
		for _ in 0..<20 { frame() }
		let idle = RenderTrace.counts ?? [:]
		RenderTrace.stopRecording()
		expectNoDifference(idle["PeekTabContent"], nil)
		expectNoDifference(idle["PeekCard"], nil)
		#endif

		// Another tab in the pane: the card and its page go with the Peek's tab.
		fixture.viewStore.send(.main(.sidebar(.ui(.sidebar(.select(.tab(otherTab.rawValue)))))))
		try await pollUntil("the Peek's page gone with its tab", within: .seconds(5)) {
			frame()
			return hosts[peekPage] == nil
		}

		// Back to the Peek's tab: the card comes back with it.
		fixture.viewStore.send(.main(.sidebar(.ui(.sidebar(.select(.tab(peekTab.rawValue)))))))
		try await pollUntil("the Peek's page back with its tab", within: .seconds(5)) {
			frame()
			return hosts[peekPage]?.window === window
		}
	}

	/// DEV-1529: the click-outside area covers the window less the card in front, which is under
	/// it, inside its tab content.
	@Test
	internal func theClickOutsideAreaLeavesTheCardOut() {
		let shape = PeekClickOutsideShape(hole: CGRect(x: 100, y: 50, width: 400, height: 300))
		let path = shape.path(in: CGRect(x: 0, y: 0, width: 900, height: 600))
		#expect(path.contains(CGPoint(x: 20, y: 20), eoFill: true))
		#expect(!path.contains(CGPoint(x: 200, y: 200), eoFill: true))
		#expect(path.contains(CGPoint(x: 800, y: 500), eoFill: true))
		let whole = PeekClickOutsideShape(hole: nil).path(in: CGRect(x: 0, y: 0, width: 900, height: 600))
		#expect(whole.contains(CGPoint(x: 200, y: 200), eoFill: true))
	}

	/// DEV-1529: a tab content draws the window's Peeks over the tab it shows, and no other: not
	/// another tab's, another window's, or Little Arx's.
	@Test
	internal func aTabContentDrawsOnlyItsTabsPeeks() async throws {
		let fixture = try await Self.openPeek()
		let peek = try #require(fixture.store.state.peeks.first)
		let tabID = try #require(peek.source.tabID)
		let windowID = fixture.store.state.main.id
		let headers = BrowserPeekPaneHeaders(showsDeveloperHeaders: false, isSplit: false)
		let own = BrowserTabPeekPlacement(paneID: peek.source.paneID, tabID: tabID, headers: headers)
		let other = BrowserTabPeekPlacement(paneID: peek.source.paneID, tabID: fixture.organization.tabs[1].id, headers: headers)
		#expect(PeekTabContent.shows(peek, in: own, windowID: windowID))
		#expect(PeekTabContent.isFront(peek, in: own, windowID: windowID))
		#expect(!PeekTabContent.shows(peek, in: other, windowID: windowID))
		#expect(!PeekTabContent.shows(peek, in: own, windowID: UUID(999)))

		// Parked with another space, it isn't drawn, even where its tab is shown, as a Favorite is.
		var parked = peek
		parked.isHidden = true
		#expect(!PeekTabContent.shows(parked, in: own, windowID: windowID))
		#expect(!PeekTabContent.isFront(parked, in: own, windowID: windowID))
	}

	/// DEV-1533 inside the tab content (DEV-1529, 12 Dec 2026): the card's page goes through its
	/// first load as it did over the window. Blurred 24 pt until the engine reports the page
	/// loaded, then easing into focus with its filter kept until it's sharp, never dropped at
	/// once; the page behind keeps its own blur all along. Under the pane the card took the
	/// window's pinch blur fader, which sets a radius without easing, and the blur snapped off.
	@Test
	internal func aPeeksFirstLoadInItsTabContentEasesIntoFocus() async throws {
		let fixture = try await Self.openPeek()
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		let behind = fixture.organization.tabs[0].id
		try await pollUntil("the Peek's page blurred while it loads", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page].map(Self.blurRadius) == BrowserMetrics.Peek.loadingContentBlurRadius
		}
		let host = try #require(hosts.value[page])
		#expect(hosts.value[behind].map(Self.blurRadius) == BrowserMetrics.Peek.backgroundBlurRadius)

		// Loading, still blurred.
		Self.report(fixture, isLoading: true)
		content.layoutSubtreeIfNeeded()
		#expect(Self.blurRadius(of: host) == BrowserMetrics.Peek.loadingContentBlurRadius)

		// Loaded: the filter stays, easing to nothing, then goes.
		Self.report(fixture, isLoading: false)
		try await pollUntil("the Peek's page easing into focus", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return Self.hasBlurFilter(host) && Self.blurRadius(of: host) == 0
		}
		#expect(host.layer?.animation(forKey: "arxSurfaceBlurRadius") != nil, "it eases, not at once")
		try await pollUntil("the filter gone once the page is sharp", within: .seconds(5)) {
			CATransaction.flush()
			return !Self.hasBlurFilter(host)
		}
		#expect(hosts.value[behind].map(Self.blurRadius) == BrowserMetrics.Peek.backgroundBlurRadius)
	}

	/// The card's page is the window's as it was over the window (DEV-1529, 12 Dec 2026): a Peek
	/// of a tab shows that tab's page, not the placeholder the window's suppression of it put
	/// there, and the tab content gets what the window had, not what its host set for the page
	/// behind.
	@Test
	internal func aPeeksTabContentHasTheWindowsOwnPageSettings() async throws {
		let fixture = try await Self.openPeek(ofExistingTab: true)
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.organization.tabs[1].id
		try await pollUntil("the Peek's tab's page in its card", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page]?.window === window
		}
		#expect(hosts.value[page].map(Self.blurRadius) == 0, "a Peek of a loaded tab never blurs")

		let restored = PeekCardEnvironment()
		#expect(restored.isInteractive)
		#expect(restored.blurFader == nil)
		#expect(restored.suppressedTabs.isEmpty)
	}

	/// DEV-1509 inside the tab content (DEV-1529): a clicked Peek's page blurs on its way out, its
	/// engine page's own layer easing to `dismissalBlurRadius` as the card closes.
	@Test
	internal func aClosingPeeksPageBlursInItsTabContent() async throws {
		let fixture = try await Self.openPeek(origin: CGPoint(x: 400, y: 300))
		let (window, content, hosts) = Self.host(fixture)
		defer {
			window.contentView = nil
			window.close()
		}
		let page = fixture.peek.tab.id
		try await pollUntil("the Peek's page in its card", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page] != nil
		}
		Self.report(fixture, isLoading: true)
		Self.report(fixture, isLoading: false)
		try await pollUntil("the Peek's page sharp", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			CATransaction.flush()
			return hosts.value[page].map { !Self.hasBlurFilter($0) } == true
		}
		fixture.viewStore.send(.peekPresentation(.ui(.dismissPeek(windowID: fixture.store.state.main.id))))
		try await pollUntil("the closing Peek's page blurred", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return hosts.value[page].map(Self.blurRadius) == BrowserMetrics.Peek.dismissalBlurRadius
		}
	}

	private static func host(
		_ fixture: Fixture,
		arriving: Bool = false,
		motion: LockIsolated<BrowserPageAreaMotion?> = .init(nil),
		engine: EnginePages? = nil
	) -> (NSWindow, NSView, LockIsolated<[BrowserCore.Tab.ID: NSView]>) {
		let hosts: LockIsolated<[BrowserCore.Tab.ID: NSView]> = .init([:])
		let surface = BrowserSurfaceClient(
			attach: { id, view in
				hosts.withValue { $0[id] = view }
				engine?.attach(id, to: view)
			},
			detach: { view in
				hosts.withValue { $0 = $0.filter { $0.value !== view } }
				engine?.detach(view)
			}
		)
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 900, height: 600),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let viewer = fixture.viewStore.scope(state: \.main.viewer, action: \.main.viewer)
		let content = NSHostingView(
			rootView: ZStack {
				ViewerView(store: viewer, surface: surface)
				if arriving {
					MainIncomingTabContent(showsDeveloperHeaders: false)
				}
				PageAreaMotionProbe(motion: motion)
			}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.modifier(PeekHostPresentation(store: fixture.viewStore, windowID: fixture.store.state.main.id, surface: surface))
		)
		window.contentView = content
		window.orderFrontRegardless()
		return (window, content, hosts)
	}

	/// The engine's report on the Peek's first page.
	private static func report(
		_ fixture: Fixture,
		isLoading: Bool
	) {
		let peek = fixture.viewStore.withState { $0.peeks[id: fixture.peek.id] }
		guard let peek else { return }
		fixture.viewStore.send(.peeks(.element(id: peek.id, action: .viewer(.event(.navigation(
			peek.tab.id,
			peek.viewer.generation,
			.init(url: peek.tab.restoration.url, title: "Preview", isLoading: isLoading)
		))))))
	}

	private static func hasBlurFilter(_ host: NSView) -> Bool {
		host.layer?.filters?.contains { ($0 as? NSObject)?.value(forKey: "name") as? String == "arxSurfaceBlur" } == true
	}

	/// The engine page's own blur on a host's layer, as BrowserSurfaceClient sets it.
	private static func blurRadius(of host: NSView) -> CGFloat {
		let filter = host.layer?.filters?.first { ($0 as? NSObject)?.value(forKey: "name") as? String == "arxSurfaceBlur" }
		return ((filter as? NSObject)?.value(forKey: "inputRadius") as? CGFloat) ?? 0
	}

	/// A host's opacity on screen: every layer's from its own up to the window's, as presented.
	private static func opacity(
		of host: NSView,
		in root: NSView
	) -> Double {
		var opacity: Double = 1
		var layer: CALayer? = host.layer
		while let current = layer {
			opacity *= Double((current.presentation() ?? current).opacity)
			if current === root.layer { break }
			layer = current.superlayer
		}
		return opacity
	}

	// MARK: - Fixture

	private struct Fixture {
		let store: TestStoreOf<AppFeature>

		/// A live store on the same starting state, for the hosted view.
		let viewStore: StoreOf<AppFeature>
		let organization: BrowserOrganization
		let peek: PeekFeature.State
		let closed: LockIsolated<[BrowserCore.Tab.ID]>
		let asked: LockIsolated<[BrowserCore.Tab.ID]>
	}

	/// A window in the first space with a Peek open over its tab: of a link, or of the space's
	/// other tab.
	private static func openPeek(
		ofExistingTab: Bool = false,
		origin: CGPoint? = nil,
		inSplit: Bool = false
	) async throws -> Fixture {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: Self.otherProfile, name: "Other"))
		organization.spaces.append(.init(id: Self.otherProfileSpace, profileID: Self.otherProfile, name: "Elsewhere"))
		if inSplit {
			organization.splits = [SplitGroup(
				id: .init(rawValue: UUID(60)),
				spaceID: organization.spaces[0].id,
				tabIDs: [organization.tabs[0].id, organization.tabs[1].id],
				orientation: .horizontal,
				fractions: [0.5, 0.5]
			)]
		}
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		if inSplit {
			main.viewer.panes = [
				.init(id: UUID(61), item: .init(tab: organization.tabs[0])),
				.init(id: UUID(62), item: .init(tab: organization.tabs[1])),
			]
			main.viewer.fractions = [0.5, 0.5]
			main.viewer.activePaneID = UUID(61)
		}
		let state = AppFeature.State(main: main)
		let closed: LockIsolated<[BrowserCore.Tab.ID]> = .init([])
		let asked: LockIsolated<[BrowserCore.Tab.ID]> = .init([])
		// A closing card waits on it: never advanced, the card stays up as it closes.
		let clock = TestClock()
		let dependencies: (inout DependencyValues) -> Void = {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.continuousClock = clock
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { id in closed.withValue { $0.append(id) } }
			$0.browserEngine.permitsClosing = { id in
				asked.withValue { $0.append(id) }
				return true
			}
		}
		let store = TestStore(initialState: state, reducer: { AppFeature() }, withDependencies: dependencies)
		store.exhaustivity = .off(showSkippedAssertions: false)
		let viewStore = Store(initialState: state, reducer: { AppFeature() }, withDependencies: dependencies)
		let paneID = state.main.viewer.activePaneID
		let url = URL(string: "https://preview.example/")!
		let open: AppFeature.Action
		if ofExistingTab {
			open = .peekPresentation(.ui(.peekTab(organization.tabs[1].id, sourceWindowID: state.main.id, sourcePaneID: paneID)))
		} else if let origin {
			let source = try #require(state.peekSource(windowID: state.main.id, paneID: paneID))
			open = .peekPresentation(.ui(.peekURLFromSource(url, source, origin: origin)))
		} else {
			open = .peekPresentation(.ui(.peekURL(url, sourceWindowID: state.main.id, sourcePaneID: paneID)))
		}
		await store.send(open)
		await store.finish()
		await store.skipReceivedActions(strict: false)
		viewStore.send(open)
		let peek = try #require(store.state.peeks.first)
		expectNoDifference(peek.source.spaceID, organization.spaces[0].id)
		expectNoDifference(peek.source.tabID, organization.tabs[0].id)
		#expect(!peek.isHidden)
		closed.setValue([])
		asked.setValue([])
		return .init(store: store, viewStore: viewStore, organization: organization, peek: peek, closed: closed, asked: asked)
	}
}

/// Hands a test the window's page area motion, which its Peek host owns.
private struct PageAreaMotionProbe: View {
	let motion: LockIsolated<BrowserPageAreaMotion?>

	@Environment(\.browserPageAreaMotion)
	private var pageAreaMotion

	var body: some View {
		Color.clear
			.allowsHitTesting(false)
			.onAppear { motion.setValue(pageAreaMotion) }
	}
}

/// The engine's hosting rules for page views (`ChromiumBrowserEngine.attach`, `detach`, `mount`):
/// a page in a window waits for a windowless host to join one, a host in another window doesn't
/// take it, and a detached host's page leaves its host. Counts each time a page leaves a window,
/// which hides it until it has drawn again.
@MainActor
private final class EnginePages {
	private(set) var pages: [BrowserCore.Tab.ID: NSView] = [:]
	private(set) var leftWindow: [BrowserCore.Tab.ID: Int] = [:]
	private var hosts: [BrowserCore.Tab.ID: WeakView] = [:]
	private var watchers: [ObjectIdentifier: NSKeyValueObservation] = [:]

	private struct WeakView {
		weak var view: NSView?
	}

	func attach(
		_ id: BrowserCore.Tab.ID,
		to host: NSView
	) {
		let existing = hosts[id]?.view
		if existing !== host, existing?.window != nil, existing?.window !== host.window { return }
		for other in Array(hosts.keys) where other != id && hosts[other]?.view === host {
			unmount(other)
			hosts[other] = nil
		}
		hosts[id] = .init(view: host)
		mount(page(id), in: host)
	}

	func detach(_ host: NSView) {
		for id in Array(hosts.keys) where hosts[id]?.view === host {
			unmount(id)
			hosts[id] = nil
		}
	}

	private func page(_ id: BrowserCore.Tab.ID) -> NSView {
		if let page = pages[id] { return page }
		let page = PageView(frame: .zero)
		page.left = { [weak self] in self?.leftWindow[id, default: 0] += 1 }
		pages[id] = page
		return page
	}

	private func mount(
		_ page: NSView,
		in host: NSView
	) {
		guard page.superview !== host else { return }
		if page.window != nil, host.window == nil { return }
		page.frame = host.bounds
		host.addSubview(page)
	}

	private func unmount(_ id: BrowserCore.Tab.ID) {
		pages[id]?.removeFromSuperview()
	}

	private final class PageView: NSView {
		var left: () -> Void = {}
		private var wasInWindow: Bool = false

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if wasInWindow, window == nil { left() }
			wasInWindow = window != nil
		}
	}
}
