import AppUI
import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import BrowserEngineClient
import CoreGraphics
import Foundation
import MainFeature
import _ComposableArchitecture

// MARK: - Background agent spaces (DEV-867) and targets (DEV-868)

// Each MCP client gets a background space per profile it works in: pages with no window, at a
// viewport of their own, in no space, window or sidebar. They stand in the organization only as
// the client's own checks read it (`automationOrganization(for:)`), so every page tool works on
// them as on the person's tabs, while the person's selection, focus and spaces never change.

extension AppFeature.State {
	/// The client's background spaces in the profiles it holds a profile grant for: a space's
	/// tabs are its own, so they come with the profile, never with a space or tab grant.
	internal func agentSpaces(for client: AutomationClient) -> [AgentSpace] {
		automation.agentSpaces.filter { space in
			space.clientID == client.id && AutomationAccess.permitsProfile(space.profileID, client: client)
		}
	}

	/// The organization as `client`'s checks read it: the person's, with the client's own
	/// background spaces; for a grant limited to the background, those spaces alone.
	internal func automationOrganization(for client: AutomationClient) -> BrowserOrganization {
		let spaces = agentSpaces(for: client)
		guard !spaces.isEmpty || client.backgroundOnly else { return workspace }
		return workspace.addingAgentSpaces(spaces, onlyBackground: client.backgroundOnly)
	}

	/// The IDs of the client's background spaces, whose items the inventory marks `background`.
	internal func automationBackgroundSpaces(for client: AutomationClient) -> Set<Space.ID> {
		Set(agentSpaces(for: client).map(\.id))
	}

