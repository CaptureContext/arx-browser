import AppKit
import AgentClient
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import ChatFeature
import CustomDump
import Foundation
import MainFeature
import SidebarFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-793: a sidebar tab dropped outside every Arx window moves into Little Arx at the drop
/// point, with its page left open.
@Suite(
	.dependencies {
		$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
		$0.uuid = .incrementing
	}
)
@MainActor
internal struct TabTearOffTests {
	private static let point: CGPoint = .init(x: 320, y: 540)

	@Test
	internal func aDroppedTabMovesIntoLittleArxWithItsPageOpen() async throws {
		let state = fixture()
		let tab = state.workspace.tabs[1]
		let space = state.workspace.spaces[0].id
		var closed: [BrowserCore.Tab.ID] = []
		var released: [BrowserCore.Tab.ID] = []
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { closed.append($0) }
			$0.browserSurface.release = { released.append($0) }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()

		let little = try #require(store.littleWindows.first)
		#expect(store.littleWindows.count == 1)
		expectNoDifference(little.tab, tab)
		expectNoDifference(little.spaceID, space)
		expectNoDifference(little.origin, Self.point)
		expectNoDifference(store.focusedWindowID, little.id)
		#expect(!store.workspace.tabs.ids.contains(tab.id))
		#expect(!store.main.sidebar.organization.tabs.ids.contains(tab.id))
		#expect(!store.main.knownTabIDs.contains(tab.id))
		#expect(store.main.sidebar.undo.isEmpty)
		expectNoDifference(closed, [])
		#expect(released.contains(tab.id))
	}

	/// A Peek of one of the window's open tabs moves that tab into Little Arx, as dragging it out
	/// does (5 Dec): the Peek goes, the tab leaves its space with its page open, and Little Arx
	/// opens where it usually does, since nothing was dropped anywhere.
	@Test
	internal func aPeekOfAnOpenTabMovesItIntoLittleArx() async throws {
		let state = fixture()
		let tab = state.workspace.tabs[1]
		var closed: [BrowserCore.Tab.ID] = []
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { closed.append($0) }
		}

		await store.send(.peekPresentation(.ui(.peekTab(
			tab.id,
			sourceWindowID: state.main.id,
			sourcePaneID: state.main.viewer.activePaneID
		)))).finish()
		let peek = try #require(store.peeks.first)
		#expect(peek.canMoveTabToLittleArx)

		await store.send(.peeks(.element(id: peek.id, action: .ui(.promote(.littleArx))))).finish()