	/// One item as the client sees it, with its target (DEV-868).
	internal func automationInventoryItem(
		_ id: UUID,
		kind: AutomationInventoryItem.Kind? = nil,
		client: AutomationClient,
		snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot]
	) -> AutomationInventoryItem? {
		AutomationInventoryBuilder.item(
			id,
			kind: kind,
			client: client,
			organization: automationOrganization(for: client),
			snapshots: snapshots,
			backgroundSpaces: automationBackgroundSpaces(for: client)
		)
	}

	/// Every item the client sees, with its target (DEV-868).
	internal func automationInventoryItems(
		client: AutomationClient,
		snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot]
	) -> [AutomationInventoryItem] {
		AutomationInventoryBuilder.items(
			client: client,
			organization: automationOrganization(for: client),
			snapshots: snapshots,
			backgroundSpaces: automationBackgroundSpaces(for: client)
		)
	}

	/// A tab of the person's or of an agent's background space.
	internal func automationTab(_ id: BrowserCore.Tab.ID) -> BrowserCore.Tab? {
		if let tab = workspace.tabs[id: id] { return tab }
		return agentSpace(containing: id)?.tabs[id: id]
	}

	/// The background space a tab is in, if it's in one.
	internal func agentSpace(containing tabID: BrowserCore.Tab.ID) -> AgentSpace? {
		guard !automation.agentSpaces.isEmpty else { return nil }
		return automation.agentSpaces.first { $0.tabs[id: tabID] != nil }
	}

	internal func isBackgroundTab(_ id: BrowserCore.Tab.ID) -> Bool {
		agentSpace(containing: id) != nil
	}

	/// Every background tab.
	internal var backgroundTabIDs: Set<BrowserCore.Tab.ID> {
		Set(automation.agentSpaces.flatMap { $0.tabs.ids })
	}

	/// The person's tabs and the agents' background tabs.
	internal var automationTabIDs: Set<BrowserCore.Tab.ID> {
		let ids = Set(workspace.tabs.ids)
		guard !automation.agentSpaces.isEmpty else { return ids }
		return ids.union(backgroundTabIDs)
	}

	/// The client's background space in a profile.
	internal func agentSpace(
		clientID: UUID,
		profileID: Profile.ID
	) -> AgentSpace? {
		automation.agentSpaces.first { $0.clientID == clientID && $0.profileID == profileID }
	}

	/// The profile `openTab` with target `background` opens in: its target's, a profile the
	/// client holds or a space in one, the client's background space included.
	internal func backgroundProfile(
		for command: AutomationCommand,
		client: AutomationClient
	) -> Profile.ID? {
		let id = command.targetID
		if let profile = workspace.profiles[id: .init(rawValue: id)] { return profile.id }
		if let space = workspace.spaces[id: .init(rawValue: id)] { return space.profileID }
		if let agentSpace = automation.agentSpaces[id: .init(rawValue: id)], agentSpace.clientID == client.id {
			return agentSpace.profileID
		}
		return nil
	}

	/// The checks of a command that names a target or acts on a background tab or space
	/// (DEV-867, DEV-868), after the generic ones found its target at its revision. Nil lets the
	/// command through.
	internal func automationTargetValidation(
		_ command: AutomationCommand,
		target: AutomationInventoryItem,
		client: AutomationClient
	) -> AutomationFailure? {
		let isBackground = target.target == .background
		switch command.action {
		case .moveToUser:
			guard target.kind == .tab, isBackground else { return .wrongTarget }
			guard !client.backgroundOnly else { return .denied }
			if let destinationID = command.destinationID {
				guard
					let space = workspace.spaces[id: .init(rawValue: destinationID)],
					space.profileID.rawValue == target.profileID
				else { return .invalidRequest }
			}
			return nil

		case .sendToBackground:
			guard target.kind == .tab, !isBackground else { return .wrongTarget }
			let tabID = BrowserCore.Tab.ID(rawValue: target.id)
			guard case .unpinned = workspace.location(of: tabID) else { return .invalidRequest }
			guard
				let tab = workspace.tabs[id: tabID],
				AutomationAccess.permitsProfile(tab.profileID, client: client)
			else { return .denied }
			return backgroundLimitFailure(clientID: client.id, profileID: tab.profileID, besides: tabID)

		case .keepBackground:
			guard target.kind == .space, isBackground else { return .wrongTarget }
			return nil

		default:
			if let named = command.target, named != (target.target ?? .user) { return .wrongTarget }
			guard isBackground, target.kind == .tab else { return nil }

			// A background tab navigates, reloads, ends, changes its viewport or engine, and
			// moves to the person; it's never pinned, selected or put in a space or split.
			let applies: Set<AutomationCommand.Action> = [
				.navigate, .reload, .back, .forward, .stop, .closeTab, .setViewport, .setPageEngine,
			]
			return applies.contains(command.action) ? nil : .wrongTarget
		}
	}

	/// Why one more background tab can't open in the client's space in a profile: the agent's
	/// own limit, or the profile's viewports, which background tabs share with `openTab`'s.
	internal func backgroundLimitFailure(
		clientID: UUID,
		profileID: Profile.ID,
		besides tabID: BrowserCore.Tab.ID? = nil
	) -> AutomationFailure? {
		let count = agentSpace(clientID: clientID, profileID: profileID)?.tabs.count ?? 0
		guard count < AgentSpace.maximumTabs else { return .limitExceeded }
		return automationViewportLimitReached(in: profileID, besides: tabID) ? .limitExceeded : nil
	}

	/// `openTab` with target `background`, checked: the client holds the profile, and its space
	/// there has room.
	internal func automationBackgroundOpenValidation(
		_ command: AutomationCommand,
		client: AutomationClient,
		snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot]
	) -> AutomationFailure? {
		guard let target = automationInventoryItem(command.targetID, client: client, snapshots: snapshots)
		else { return .denied }
		guard target.revision == command.expectedRevision else { return .staleTarget }
		guard target.kind == .profile || target.kind == .space else { return .invalidRequest }
		guard
			let profileID = backgroundProfile(for: command, client: client),
			AutomationAccess.permitsProfile(profileID, client: client)
		else { return .denied }
		return nil
	}

	/// What the sidebar's Agents list shows (DEV-867): every client with background tabs or
	/// acting on the person's tabs, in the order their spaces opened, with the tabs each drives.
	internal var sidebarAgents: [SidebarAgent] {
		var order: [UUID] = []
		var tabs: [UUID: [SidebarAgent.Tab]] = [:]
		let needsYou = automation.tabsNeedingYou
		for space in automation.agentSpaces where !space.tabs.isEmpty {
			if tabs[space.clientID] == nil { order.append(space.clientID) }
			for tab in space.tabs {
				let presence = automation.presence[tab.id].flatMap { $0.isStopped ? nil : $0 }
				tabs[space.clientID, default: []].append(.init(
					id: tab.id,
					title: tab.displayTitle,
					host: tab.restoration.url.host(percentEncoded: false),
					isBackground: true,
					isDriven: presence != nil,
					drivenUntil: presence?.actingFadesAt,
					needsYou: needsYou.contains(tab.id)
				))
			}
		}

		// The person's tabs an agent is acting on, by tab ID so the list keeps its order.
		for (tabID, presence) in automation.presence.sorted(by: { $0.key.rawValue.uuidString < $1.key.rawValue.uuidString })
		where !presence.isStopped && presence.isActive {
			guard let tab = workspace.tabs[id: tabID] else { continue }
			if tabs[presence.clientID] == nil { order.append(presence.clientID) }
			tabs[presence.clientID, default: []].append(.init(
				id: tab.id,
				title: tab.displayTitle,
				host: tab.reopeningURL.host(percentEncoded: false),
				isBackground: false,
				isDriven: true,
				needsYou: needsYou.contains(tab.id)
			))
		}

		// The person's tabs a waiting request is about, which no agent acts on yet (DEV-1464).
		for pending in automation.approvalQueue {
			let clientID = pending.request.clientID
			for tabID in automation.tabsNeedingYou(by: pending) where tabs[clientID]?.contains(where: { $0.id == tabID }) != true {
				guard let tab = workspace.tabs[id: tabID] else { continue }
				if tabs[clientID] == nil { order.append(clientID) }
				tabs[clientID, default: []].append(.init(
					id: tab.id,
					title: tab.displayTitle,
					host: tab.reopeningURL.host(percentEncoded: false),
					isBackground: false,
					isDriven: false,
					needsYou: true
				))
			}
		}
		return order.compactMap { clientID in
			guard let client = automationPreferences.clients.first(where: { $0.id == clientID }) else { return nil }
			return .init(id: clientID, name: client.name, tabs: tabs[clientID] ?? [])
		}
	}

	/// Every ordinary window shows the same Agents list; private windows show none.
	internal mutating func publish(sidebarAgents agents: [SidebarAgent]) {
		let mainAgents = main.isPrivate ? [] : agents
		if main.agents != mainAgents { main.agents = mainAgents }
		for id in windows.ids {
			let shown = windows[id: id]?.isPrivate == true ? [] : agents
			if windows[id: id]?.agents != shown { windows[id: id]?.agents = shown }
		}

		// A preview of a tab that left the background goes.
		let background = backgroundTabIDs
		for (windowID, tabID) in automation.agentPeeks where !background.contains(tabID) {
			automation.agentPeeks[windowID] = nil
			setAgentPreview(nil, in: windowID)
		}
	}

	internal mutating func setAgentPreview(
		_ preview: SidebarAgentPreview?,
		in windowID: UUID
	) {
		if windowID == main.id {
			if main.agentPreview != preview { main.agentPreview = preview }
		} else if windows[id: windowID] != nil, windows[id: windowID]?.agentPreview != preview {
			windows[id: windowID]?.agentPreview = preview
		}
	}

	/// The person's space a background tab moves into for the window they took it over from:
	/// the window's own space when it's in the tab's profile, else the profile's first space.
	internal func takeOverSpace(
		for tab: BrowserCore.Tab,
		windowID: UUID?
	) -> Space.ID? {
		let host = windowID.flatMap { $0 == main.id ? main : windows[id: $0] } ?? main
		if
			!host.isPrivate,
			let space = workspace.spaces[id: host.sidebar.spaceID],
			space.profileID == tab.profileID
		{
			return space.id
		}
		return workspace.spaces.first { $0.profileID == tab.profileID }?.id
	}
}

// MARK: - Keyboard activity

/// How long ago the person last pressed a key anywhere on the Mac, so an agent never takes
/// keyboard focus from them while they type (DEV-868).
public struct KeyboardActivityClient: Sendable {
	public var secondsSinceLastKeyDown: @Sendable () -> TimeInterval

	public init(secondsSinceLastKeyDown: @escaping @Sendable () -> TimeInterval) {
		self.secondsSinceLastKeyDown = secondsSinceLastKeyDown
	}

	/// The person counts as typing for this long after a key.
	public static let typingWindow: TimeInterval = 2

	public var isTyping: Bool { secondsSinceLastKeyDown() < Self.typingWindow }
}

extension KeyboardActivityClient: DependencyKey {
	public static let liveValue: Self = .init {
		CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
	}

	/// Nobody types in tests unless a test says so.
	public static let testValue: Self = .init { .infinity }
	public static let previewValue: Self = testValue
}

extension DependencyValues {
	public var keyboardActivity: KeyboardActivityClient {
		get { self[KeyboardActivityClient.self] }
		set { self[KeyboardActivityClient.self] = newValue }
	}
}

extension AutomationCommand {
	/// Whether the command would move keyboard focus or what the person sees in their windows:
	/// it waits while they type (DEV-868).
	internal var takesFocus: Bool {
		switch action {
		case .selectTab, .selectSpace, .focusWindow: true
		case .openTab, .moveToUser: focus
		default: action.isHostOperation && focus
		}
	}
}