		let little = try #require(store.littleWindows.first)
		expectNoDifference(little.tab, tab)
		expectNoDifference(little.origin, nil)
		#expect(store.peeks.isEmpty)
		#expect(!store.workspace.tabs.ids.contains(tab.id))
		#expect(!store.main.sidebar.organization.tabs.ids.contains(tab.id))
		expectNoDifference(closed, [])
	}

	/// A pinned tab stays in its window: its Peek offers no Little Arx.
	@Test
	internal func aPeekOfAPinnedTabKeepsLittleArxOff() async throws {
		var state = fixture()
		let tab = state.workspace.tabs[1]
		try state.workspace.move(.tab(tab.id.rawValue), to: .savedRoot, in: state.workspace.spaces[0].id)
		state.main.sidebar.organization = state.workspace
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
		}

		await store.send(.peekPresentation(.ui(.peekTab(
			tab.id,
			sourceWindowID: state.main.id,
			sourcePaneID: state.main.viewer.activePaneID
		)))).finish()
		let peek = try #require(store.peeks.first)
		#expect(!peek.canMoveTabToLittleArx)
	}

	/// The app smoke's tear-off phase closes the Little Arx it opened: the window goes, its page
	/// closes once, and no other window takes the focus it had (DEV-855).
	@Test
	internal func aTornOffLittleArxCloses() async throws {
		let state = fixture()
		let tab = state.workspace.tabs[1]
		let closed = LockIsolated<[BrowserCore.Tab.ID]>([])
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { id in closed.withValue { $0.append(id) } }
			$0.browserEngine.permitsClosing = { _ in true }
			$0.browserSurface.release = { _ in }
			$0.date = .constant(Date(timeIntervalSince1970: 1_000))
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)
		#expect(little.openerWindowID == nil)
		await store.send(.littleWindows(.element(id: little.id, action: .ui(.task)))).finish()

		await store.send(.littleWindows(.element(id: little.id, action: .ui(.close)))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.focusedWindowID == nil)
		expectNoDifference(closed.value, [tab.id])
	}

	/// A tab dropped on a Little Arx takes its place: the tab moves into Little Arx with its page
	/// open, and the page that window showed goes back to its space.
	@Test
	internal func aTabDroppedOnLittleArxTakesItsPlace() async throws {
		let state = fixture()
		let shown = state.workspace.tabs[0]
		let dropped = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.permitsClosing = { _ in true }
			$0.browserSurface.release = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(shown.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)

		await store.send(.littleArx(.ui(.dropTab(dropped.id, from: store.main.id, onto: little.id, at: Self.point)))).finish()

		expectNoDifference(store.littleWindows.map(\.tab.id), [dropped.id])
		#expect(store.main.sidebar.organization.tabs.ids.contains(shown.id))
		#expect(!store.main.sidebar.organization.tabs.ids.contains(dropped.id))
	}

	/// A launcher bar shows no page: a tab dropped on it closes it and opens in Little Arx.
	@Test
	internal func aTabDroppedOnTheLauncherBarClosesIt() async throws {
		let state = fixture()
		let dropped = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserSurface.release = { _ in }
		}
		await store.send(.littleArx(.ui(.openLittleArx()))).finish()
		let launcher = try #require(store.littleWindows.first)
		#expect(launcher.isCommandOnly)

		await store.send(.littleArx(.ui(.dropTab(dropped.id, from: store.main.id, onto: launcher.id, at: Self.point)))).finish()

		expectNoDifference(store.littleWindows.map(\.tab.id), [dropped.id])
	}

	/// Page PiP always floats, so a tab dropped on a Little Arx that's Page PiP stays.
	@Test
	internal func aTabDroppedOnLittleArxInPagePictureInPictureStays() async throws {
		let state = fixture()
		let shown = state.workspace.tabs[0]
		let dropped = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserSurface.release = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(shown.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)
		await store.send(.littleWindows(.element(id: little.id, action: .ui(.setPictureInPicture(true))))).finish()

		await store.send(.littleArx(.ui(.dropTab(dropped.id, from: store.main.id, onto: little.id, at: Self.point)))).finish()

		expectNoDifference(store.littleWindows.map(\.tab.id), [shown.id])
		#expect(store.main.sidebar.organization.tabs.ids.contains(dropped.id))
	}

	/// Keep Window on Top turns Little Arx into a regular window and back; a launcher bar stays as it is.
	@Test
	internal func littleArxSwitchesBetweenOverlayAndWindow() async throws {
		let state = fixture()
		let tab = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserSurface.release = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)
		#expect(little.floatsOnTop)

		await store.send(.littleWindows(.element(id: little.id, action: .ui(.setFloatsOnTop(false))))).finish()
		#expect(store.littleWindows[id: little.id]?.floatsOnTop == false)

		await store.send(.littleWindows(.element(id: little.id, action: .ui(.setFloatsOnTop(true))))).finish()
		#expect(store.littleWindows[id: little.id]?.floatsOnTop == true)

		await store.send(.littleArx(.ui(.openLittleArx()))).finish()
		let launcher = try #require(store.littleWindows.first { $0.isCommandOnly })
		await store.send(.littleWindows(.element(id: launcher.id, action: .ui(.setFloatsOnTop(false))))).finish()
		#expect(store.littleWindows[id: launcher.id]?.floatsOnTop == true)
	}

	@Test
	internal func theShownTabLeavesItsWindowShowingAnother() async throws {
		let state = fixture()
		let shown = state.workspace.tabs[0]
		let other = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(shown.id, Self.point))))).finish()

		expectNoDifference(store.littleWindows.first?.tab.id, shown.id)
		#expect(store.main.viewer.item.tab?.id != shown.id)
		#expect(store.main.sidebar.organization.tabs.ids.contains(other.id))
	}

	@Test
	internal func anotherWindowsTabMovesToo() async throws {
		var state = fixture()
		let windowID = UUID(40)
		state.windows.append(MainFeature.State(
			organization: state.workspace,
			spaceID: state.workspace.spaces[0].id,
			id: windowID
		))
		let tab = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.windows(.element(id: windowID, action: .transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point)))))).finish()

		expectNoDifference(store.littleWindows.first?.tab, tab)
		#expect(!store.workspace.tabs.ids.contains(tab.id))
		#expect(!store.main.sidebar.organization.tabs.ids.contains(tab.id))
	}

	@Test
	internal func aTabInASplitLeavesItsGroup() async throws {
		var state = fixture()
		let first = state.workspace.tabs[0].id
		let second = state.workspace.tabs[1].id
		try state.workspace.joinSplit([second], with: first, newID: .init(rawValue: UUID(60)))
		state.main.sidebar.organization = state.workspace
		state.unsavedOrganization = state.workspace
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(second, Self.point))))).finish()

		expectNoDifference(store.littleWindows.first?.tab.id, second)
		#expect(store.workspace.split(containing: first) == nil)
		#expect(store.workspace.splits.isEmpty)
	}

	@Test
	internal func aChatTabMovesIntoLittleArx() async throws {
		var state = fixture()
		let chat = BrowserCore.Tab(
			id: .init(rawValue: UUID(30)),
			profileID: state.workspace.profiles[0].id,
			restoration: .init(title: "Chat", url: URL(string: "arx://chat")!)
		)
		try state.workspace.update {
			$0.tabs.append(chat)
			$0.spaces[0].unpinnedTabs.append(chat.id)
		}
		state.main.sidebar.organization = state.workspace
		state.main.knownTabIDs.insert(chat.id)
		var closed: [BrowserCore.Tab.ID] = []
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { closed.append($0) }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()

		#expect(chat.isChat)
		expectNoDifference(store.littleWindows.first?.tab, chat)
		#expect(!store.workspace.tabs.ids.contains(chat.id))
		expectNoDifference(closed, [])
	}

	@Test
	internal func aTornOffChatTabKeepsItsComposer() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		let profileID = chat.profileID
		var chats = ChatFeature.State(id: profileID)
		var surface = ChatSurface(newChatProvider: .claude)
		surface.draft = "Half-written question"
		chats.surfaces[.tab(chat.id.rawValue)] = surface
		state.chats.append(chats)
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()

		expectNoDifference(store.littleWindows.first?.tab.id, chat.id)
		expectNoDifference(store.chats[id: profileID]?.surfaces[.tab(chat.id.rawValue)]?.draft, "Half-written question")
		#expect(store.tabsTearingOff.isEmpty)
	}

	@Test(arguments: [true, false])
	internal func aPendingTearOffKeepsItsChatSurface(pending: Bool) throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		var chats = ChatFeature.State(id: chat.profileID)
		chats.surfaces[.tab(chat.id.rawValue)] = ChatSurface(newChatProvider: .claude)
		state.chats.append(chats)
		if pending { state.tabsTearingOff = [chat.id] }
		var organization = state.workspace
		try organization.update { $0.removeTab(chat.id) }

		// The window publishes its organization without the tab before Little Arx shows it.
		_ = AppFeature()._reduce(into: &state, action: .main(.delegate(.organizationChanged(organization))))

		#expect((state.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] != nil) == pending)
	}

	@Test
	internal func aChatTabInLittleArxFollowsItsChat() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		state.chats.append(ChatFeature.State(id: chat.profileID))
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()
		let conversationID = AgentConversation.ID(rawValue: UUID(80))

		await store.send(.chats(.element(
			id: chat.profileID,
			action: .delegate(.surfaceChanged(.tab(chat.id.rawValue), conversationID))
		))).finish()

		let little = try #require(store.littleWindows.first)
		expectNoDifference(little.tab.chatAddress?.conversationID, conversationID.rawValue)
		#expect(little.tab.isChat)
	}

	@Test
	internal func theTornOffTabLeavesTheMoveSelection() async throws {
		var state = fixture()
		let kept = state.workspace.tabs[0].id
		let tab = state.workspace.tabs[1].id
		state.main.sidebar.moveSelection = [.tab(kept.rawValue), .tab(tab.rawValue)]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab, Self.point))))).finish()

		expectNoDifference(store.main.sidebar.moveSelection, [.tab(kept.rawValue)])
	}

	@Test
	internal func closingLittleArxForgetsTheChatTabsSurface() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		var chats = ChatFeature.State(id: chat.profileID)
		var surface = ChatSurface(newChatProvider: .claude)
		surface.draft = "Left behind"
		chats.surfaces[.tab(chat.id.rawValue)] = surface
		state.chats.append(chats)
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.permitsClosing = { _ in true }
			$0.date = .constant(Date(timeIntervalSince1970: 1_000))
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)
		#expect(store.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] != nil)

		await store.send(.littleWindows(.element(id: little.id, action: .ui(.close)))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] == nil)
	}

	@Test
	internal func aTabAPeekShowsStays() async throws {
		var state = fixture()
		let tab = state.workspace.tabs[1]
		state.peeks.append(.init(
			id: UUID(81),
			source: .init(
				windowID: state.main.id,
				paneID: state.main.viewer.activePaneID,
				tabID: state.workspace.tabs[0].id,
				spaceID: state.main.sidebar.spaceID,
				profileID: tab.profileID,
				identity: "Fixture"
			),
			tab: tab,
			isTemporary: false
		))
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.main.sidebar.organization.tabs.ids.contains(tab.id))
		#expect(store.workspace.tabs.ids.contains(tab.id))
	}

	@Test
	internal func aProfileChangeInLittleArxForgetsTheChatTabsSurface() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		var chats = ChatFeature.State(id: chat.profileID)
		chats.surfaces[.tab(chat.id.rawValue)] = ChatSurface(newChatProvider: .claude)
		state.chats.append(chats)
		let otherProfile = Profile.ID(rawValue: UUID(70))
		let otherSpace = Space.ID(rawValue: UUID(71))
		try state.workspace.update {
			$0.profiles.append(.init(id: otherProfile, name: "Other"))
			$0.spaces.append(.init(id: otherSpace, profileID: otherProfile, name: "Elsewhere"))
		}
		state.main.sidebar.organization = state.workspace
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)

		await store.send(.littleWindows(.element(
			id: little.id,
			action: .event(.profileChangeDecision(otherProfile, otherSpace, true))
		))).finish()

		#expect(store.littleWindows.first?.tab.id != chat.id)
		#expect(store.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] == nil)
	}

	@Test
	internal func aTornOffChatTabGoesBackToTheSidebarWithoutAPage() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		let destination = state.workspace.spaces[1].id
		let opened = LockIsolated<[BrowserCore.Tab.ID]>([])
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { tab in
				opened.withValue { $0.append(tab.id) }
				if tab.isChat { throw CancellationError() }
			}
			$0.browserEngine.close = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)

		await store.send(.littleWindows(.element(id: little.id, action: .delegate(.promote(destination))))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.workspace.spaces[id: destination]?.unpinnedTabs.contains(chat.id) == true)
		#expect(!opened.value.contains(chat.id))
	}

	@Test
	internal func aTornOffTabKeepsItsVolume() async throws {
		var state = fixture()
		let tab = state.workspace.tabs[1]
		state.media.isAvailable = true
		state.media.isObserving = true
		state.media.observationID = 1
		state.supportsTabVolume = true
		state.tabVolumes = [tab.id: 0.4]
		let volumes = LockIsolated<[BrowserCore.Tab.ID: Double]>([:])
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserMedia.supportsVolume = { true }
			$0.browserMedia.setVolume = { id, volume in volumes.withValue { $0[id] = volume } }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()

		// The next media snapshot keeps the volume of the page Little Arx holds.
		await store.send(.media(.event(.changed(state.media.snapshot, observationID: 1)))).finish()
		expectNoDifference(store.tabVolumes, [tab.id: 0.4])

		await store.send(.appMedia(.ui(.setTabVolume(tab.id, 0.2)))).finish()
		expectNoDifference(store.tabVolumes, [tab.id: 0.2])
		expectNoDifference(volumes.value[tab.id], 0.2)
	}

	@Test
	internal func aTornOffPagesPinnedChatSurfaceGoes() async throws {
		var state = fixture()
		let tab = state.workspace.tabs[1]
		state.main.chatPins[tab.id] = UUID(80)
		var chats = ChatFeature.State(id: tab.profileID)
		chats.surfaces[.pinned(tab.id.rawValue)] = ChatSurface(newChatProvider: .claude)
		state.chats.append(chats)
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point))))).finish()

		expectNoDifference(store.littleWindows.first?.tab.id, tab.id)
		#expect(store.chats[id: tab.profileID]?.surfaces[.pinned(tab.id.rawValue)] == nil)
	}

	@Test(arguments: [false, true])
	internal func promotingATornOffChatKeepsItsSurfaceOnlyInItsProfile(acrossProfiles: Bool) async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		var chats = ChatFeature.State(id: chat.profileID)
		chats.surfaces[.tab(chat.id.rawValue)] = ChatSurface(newChatProvider: .claude)
		state.chats.append(chats)
		let otherProfile = Profile.ID(rawValue: UUID(70))
		let otherSpace = Space.ID(rawValue: UUID(71))
		try state.workspace.update {
			$0.profiles.append(.init(id: otherProfile, name: "Other"))
			$0.spaces.append(.init(id: otherSpace, profileID: otherProfile, name: "Elsewhere"))
		}
		state.main.sidebar.organization = state.workspace
		let destination = acrossProfiles ? otherSpace : state.workspace.spaces[1].id
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(chat.id, Self.point))))).finish()
		let little = try #require(store.littleWindows.first)

		await store.send(.littleWindows(.element(id: little.id, action: .delegate(.promote(destination))))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.workspace.spaces[id: destination]?.unpinnedTabs.isEmpty == false)
		#expect((store.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] != nil) == !acrossProfiles)
	}

	@Test
	internal func aRefusedTearOffForgetsTheChatSurfaceAndClosesThePage() async throws {
		var state = fixture()
		let chat = try addChatTab(to: &state)
		var chats = ChatFeature.State(id: chat.profileID)
		chats.surfaces[.tab(chat.id.rawValue)] = ChatSurface(newChatProvider: .claude)
		state.chats.append(chats)
		try state.workspace.update { $0.removeTab(chat.id) }
		state.tabsTearingOff = [chat.id]
		let closed = LockIsolated<[BrowserCore.Tab.ID]>([])
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.close = { id in closed.withValue { $0.append(id) } }
		}

		// The space went away while the page's old host let go.
		await store.send(.littleArx(.event(.tabTornOff(chat, Space.ID(rawValue: UUID(99)), Self.point)))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.tabsTearingOff.isEmpty)
		#expect(store.chats[id: chat.profileID]?.surfaces[.tab(chat.id.rawValue)] == nil)
		expectNoDifference(closed.value, [chat.id])
	}

	@Test
	internal func savedTabsAndFavoritesStay() async throws {
		var state = fixture()
		let favorite = state.workspace.tabs[0].id
		let saved = state.workspace.tabs[1].id
		try state.workspace.move(.tab(favorite.rawValue), to: .favoritesRoot, in: state.workspace.spaces[0].id)
		try state.workspace.move(.tab(saved.rawValue), to: .savedRoot, in: state.workspace.spaces[0].id)
		state.main.sidebar.organization = state.workspace
		let before = state.workspace
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(favorite, Self.point))))).finish()
		await store.send(.main(.transfer(.ui(.dropTabOutsideWindows(saved, Self.point))))).finish()

		#expect(store.littleWindows.isEmpty)
		expectNoDifference(store.main.sidebar.organization, before)
	}

	@Test
	internal func aPrivateWindowKeepsItsTabs() async throws {
		var state = fixture()
		let windowID = UUID(41)
		state.windows.append(MainFeature.State(
			organization: state.workspace,
			spaceID: state.workspace.spaces[0].id,
			isPrivate: true,
			id: windowID
		))
		let tab = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}

		await store.send(.windows(.element(id: windowID, action: .transfer(.ui(.dropTabOutsideWindows(tab.id, Self.point)))))).finish()

		#expect(store.littleWindows.isEmpty)
		#expect(store.windows[id: windowID]?.sidebar.organization.tabs.ids.contains(tab.id) == true)
	}

	@Test
	internal func littleArxNeverCarriesAPageIntoAnotherProfile() async throws {
		var state = fixture()
		let otherProfile = Profile.ID(rawValue: UUID(70))
		let otherSpace = Space.ID(rawValue: UUID(71))
		try state.workspace.update {
			$0.profiles.append(.init(id: otherProfile, name: "Other"))
			$0.spaces.append(.init(id: otherSpace, profileID: otherProfile, name: "Elsewhere"))
		}
		let tab = state.workspace.tabs[1]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserEngine.open = { _ in }
		}

		await store.send(.littleArx(.event(.tabTornOff(tab, otherSpace, Self.point)))).finish()

		#expect(store.littleWindows.isEmpty)
	}

	private func addChatTab(to state: inout AppFeature.State) throws -> BrowserCore.Tab {
		let chat = BrowserCore.Tab(
			id: .init(rawValue: UUID(30)),
			profileID: state.workspace.profiles[0].id,
			restoration: .init(title: "Chat", url: URL(string: "arx://chat")!)
		)
		try state.workspace.update {
			$0.tabs.append(chat)
			$0.spaces[0].unpinnedTabs.append(chat.id)
		}
		state.main.sidebar.organization = state.workspace
		state.main.knownTabIDs.insert(chat.id)
		return chat
	}

	private func fixture() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(
			organization: organization,
			spaceID: organization.spaces[0].id
		))
		state.main.viewer.item = .init(tab: organization.tabs[0])
		return state
	}
}

/// A tab dragged out whose drop never reaches its row ends anyway once the button is up, so the
/// small window that follows the pointer doesn't stay on screen (5 Dec).
internal struct DragReleaseWatchTests {
	@Test
	internal func aHeldButtonNeverEndsTheDrag() {
		var watch = DragReleaseWatch()
		let start = ContinuousClock.now
		let result1 = watch.update(isPressed: true, at: start)
		#expect(!result1)
		let result2 = watch.update(isPressed: true, at: start.advanced(by: .seconds(5)))
		#expect(!result2)
	}

	@Test
	internal func aReleasedButtonEndsItAfterTheGrace() {
		var watch = DragReleaseWatch()
		let start = ContinuousClock.now
		let result3 = watch.update(isPressed: false, at: start)
		#expect(!result3)
		let result4 = watch.update(isPressed: false, at: start.advanced(by: .milliseconds(100)))
		#expect(!result4)
		let result5 = watch.update(isPressed: false, at: start.advanced(by: DragReleaseWatch.grace))
		#expect(result5)
	}

	@Test
	internal func pressingAgainStartsTheGraceOver() {
		var watch = DragReleaseWatch()
		let start = ContinuousClock.now
		_ = watch.update(isPressed: false, at: start)
		let result6 = watch.update(isPressed: true, at: start.advanced(by: .milliseconds(200)))
		#expect(!result6)
		let result7 = watch.update(isPressed: false, at: start.advanced(by: .milliseconds(300)))
		#expect(!result7)
		let result8 = watch.update(isPressed: false, at: start.advanced(by: .milliseconds(550)))
		#expect(result8)
	}
}