// MARK: - Commands

private struct BackgroundObservationID: Hashable {
	private let tabID: BrowserCore.Tab.ID

	fileprivate init(_ tabID: BrowserCore.Tab.ID) {
		self.tabID = tabID
	}
}

private struct UserObservationID: Hashable {
	private let tabID: BrowserCore.Tab.ID

	fileprivate init(_ tabID: BrowserCore.Tab.ID) {
		self.tabID = tabID
	}
}

private struct AgentPreviewID: Hashable {
	private let windowID: UUID

	fileprivate init(_ windowID: UUID) {
		self.windowID = windowID
	}
}

extension BrowserAutomation {
	/// How often a previewed background tab is pictured again.
	internal static let agentPreviewInterval: Duration = .seconds(2)

	/// `openTab` with target `background`: a page in the client's background space in the
	/// target's profile, at the command's viewport or a laptop's, never shown (DEV-867).
	internal func openBackgroundTab(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		guard
			let pending = state.automation.pending[id],
			let client = state.automationClient(for: pending.request),
			let profileID = state.backgroundProfile(for: command, client: client),
			let url = command.url
		else { return finish(id, result: .failure(.invalidRequest), state: &state) }

		if let failure = state.backgroundLimitFailure(clientID: client.id, profileID: profileID) {
			return finish(id, result: .failure(failure), state: &state)
		}

		let tab = BrowserCore.Tab(
			id: .init(rawValue: uuid()),
			profileID: profileID,
			restoration: .init(title: url.host() ?? "", url: url),
			automationClientID: client.id
		)
		let viewport = command.viewport ?? AgentSpace.defaultViewport
		return .run { [engine, control, browserCapture] send in
			do {
				try await engine.prepareProfile(profileID)
				try Task.checkCancellation()
				try await engine.openAuthorized(tab) { control.authorize(id) }
				try Task.checkCancellation()

				// An engine without viewports still keeps the page with no window.
				if await browserCapture.viewportIsAvailable() {
					try await Self.applyViewport(viewport, to: tab.id, capture: browserCapture, send: send)
				}
				await send(.automation(.event(.backgroundOpened(id, tab))))
			} catch {
				await engine.close(tab.id)
				let failure = error as? AutomationFailure ?? (error is CancellationError ? .cancelled : .engineFailed)
				await send(.automation(.event(.finished(id, .failure(failure)))))
			}
		}
		.cancellable(id: id)
	}

	/// The page `openBackgroundTab` opened joins the client's space, made for it if it's the
	/// first.
	internal func backgroundOpened(
		_ id: UUID,
		tab: BrowserCore.Tab,
		state: inout State
	) -> Effect<Action> {
		let close: Effect<Action> = .run { [engine] _ in await engine.close(tab.id) }
		guard
			let pending = state.automation.pending[id],
			case let .command(command) = pending.request.operation,
			let client = state.automationClient(for: pending.request)
		else {
			state.automation.viewports[tab.id] = nil
			return close
		}
		if let failure = state.automationValidation(pending, snapshots: pending.snapshots, now: now) {
			state.automation.viewports[tab.id] = nil
			return .merge(close, finish(id, result: .failure(failure), state: &state))
		}

		if let spaceID = state.agentSpace(clientID: client.id, profileID: tab.profileID)?.id {
			state.automation.agentSpaces[id: spaceID]?.tabs.append(tab)
		} else {
			state.automation.agentSpaces.append(.init(
				id: .init(rawValue: uuid()),
				clientID: client.id,
				profileID: tab.profileID,
				name: client.name,
				tabs: [tab]
			))
		}
		let result = AutomationCommandResult(
			operationID: command.operationID,
			status: .acceptedLoading,
			targetID: tab.id.rawValue,
			viewport: state.automation.viewports[tab.id]
		)
		return .merge(
			observeBackground(tab.id),
			finish(id, result: .command(result), state: &state)
		)
	}