/// The small window that grew into a dropped tab's new window fades and closes even though nothing
/// holds it once the drag is over (5 Dec): freed mid-fade, it stayed on screen until Arx quit.
@MainActor
internal struct TabTearOffGhostTests {
	/// A page's picture taller than the room under the title stays under it (5 Dec): filling the
	/// window, it pushed the title out.
	@Test
	internal func thePicturesStayUnderTheTitle() async throws {
		let ghost = TabTearOffGhost(title: "Page", site: "example.com", size: .init(width: 200, height: 130))
		let context = try #require(CGContext(
			data: nil, width: 800, height: 2_000, bitsPerComponent: 8, bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		))
		context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
		context.fill(CGRect(x: 0, y: 0, width: 800, height: 2_000))
		ghost.picture = try #require(context.makeImage())
		let view = try #require(ghost.windowForTesting.contentView)
		view.frame = .init(x: 0, y: 0, width: 200, height: 130)
		view.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(100))
		view.layoutSubtreeIfNeeded()

		let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
		view.cacheDisplay(in: view.bounds, to: bitmap)
		let scale = CGFloat(bitmap.pixelsHigh) / view.bounds.height
		func isRed(atPoint y: CGFloat) -> Bool {
			let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: Int(y * scale))?.usingColorSpace(.deviceRGB)
			return (color?.redComponent ?? 0) > 0.8 && (color?.greenComponent ?? 1) < 0.4
		}
		#expect(!isRed(atPoint: 12), "the title strip is covered")
		#expect(isRed(atPoint: 80), "the picture is missing")
	}

	@Test
	internal func aSettledWindowClosesOnceDiscardedAndLetGo() async throws {
		weak var window: NSWindow?
		do {
			let ghost = TabTearOffGhost(title: "Page", site: "example.com", size: .init(width: 120, height: 80))
			window = ghost.windowForTesting
			ghost.windowForTesting.alphaValue = 0
			ghost.show(at: .init(x: -4_000, y: -4_000))
			try await Task.sleep(for: .milliseconds(100))
			ghost.settle(into: .init(x: -4_000, y: -4_000, width: 400, height: 300))
			try await Task.sleep(for: .milliseconds(100))
			#expect(window?.isVisible == true)
			ghost.discard()
		}
		try await Task.sleep(for: TabTearOffGhost.discardLimit + .milliseconds(300))
		#expect(window?.isVisible != true)
	}
}