	/// A background tab's page follows into the tab's title and address, and nowhere else: no
	/// history, no window (DEV-867).
	private func observeBackground(_ tabID: BrowserCore.Tab.ID) -> Effect<Action> {
		.run { [engine] send in
			for await navigation in await engine.events(tabID) {
				await send(.automation(.event(.backgroundNavigated(tabID, navigation))))
			}
		}
		.cancellable(id: BackgroundObservationID(tabID), cancelInFlight: true)
	}

	/// `closeTab` on a background tab: the page ends and the tab leaves the client's space.
	internal func closeBackgroundTab(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let tabID = BrowserCore.Tab.ID(rawValue: command.targetID)
		let closed = state.removeBackgroundTabs([tabID])
		state.automation.backgroundCloses.append(id)
		if state.automation.backgroundCloses.count > 64 { state.automation.backgroundCloses.removeFirst() }
		let result = AutomationCommandResult(operationID: command.operationID, status: .committed)
		return .merge(closed, finish(id, result: .command(result), state: &state))
	}

	/// `keepBackground`, once the person allowed it: the space outlives the client's
	/// connection, until the person stops the agent or the app quits.
	internal func keepBackground(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let spaceID = Space.ID(rawValue: command.targetID)
		guard state.automation.agentSpaces[id: spaceID] != nil
		else { return finish(id, result: .failure(.staleTarget), state: &state) }

		state.automation.agentSpaces[id: spaceID]?.keepsAfterDisconnect = true
		let result = AutomationCommandResult(operationID: command.operationID, status: .committed, targetID: command.targetID)
		return finish(id, result: .command(result), state: &state)
	}

	/// `moveToUser`: the agent hands a background tab to the person, into the space it names
	/// or the one the person has open in the tab's profile.
	internal func moveToUser(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let tabID = BrowserCore.Tab.ID(rawValue: command.targetID)
		guard let pending = state.automation.pending[id] else { return .none }
		let destination = command.destinationID.map(Space.ID.init(rawValue:))
		let moved = takeOver(tabID, into: destination, windowID: nil, requestID: id, state: &state)
		guard let moved else { return finish(id, result: .failure(.staleTarget), state: &state) }

		// The agent opened it: until the person picks or keeps it, it's the agent's (DEV-1022).
		state.recordAgentTab(tabID, clientID: pending.request.clientID, sessionID: pending.request.sessionID)
		var effects = [moved]
		if command.focus, let tab = state.workspace.tabs[id: tabID] {
			effects.append(OrdinaryTabPresentation().focus(tab, state: &state))
		}
		let result = AutomationCommandResult(operationID: command.operationID, status: .committed, targetID: command.targetID)
		effects.append(finish(id, result: .command(result), state: &state))
		return .merge(effects)
	}

	/// Moves a background tab into one of the person's spaces: from `moveToUser`, or Take Over
	/// in a window's Agents list. Its viewport ends and the page joins the person's history from
	/// here on. Nil when the tab or a space for it is gone.
	internal func takeOver(
		_ tabID: BrowserCore.Tab.ID,
		into destination: Space.ID?,
		windowID: UUID?,
		requestID: UUID?,
		state: inout State
	) -> Effect<Action>? {
		guard
			let agentSpace = state.agentSpace(containing: tabID),
			let tab = agentSpace.tabs[id: tabID],
			let spaceID = destination ?? state.takeOverSpace(for: tab, windowID: windowID)
		else { return nil }

		var organization = state.workspace
		do {
			try organization.update { candidate in
				guard let index = candidate.spaces.index(id: spaceID), candidate.spaces[index].profileID == tab.profileID
				else { throw AutomationFailure.staleTarget }

				var kept = tab
				kept.automationClientID = requestID == nil ? nil : tab.automationClientID
				candidate.tabs.append(kept)
				candidate.spaces[index].unpinnedTabs.append(tab.id)
			}
		} catch {
			return nil
		}
		state.automation.agentSpaces[id: agentSpace.id]?.tabs.remove(id: tabID)
		let hadViewport = state.automation.viewports.removeValue(forKey: tabID) != nil
		let committed = commit(organization, for: requestID, state: &state)

		// A window that keeps its own tabs keeps this one where the person took it over.
		if let windowID { state.giveOpenTabs([tabID], to: windowID) }
		let observed: Effect<Action> = .run { [engine] send in
			for await navigation in await engine.events(tabID) {
				await send(.main(.viewer(.item(.delegate(.navigation(tabID, navigation))))))
			}
		}
		.cancellable(id: UserObservationID(tabID), cancelInFlight: true)
		let viewportEnded: Effect<Action> = hadViewport
		? .run { [browserCapture] _ in _ = try? await browserCapture.setViewport(tabID, nil) }
		: .none
		return .merge(.cancel(id: BackgroundObservationID(tabID)), committed, observed, viewportEnded)
	}

	/// `sendToBackground`, once the person allowed it: their open tab leaves their spaces and
	/// windows for the client's background space, where it renders at a laptop's viewport.
	internal func sendToBackground(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let tabID = BrowserCore.Tab.ID(rawValue: command.targetID)
		guard
			let pending = state.automation.pending[id],
			let client = state.automationClient(for: pending.request),
			var tab = state.workspace.tabs[id: tabID]
		else { return finish(id, result: .failure(.staleTarget), state: &state) }

		var organization = state.workspace
		do {
			try organization.update { candidate in
				for index in candidate.spaces.indices {
					candidate.spaces[index].unpinnedTabs.removeAll { $0 == tabID }
					if candidate.spaces[index].selectedTabID == tabID { candidate.spaces[index].selectedTabID = nil }
				}
				candidate.tabs.remove(id: tabID)
			}
		} catch {
			return finish(id, result: .failure(.staleTarget), state: &state)
		}
		let committed = commit(organization, for: id, state: &state)
		state.automation.agentTabs[tabID] = nil

		tab.automationClientID = client.id
		if let spaceID = state.agentSpace(clientID: client.id, profileID: tab.profileID)?.id {
			state.automation.agentSpaces[id: spaceID]?.tabs.append(tab)
		} else {
			state.automation.agentSpaces.append(.init(
				id: .init(rawValue: uuid()),
				clientID: client.id,
				profileID: tab.profileID,
				name: client.name,
				tabs: [tab]
			))
		}

		// The page gets its viewport once no window shows it; a window may take a moment to let go.
		let viewport: Effect<Action> = .run { [browserCapture] send in
			guard await browserCapture.viewportIsAvailable() else { return }
			for delay in [0, 250, 500, 1000] {
				if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
				do {
					try await Self.applyViewport(AgentSpace.defaultViewport, to: tabID, capture: browserCapture, send: send)
					return
				} catch AutomationFailure.notInteractable {
					continue
				}
			}
		}
		let result = AutomationCommandResult(operationID: command.operationID, status: .committed, targetID: command.targetID)
		return .merge(
			committed,
			.cancel(id: UserObservationID(tabID)),
			observeBackground(tabID),
			viewport,
			finish(id, result: .command(result), state: &state)
		)
	}

	/// Closes background tabs: Stop, a closed connection, a removed client.
	internal func closeAgentSpaces(
		of clientID: UUID,
		keepingKept: Bool,
		state: inout State
	) -> Effect<Action> {
		let spaces = state.automation.agentSpaces.filter { $0.clientID == clientID && !(keepingKept && $0.keepsAfterDisconnect) }
		guard !spaces.isEmpty else { return .none }
		let closed = state.removeBackgroundTabs(Set(spaces.flatMap(\.tabs.ids)))
		for space in spaces { state.automation.agentSpaces.remove(id: space.id) }
		return closed
	}

	/// The background parts of the reducer: their events, the Agents list's actions and what
	/// ends a client's spaces.
	internal var backgroundAgents: some ReducerOf<Self> {
		CombineReducers {
			Pullback(\.automation.event.backgroundOpened) { state, value in
				backgroundOpened(value.0, tab: value.1, state: &state)
			}

			Pullback(\.automation.event.backgroundNavigated) { state, value in
				let (tabID, navigation) = value
				guard let space = state.agentSpace(containing: tabID) else { return .cancel(id: BackgroundObservationID(tabID)) }

				var tab = space.tabs[id: tabID]
				if let url = navigation.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
					tab?.restoration.url = url
				}
				if !navigation.title.isEmpty { tab?.restoration.title = navigation.title }
				if let tab, tab != space.tabs[id: tabID] {
					state.automation.agentSpaces[id: space.id]?.tabs[id: tabID] = tab
				}
				return .none
			}

			Pullback(\.automation.event.peekFrame) { state, value in
				let (windowID, tabID, image) = value
				guard state.automation.agentPeeks[windowID] == tabID else { return .none }
				state.setAgentPreview(.init(tabID: tabID, image: image), in: windowID)
				return .none
			}

			WindowDelegate(\.agents) { state, windowID, action in
				switch action {
				case let .preview(tabID):
					guard let tabID, state.isBackgroundTab(tabID) else {
						state.automation.agentPeeks[windowID] = nil
						state.setAgentPreview(nil, in: windowID)
						return .cancel(id: AgentPreviewID(windowID))
					}
					state.automation.agentPeeks[windowID] = tabID
					state.setAgentPreview(.init(tabID: tabID), in: windowID)
					return preview(tabID, in: windowID)

				case let .takeOver(tabID):
					guard let moved = takeOver(tabID, into: nil, windowID: windowID, requestID: nil, state: &state)
					else { return .none }

					state.automation.agentPeeks = state.automation.agentPeeks.filter { $0.value != tabID }
					state.setAgentPreview(nil, in: windowID)
					guard let tab = state.workspace.tabs[id: tabID] else { return moved }
					return .merge(moved, OrdinaryTabPresentation().focus(tab, state: &state))

				case let .stop(clientID):
					let closed = closeAgentSpaces(of: clientID, keepingKept: false, state: &state)
					return .merge(closed, .send(.automation(.ui(.stopClient(clientID)))))
				}
			}

			// Under critical memory pressure, background tabs nobody is acting on unload before
			// any of the person's: their agent loads them again when it needs them.
			Pullback(\.tabLifecycle.event.memoryPressureChanged) { state, level in
				guard level == .critical else { return .none }
				let idle = state.backgroundTabIDs.subtracting(state.tabsInAgentUse)
				guard !idle.isEmpty else { return .none }
				for id in idle { state.automation.viewports[id] = nil }
				return .run { @MainActor [engine] _ in
					for id in idle { _ = engine.unloadTab(id, .memoryPressure) }
				}
			}

			Reduce { state, _ in
				state.publish(sidebarAgents: state.sidebarAgents)
				return .none
			}
		}
	}

	/// Pictures a background tab every `agentPreviewInterval` while a window previews it.
	private func preview(
		_ tabID: BrowserCore.Tab.ID,
		in windowID: UUID
	) -> Effect<Action> {
		.run { @MainActor [engine, browserCapture, clock] send in
			while !Task.isCancelled {
				var image: Data?
				if let snapshot = engine.snapshot(tabID), !snapshot.navigation.isUnloaded {
					let request = PageCaptureRequest(
						tabID: tabID,
						revision: snapshot.revision,
						limits: .init(maximumEncodedBytes: 8 * 1024 * 1024),
						mode: .viewport,
						documentRevision: snapshot.documentRevision,
						ordinaryProfileID: nil,
						offscreen: true
					)
					image = try? await browserCapture.captureAuthorized(request) { true }.image.png
				}
				send(.automation(.event(.peekFrame(windowID, tabID, image))))
				try await clock.sleep(for: Self.agentPreviewInterval)
			}
		}
		.cancellable(id: AgentPreviewID(windowID), cancelInFlight: true)
	}
}

extension AppFeature.State {
	/// Takes background tabs out of their spaces and ends their pages, viewports and previews.
	internal mutating func removeBackgroundTabs(_ ids: Set<BrowserCore.Tab.ID>) -> Effect<AppFeature.Action> {
		guard !ids.isEmpty else { return .none }
		for index in automation.agentSpaces.indices {
			automation.agentSpaces[index].tabs.removeAll { ids.contains($0.id) }
		}
		for id in ids {
			automation.viewports[id] = nil
			automation.presence[id] = nil
		}
		let cancels = ids.map { Effect<AppFeature.Action>.cancel(id: BackgroundObservationID($0)) }
		@Dependency(\.browserEngine)
		var engine
		return .merge(cancels + [.run { @MainActor [engine] _ in for id in ids { engine.close(id) } }])
	}
}
