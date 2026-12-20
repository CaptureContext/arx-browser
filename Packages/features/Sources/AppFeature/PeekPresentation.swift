import AppUI
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import Foundation
import LittleArxFeature
import MainFeature
import PeekFeature
import _ComposableArchitecture

/// Peek: opening a link or tab in a Peek over its window, closing it and promoting it to a tab.
/// An action group on the app's state (`CombineReducers(filter:)`).
@CasePathable
public enum PeekPresentationAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	case resetPeekPresentation(UUID, tabID: BrowserCore.Tab.ID, generation: Int)

	case finishResetPeekPresentation(UUID, tabID: BrowserCore.Tab.ID, generation: Int)

	/// Shows a page's new tab, the engine's own page with its opener, in a Peek over `source`
	/// (DEV-1312).
	case peekNewContents(BrowserCore.Tab, PeekFeature.Source, origin: CGPoint?)

	/// A Peek that handed its page to its tab goes, once the tab has the page (29 Nov 2026).
	case finishHandOver(UUID)

	/// A closed Peek's card has gone, or something can't wait for it to: its tab is freed now
	/// (DEV-1509).
	case finishDismissal(UUID)

	@CasePathable
	public enum UI: Sendable {
		case peekURL(URL, sourceWindowID: UUID, sourcePaneID: UUID)

		case peekURLFromSource(URL, PeekFeature.Source, origin: CGPoint? = nil)

		/// A link opened as a Peek from the page of the Peek in front (DEV-1534): a Peek over it.
		case peekURLOverPeek(URL, peekID: UUID, origin: CGPoint?)

		/// How many Peeks the window's pane has room for over one another, as its Peek host
		/// measures it (DEV-1534).

		case peekTab(BrowserCore.Tab.ID, sourceWindowID: UUID, sourcePaneID: UUID)

		case dismissPeek(windowID: UUID)

		case promotePeek(windowID: UUID, destination: PeekDestination)
	}

	@CasePathable
	public enum Event: Sendable {
		case peekPromotionFailed(UUID, String, automationRequestID: UUID? = nil)

		case peekPromotionReady(UUID, PeekDestination, automationRequestID: UUID? = nil)

		case peekReleased(UUID, automationRequestID: UUID? = nil)
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}

/// Owns page transfers; a Peek never becomes a second organization or renderer owner.
@Reducer
internal struct PeekPresentation {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.browserEngine)
	private var engine

	@Dependency(\.browserSurface)
	private var surface

	@Dependency(\.date.now)
	private var now

	@Dependency(\.continuousClock)
	private var clock

	@Dependency(\.uuid)
	private var uuid

	/// Asks a Little Arx window that hosts a closing Peek to close, in the same action. Built on
	/// its first use, once for this instance.
	private let littleArx = LittleArxFeature().cached()

	internal init() {}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.peekPresentation) {
			Pullback(\.peekPresentation.resetPeekPresentation) { state, value in
				let (id, tabID, generation) = value
				guard
					let peek = state.peeks[id: id],
					!peek.isTemporary,
					peek.tab.id == tabID,
					peek.viewer.generation == generation,
					peek.phase == .idle
				else { return .none }
				return .run { @MainActor [engine] send in
					guard engine.snapshot(tabID) == nil else { return }
					send(.peekPresentation(.finishResetPeekPresentation(id, tabID: tabID, generation: generation)))
				}
			}

			Pullback(\.peekPresentation.finishResetPeekPresentation) { state, value in
				let (id, tabID, generation) = value
				guard
					let peek = state.peeks[id: id],
					!peek.isTemporary,
					peek.tab.id == tabID,
					peek.viewer.generation == generation,
					peek.phase == .idle
				else { return .none }
				return .merge(.cancel(id: PeekPromotionID(id: id)), release(id, transition: .dismiss, state: &state))
			}

			Pullback(\.peekPresentation.ui.peekURL) { state, value in
				let (url, windowID, paneID) = value
				guard
					let source = state.peekSource(windowID: windowID, paneID: paneID),
					PeekFeature.previewURL(url.absoluteString) != nil
				else { return .none }

				return request(.init(source: source, content: .url(url)), state: &state)
			}

			Pullback(\.peekPresentation.ui.peekURLFromSource) { state, value in
				let (url, source, origin) = value
				guard
					state.peekSourceIsAvailable(source),
					PeekFeature.previewURL(url.absoluteString) != nil
				else { return .none }

				return request(.init(source: source, content: .url(url), origin: origin), state: &state)
			}

			Pullback(\.peekPresentation.ui.peekURLOverPeek) { state, value in
				let (url, peekID, origin) = value
				guard
					let parent = state.peeks[id: peekID],
					state.canOpenPeek(over: parent),
					PeekFeature.previewURL(url.absoluteString) != nil
				else { return .none }

				return request(.init(source: parent.source, content: .url(url), origin: origin, parentID: parent.id), state: &state)
			}

			Pullback(\.peekPresentation.peekNewContents) { state, value in
				let (tab, source, origin) = value
				guard
					state.peekSourceIsAvailable(source),
					tab.profileID == source.profileID,
					!state.containsTab(tab.id),
					PeekFeature.previewURL(tab.restoration.url.absoluteString) != nil
				else { return .none }

				return request(.init(source: source, content: .newContents(tab), origin: origin), state: &state)
			}

			Pullback(\.peekPresentation.finishHandOver) { state, id in
				guard let peek = state.peeks[id: id], peek.isYielding
				else { return .none }

				state.peeks.remove(id: id)
				state.releaseLittlePeek(peek)
				state.peekReplacements[id] = nil
				return .cancel(id: PeekHandOverID(id: id))
			}

			Pullback(\.peekPresentation.finishDismissal) { state, id in
				guard let peek = state.peeks[id: id], peek.phase == .dismissing
				else { return .none }

				let transition = state.peekReplacements.removeValue(forKey: id).map(PeekTransition.replace) ?? .dismiss
				return .merge(.cancel(id: PeekDismissalID(id: id)), release(id, transition: transition, state: &state))
			}

			Pullback(\.peekPresentation.ui.peekTab) { state, value in
				let (tabID, windowID, paneID) = value
				guard let source = state.peekSource(windowID: windowID, paneID: paneID)
				else { return .none }
				return request(.init(source: source, content: .tab(tabID)), state: &state)
			}

			Pullback(\.peekPresentation.ui.dismissPeek) { state, windowID in
				guard let peek = state.frontPeek(in: windowID)
				else { return .none }
				return .send(.peeks(.element(id: peek.id, action: .ui(.close))))
			}

			Pullback(\.peekPresentation.ui.promotePeek) { state, value in
				guard let peek = state.frontPeek(in: value.0)
				else { return .none }
				return .send(.peeks(.element(id: peek.id, action: .ui(.promote(value.1)))))
			}

			Pullback(\.peekPresentation.event.peekPromotionFailed) { state, value in
				let (id, message, requestID) = value
				guard state.automationHostCallbackIsCurrent(id, requestID: requestID)
				else { return .none }
				state.failAutomationHostTransition(id, requestID: requestID, failure: .engineFailed)
				return .send(.peeks(.element(id: id, action: .event(.promotionFailed(message)))))
			}

			Pullback(\.peekPresentation.event.peekPromotionReady) { state, value in
				let (id, destination, requestID) = value
				guard state.automationHostCallbackIsCurrent(id, requestID: requestID)
				else { return .none }
				guard let peek = state.peeks[id: id], peek.phase == .promoting
				else { return .none }

				// A card growing to the tab's page hands it over once it's there (29 Nov 2026).
				if peek.handsOver, !peek.isExpanded, requestID == nil {
					state.peeks[id: id]?.isPromotionReady = true
					return .none
				}
				if state.automation.hostTransitions[id] != nil {
					let snapshotIDs = state.automationSnapshotTabIDs
					let snapshots = MainActor.assumeIsolated { [engine] in
						Dictionary(uniqueKeysWithValues: snapshotIDs.compactMap { id in engine.snapshot(id).map { (id, $0) } })
					}
					guard state.automationAllowsHostTransition(id, requestID: requestID, snapshots: snapshots, now: now)
					else { return failure(id, state: &state) }
				}
				guard state.peekSourceIsAvailable(peek.source)
				else { return failure(id, state: &state) }
				return release(id, transition: .promote(destination), state: &state)
			}

			Pullback(\.peekPresentation.event.peekReleased) { state, value in
				let (id, requestID) = value
				if case .promote = state.peekTransitions[id] {
					guard state.automationHostCallbackIsCurrent(id, requestID: requestID)
					else { return .none }
				}
				guard
					let peek = state.peeks[id: id],
					let transition = state.peekTransitions.removeValue(forKey: id)
				else { return .none }

				if case let .promote(destination) = transition {
					if state.automation.hostTransitions[id] != nil {
						let snapshotIDs = state.automationSnapshotTabIDs
						let snapshots = MainActor.assumeIsolated { [engine] in
							Dictionary(uniqueKeysWithValues: snapshotIDs.compactMap { id in engine.snapshot(id).map { (id, $0) } })
						}
						guard state.automationAllowsHostTransition(id, requestID: requestID, snapshots: snapshots, now: now)
						else { return failure(id, state: &state) }
					}
					return completePromotion(peek, destination: destination, requestID: requestID, state: &state)
				}

				state.peeks.remove(id: id)
				state.releaseLittlePeek(peek)
				state.peekReplacements[id] = nil

				// A parked Peek that ended wasn't in front: nothing waited on it, and the
				// window's focus stays where it is (DEV-1426).
				if peek.isHidden { return .none }

				let closedHost = state.closingPeekHosts.remove(peek.source.windowID) != nil
				if closedHost { return closeHost(peek.source, state: &state) }
				if case let .replace(request) = transition { return start(request, state: &state) }

				// Back to the Peek below it, if it's still there (DEV-1534).
				if let parent = peek.parentID.flatMap({ state.peeks[id: $0] }), parent.phase == .idle {
					state.focusedWindowID = parent.source.windowID
					return .run { [surface, tabID = parent.tab.id] _ in await surface.focus(tabID) }
				}
				return restoreFocus(peek.source, state: &state)
			}
		}

		Pullback(\.peeks) { state, action in
			guard
				case let .element(id, action) = action,
				let peek = state.peeks[id: id]
			else { return .none }

			switch action {
			case .delegate(.close):
				// The Peeks over it close with it (DEV-1534).
				let above: [Effect<Action>] = state.peeks
					.filter { $0.parentID == id && $0.phase == .idle }
					.map { .send(.peeks(.element(id: $0.id, action: .ui(.close)))) }
				if state.dismissesInPlace(peek) { return .merge(above + [dismiss(id, state: &state)]) }
				let transition = state.peekReplacements.removeValue(forKey: id).map(PeekTransition.replace) ?? .dismiss
				return .merge(above + [release(id, transition: transition, state: &state)])

			case let .delegate(.replace(url)):
				let next = PeekRequest(source: peek.source, content: .url(url))
				guard state.peekSourceIsValid(next.source)
				else { return failure(id, state: &state) }
				return release(id, transition: .replace(next), state: &state)

			case let .delegate(.promote(destination)):
				guard
					state.peekSourceIsAvailable(peek.source),
					peek.isTemporary || destination == .tab || peek.canMoveTabToLittleArx
				else { return failure(id, state: &state) }
				let requestID = state.automation.hostTransitions[id]
				return .run { [engine, tab = peek.tab] send in
					do {
						try await engine.open(tab)
						try Task.checkCancellation()
						await send(.peekPresentation(.event(.peekPromotionReady(id, destination, automationRequestID: requestID))))
					} catch is CancellationError {
						return
					} catch {
						guard !Task.isCancelled else { return }
						await send(.peekPresentation(.event(.peekPromotionFailed(id, String.localized(.appUI.peek.promotionFailed), automationRequestID: requestID))))
					}
				}
				.cancellable(id: PeekPromotionID(id: id))

			case let .delegate(.navigation(tabID, navigation)):
				return .send(.main(.viewer(.item(.delegate(.navigation(tabID, navigation))))))

			case .delegate(.expanded):
				guard peek.isPromotionReady else { return .none }
				return .send(.peekPresentation(.event(.peekPromotionReady(id, .tab))))

			case .delegate(.handedOver):
				return .send(.peekPresentation(.finishHandOver(id)))

			case let .delegate(.developerHeader(action)):
				return state.peekDeveloperHeader(action, peekID: id)

			case .event(.closeDecision(false)):
				state.peekReplacements[id] = nil
				state.closingPeekHosts.remove(peek.source.windowID)
				return .none

			default: return .none
			}
		}

		// Child reducers have already applied changes. A Peek never moves to another tab, space
		// or profile: one whose source is out of sight is parked, and one whose source is gone ends.
		Pullback(\.main) { state, action in
			reconcile(state: &state, closedPane: Self.closedPane(action).map { (state.main.id, $0) })
		}
		Pullback(\.windows) { state, action in
			guard case let .element(id, action) = action else { return reconcile(state: &state) }
			return reconcile(state: &state, closedPane: Self.closedPane(action).map { (id, $0) })
		}

		// A closed window takes its parked Peeks with it. Its own actions have stopped by then, and
		// the Peek in front was closed before the window was.
		Pullback(\.event.additionalWindowClosed) { state, _ in reconcile(state: &state) }
		Pullback(\.littleWindows) { state, action in
			if case let .element(id, .delegate(.closePeekHost(peekID))) = action {
				guard state.peeks[id: peekID]?.source.windowID == id
				else { return reconcile(state: &state) }

				return state.requestPeekHostClose(id) ?? .none
			}

			return reconcile(state: &state)
		}

		// Which Peeks have another over them (DEV-1534), once everything above has run.
		Reduce { state, _ in
			state.restackPeeks()
			return .none
		}
	}

	private func request(
		_ request: PeekRequest,
		state: inout State
	) -> Effect<Action> {
		guard !state.checkingQuit, !state.shouldQuit else { return .none }

		if case let .tab(tabID) = request.content {
			guard state.workspace.tabs[id: tabID]?.profileID == request.source.profileID
			else { return .none }

			let hosts = (state.windowIsOpen ? [state.main] : []) + Array(state.windows)
			let owner = hosts.first {
				$0.id != request.source.windowID
				&& $0.viewer.panes.contains { $0.item.tab?.id == tabID }
			}
			let pane = owner?.viewer.panes.first { $0.item.tab?.id == tabID }

			if let owner, let pane {
				state.focusedWindowID = owner.id
				if let preview = state.frontPeek(in: owner.id) {
					return .run { [surface, id = preview.tab.id] _ in await surface.focus(id) }
				}

				return .concatenate(
					hostAction(.viewer(.ui(.focus(pane.id))), id: owner.id, state: state),
					.run { [surface] _ in await surface.focus(tabID) }
				)
			}

			if let owner = state.peeks.first(where: { $0.tab.id == tabID && $0.source.windowID != request.source.windowID }) {
				state.focusedWindowID = owner.source.windowID
				return .run { [surface] _ in await surface.focus(tabID) }
			}
		}

		var request = request
		let front = state.frontPeek(over: request.source)

		// Over the Peek in front, a level up (DEV-1534); over one closing above it, in its place.
		if let parentID = request.parentID {
			if front?.id == parentID { return start(request, state: &state) }
			guard front?.parentID == parentID else { return .none }
		}

		if let previous = front {
			// It takes the place of the Peek it replaces, at its level (DEV-1534).
			request.parentID = previous.parentID

			// One closing over the window goes at once, and the new one opens after it, as after
			// a Peek it replaces (DEV-1509).
			if previous.phase == .dismissing {
				state.peekReplacements[previous.id] = request
				return .send(.peekPresentation(.finishDismissal(previous.id)))
			}
			guard previous.phase == .idle else { return .none }
			if case let .tab(id) = request.content, previous.tab.id == id { return .none }
			state.peekReplacements[previous.id] = request
			return .send(.peeks(.element(id: previous.id, action: .ui(.close))))
		}

		return start(request, state: &state)
	}

	private func start(
		_ request: PeekRequest,
		state: inout State
	) -> Effect<Action> {
		guard state.peekSourceIsValid(request.source) else { return .none }

		// Over the page, nothing else is in front; over a Peek, that Peek is (DEV-1534).
		let front = state.frontPeek(over: request.source)
		let parent: PeekFeature.State?
		if let parentID = request.parentID {
			guard let over = front, over.id == parentID, state.canOpenPeek(over: over) else { return .none }
			parent = over
		} else {
			guard front == nil else { return .none }
			parent = nil
		}

		let tab: BrowserCore.Tab
		let isTemporary: Bool

		switch request.content {
		case let .url(url):
			guard PeekFeature.previewURL(url.absoluteString) != nil else { return .none }
			tab = .init(
				id: .init(rawValue: uuid()),
				profileID: request.source.profileID,
				restoration: .init(title: url.host() ?? "", url: url)
			)
			isTemporary = true

		case let .tab(id):
			guard let existing = state.workspace.tabs.first(where: { $0.id == id && $0.profileID == request.source.profileID })
			else { return .none }

			tab = existing
			isTemporary = false

		case let .newContents(page):
			// Shown as the engine made it, never loaded again from its URL. A Peek that had to
			// close first gave Chromium time to drop the page; showing it then loads the URL.
			guard
				page.profileID == request.source.profileID,
				!state.containsTab(page.id)
			else { return .none }

			tab = page
			isTemporary = true
		}

		let id = uuid()
		var peek = PeekFeature.State(
			id: id,
			source: parent?.source ?? request.source,
			tab: tab,
			isTemporary: isTemporary,
			origin: request.origin,
			parent: parent.map { ($0.id, $0.stackID, $0.depth) }
		)
		peek.canMoveTabToLittleArx = !isTemporary
		&& request.source.host == .window
		&& state.window(request.source.windowID)?.tabTearingOff(tab.id) != nil
		state.peeks.append(peek)
		state.focusedWindowID = request.source.windowID
		if case .littleArx = request.source.host {
			state.littleWindows[id: request.source.windowID]?.peekID = id
		}

		return .concatenate(
			.run { [surface] _ in await surface.release(tab.id) },
			.send(.peeks(.element(id: id, action: .ui(.task))))
		).cancellable(id: PeekHandoffID(id: id))
	}

	/// Closes a Peek's card where it is, its page still in it, and frees its tab once the card has
	/// gone (DEV-1509): freed first, the page left the card as it animated out. The wait is the
	/// card's close on the clock, not the view's animation, so it ends however the animation
	/// does; a window closing, another Peek opening or the Peek's tab going out of sight ends it
	/// at once (`finishDismissal`).
	private func dismiss(
		_ id: UUID,
		state: inout State
	) -> Effect<Action> {
		state.peeks[id: id]?.phase = .dismissing
		state.peeks[id: id]?.isDismissed = true
		return .run { [clock] send in
			try await clock.sleep(for: BrowserPeekMotion.dismissalHold)
			await send(.peekPresentation(.finishDismissal(id)))
		}
		.cancellable(id: PeekDismissalID(id: id), cancelInFlight: true)
	}

	private func release(
		_ id: UUID,
		transition: PeekTransition,
		state: inout State
	) -> Effect<Action> {
		guard let peek = state.peeks[id: id], peek.phase != .releasing
		else { return .none }
		state.peeks[id: id]?.phase = .releasing
		state.peekTransitions[id] = transition
		let closesTemporary: Bool
		if case .promote = transition { closesTemporary = false } else { closesTemporary = peek.isTemporary }

		// A page handed to its tab where it is stays in the card, drawing, until the tab takes it:
		// out of the window, Chromium would show nothing until it drew again.
		let keepsPage: Bool = if case .promote(.tab) = transition { peek.handsOver } else { false }
		let requestID = state.automation.hostTransitions[id]
		return .concatenate(
			.send(.peeks(.element(id: id, action: .viewer(.suspend)))),
			.run { [engine, surface, tabID = peek.tab.id] send in
				if !keepsPage { await surface.release(tabID) }
				if closesTemporary { await engine.close(tabID) }
				guard !Task.isCancelled else { return }
				await send(.peekPresentation(.event(.peekReleased(id, automationRequestID: requestID))))
			}
		).cancellable(id: PeekHandoffID(id: id))
	}

	private func completePromotion(
		_ peek: PeekFeature.State,
		destination: PeekDestination,
		requestID: UUID?,
		state: inout State
	) -> Effect<Action> {
		guard state.peekSourceIsAvailable(peek.source)
		else { return failure(peek.id, state: &state) }

		let borrowedSessionIsMissing = !peek.isTemporary
		&& state.workspace.tabs[id: peek.tab.id]?.profileID != peek.source.profileID

		if borrowedSessionIsMissing {
			return failure(peek.id, state: &state)
		}

		// The Peek of one of the window's open tabs moves that tab into Little Arx, as dragging it
		// out of the window does: the Peek goes first, since a tab a Peek shows can't leave.
		if destination == .littleArx, !peek.isTemporary {
			let windowID = peek.source.windowID
			guard peek.canMoveTabToLittleArx, state.window(windowID)?.tabTearingOff(peek.tab.id) != nil
			else { return failure(peek.id, state: &state) }
			state.peeks.remove(id: peek.id)
			state.releaseLittlePeek(peek)
			state.peekReplacements[peek.id] = nil
			state.completeAutomationHostTransition(peek.id, requestID: requestID)
			return state.send(.transfer(.tearOff(peek.tab.id, nil)), to: windowID)
		}

		if destination == .littleArx {
			guard peek.isTemporary else { return failure(peek.id, state: &state) }
			let id = uuid()
			state.littleWindows.append(.init(
				id: id,
				spaceID: peek.source.spaceID,
				tab: peek.tab,
				bangs: state.settings.bangs,
				captureAvailable: state.captureAvailable,
				downloadsAvailable: state.downloadsReady,
				mediaAvailable: state.media.isAvailable
			))
			state.peeks.remove(id: peek.id)
			state.releaseLittlePeek(peek)
			state.focusedWindowID = id
			state.completeAutomationHostTransition(peek.id, requestID: requestID)
			return .none
		}

		if case .littleArx = peek.source.host {
			guard
				!state.checkingQuit,
				!state.shouldQuit,
				!state.main.isClosing,
				!state.main.transferInProgress,
				!state.main.archive.isWorking,
				state.main.pendingFolderDeletion == nil,
				state.main.pendingTabCloses.isEmpty,
				!state.showsPeek(in: state.main.id)
			else { return failure(peek.id, state: &state) }
		}

		var organization = state.workspace

		if peek.isTemporary {
			// Directly after the tab the Peek was over, or first among the open tabs over a
			// bookmark (DEV-1325).
			do {
				try organization.update {
					guard let index = $0.spaces.firstIndex(where: {
						$0.id == peek.source.spaceID && $0.profileID == peek.tab.profileID
					})
					else { throw TabArchiveError.missingDestination }

					$0.tabs.append(peek.tab)
					$0.placeOpenedTab(peek.tab.id, inSpaceAt: index, opener: peek.source.tabID)
				}
			} catch {
				return failure(peek.id, state: &state)
			}

			// Publish every durable owner before yielding to presentation effects. The tab stays in
			// the window the Peek opened over (DEV-822).
			state.publishAdditiveOrganization(organization, openedIn: peek.source.windowID)
		}

		let host = state.peekHost(peek.source.windowID)
		let paneID = host?.viewer.panes.first(where: { $0.item.tab?.id == peek.tab.id })?.id ?? peek.source.paneID

		// Handed over where it is (29 Nov 2026): the card, at the tab's size, stays over the pane
		// until the pane has the page, and shows nothing of its own meanwhile. A tab another pane
		// already shows takes its page there instead, so the card goes at once.
		let handsOver: Bool = peek.handsOver && peek.source.host == .window && paneID == peek.source.paneID
		if handsOver {
			state.peeks[id: peek.id]?.isYielding = true
		} else {
			state.peeks.remove(id: peek.id)
			state.releaseLittlePeek(peek)
		}
		state.completeAutomationHostTransition(peek.id, requestID: requestID)

		if case .littleArx = peek.source.host {
			return .merge(
				OrdinaryTabPresentation().focus(peek.tab, state: &state),
				peek.isTemporary ? .send(.delegate(.save(organization))) : .none
			)
		}

		state.focusedWindowID = peek.source.windowID
		var effects: [Effect<Action>] = []

		if peek.isTemporary {
			effects.append(.send(.delegate(.save(organization))))
		}

		effects.append(hostAction(.viewer(.ui(.focus(paneID))), id: peek.source.windowID, state: state))
		effects.append(hostAction(.present(peek.tab.id, in: paneID), id: peek.source.windowID, state: state))
		effects.append(.run { [surface, tabID = peek.tab.id] _ in await surface.focus(tabID) })
		guard handsOver else { return .concatenate(effects) }

		// The card goes as the pane takes the page (`pageHandedOver`), or after a moment if the
		// page never moves, as when it closed meanwhile.
		let hold: Effect<Action> = .run { [clock, id = peek.id] send in
			try await clock.sleep(for: PeekHandOverID.longestHold)
			await send(.peekPresentation(.finishHandOver(id)))
		}
		.cancellable(id: PeekHandOverID(id: peek.id), cancelInFlight: true)
		return .merge(.concatenate(effects), hold)
	}

	private func failure(
		_ id: UUID,
		state: inout State
	) -> Effect<Action> {
		guard state.peeks[id: id] != nil else { return .none }
		state.failAutomationHostTransition(id, requestID: state.automation.hostTransitions[id], failure: .staleTarget)
		state.peekTransitions[id] = nil
		state.peeks[id: id]?.phase = .idle
		state.peeks[id: id]?.handsOver = false
		state.peeks[id: id]?.isExpanded = false
		state.peeks[id: id]?.isPromotionReady = false
		state.peeks[id: id]?.error = String.localized(.appUI.peek.originUnavailable)

		// A failed handoff may have suspended observation; resume the same session.
		return .send(.peeks(.element(id: id, action: .ui(.task))))
	}

	private func restoreFocus(
		_ source: PeekFeature.Source,
		state: inout State
	) -> Effect<Action> {
		if case .littleArx = source.host {
			guard state.peekSourceIsValid(source), let tabID = source.tabID
			else { return .none }

			state.focusedWindowID = source.windowID
			return .run { [surface] _ in await surface.focus(tabID) }
		}

		guard let host = state.peekHost(source.windowID) else { return .none }
		state.focusedWindowID = host.id
		let pane = host.viewer.panes[id: source.paneID] ?? host.viewer.panes[id: host.viewer.activePaneID]
		guard let pane else { return .none }
		return .concatenate(
			hostAction(.viewer(.ui(.focus(pane.id))), id: host.id, state: state),
			.run { [surface, tabID = pane.item.tab?.id] _ in if let tabID { await surface.focus(tabID) } }
		)
	}

	/// Where every Peek stands once its hosts have changed (DEV-1426).
	///
	/// A Peek belongs to the tab it was opened over, in that tab's space. While the window shows
	/// that tab, the Peek is in front. When the window goes to another space, or to another tab,
	/// a temporary Peek is parked: `isHidden`, its card gone with the space's page and its page
	/// kept, and it's in front again when its tab is shown again, on whichever pane shows it
	/// then. When its window, its space or its source tab is gone, it ends. A Peek that borrows
	/// an existing tab isn't parked: it ends as before, and the tab is its owner's again.
	///
	/// Closing the pane a Peek is over is different from going elsewhere: the Peek's place is
	/// gone, so the Peek closes, as it always did, and asks its page first. If the page refuses,
	/// the Peek stays as it is and isn't asked again.
	private func reconcile(
		state: inout State,
		closedPane: (windowID: UUID, paneID: UUID)? = nil
	) -> Effect<Action> {
		var effects: [Effect<Action>] = []
		let standings = state.peeks.map { peek in
			let lostItsPane = !peek.isHidden
			&& peek.source.windowID == closedPane?.windowID
			&& peek.source.paneID == closedPane?.paneID

			return (peek, lostItsPane ? PeekStanding.orphan : state.peekStanding(peek))
		}

		// The stacks that keep the card they have: every Peek that's up and isn't parked by this
		// pass, whether it stays in front, is on its way out, or is kept up because its page
		// refused to close. By the tab it's over, so each pane of a Split View keeps its own
		// (DEV-1536 (b)), and by stack, the levels in front (DEV-1534): a Peek over a Peek comes
		// back with it.
		var fronts: [PeekStackKey: UUID] = [:]
		for (peek, standing) in standings where !peek.isHidden {
			if standing != .hidden || !state.parks(peek) { fronts[peek.source.stackKey] = peek.stackID }
		}

		for (peek, found) in standings {
			var standing = found

			// A card closing over a tab that's out of sight, or over a pane or window that's going,
			// goes at once: it isn't parked or kept, and its tab is freed now (DEV-1509). One whose
			// tab was closed under it keeps closing where it is, blurring with its page (DEV-1533).
			if peek.phase == .dismissing {
				if case .front = standing { continue }
				if state.keepsClosing(peek, standing: standing, closedPane: closedPane) { continue }
				effects.append(.send(.peekPresentation(.finishDismissal(peek.id))))
				continue
			}

			// One stack over a tab at a time; the other waits its turn.
			if case .front = standing, peek.isHidden, let front = fronts[peek.source.stackKey], front != peek.stackID {
				standing = .hidden
			}

			switch standing {
			case let .front(paneID):
				fronts[peek.source.stackKey] = peek.stackID
				guard peek.phase == .idle || !peek.isHidden else { continue }
				state.peeks[id: peek.id]?.source.paneID = paneID
				state.peeks[id: peek.id]?.isHidden = false
				state.peeks[id: peek.id]?.orphanCloseRequested = false

			case .hidden:
				guard state.parks(peek) else { continue }

				state.peeks[id: peek.id]?.isHidden = true
				state.peeks[id: peek.id]?.orphanCloseRequested = false

			case .orphan:
				guard peek.phase == .idle, !peek.orphanCloseRequested else { continue }
				state.peeks[id: peek.id]?.orphanCloseRequested = true

				// A parked Peek has no card to ask from: it ends at once, its page with it.
				if peek.isHidden {
					effects.append(release(peek.id, transition: .dismiss, state: &state))
				} else {
					effects.append(.send(.peeks(.element(id: peek.id, action: .ui(.close)))))
				}
			}
		}

		return .merge(effects)
	}

	/// The pane a window's action closed, if it closed one.
	private static func closedPane(_ action: MainFeature.Action) -> UUID? {
		guard case let .viewer(.ui(.closePane(paneID))) = action else { return nil }
		return paneID
	}

	private func closeHost(
		_ source: PeekFeature.Source,
		state: inout State
	) -> Effect<Action> {
		if case .littleArx = source.host {
			guard
				state.peekSourceIsValid(source),
				var little = state.littleWindows[id: source.windowID]
			else { return .none }

			// Start the original page's approval now, before another action can replace it.
			let effect = littleArx._reduce(into: &little, action: .ui(.close))
			state.littleWindows[id: source.windowID] = little
			return effect.map { .littleWindows(.element(id: source.windowID, action: $0)) }
		}

		let action: Action = source.windowID == state.main.id
		? .ui(.closeWindow)
		: .ui(.closeAdditionalWindow(source.windowID))

		return .send(action)
	}

	private func hostAction(
		_ action: MainFeature.Action,
		id: UUID,
		state: State
	) -> Effect<Action> {
		.send(id == state.main.id ? .main(action) : .windows(.element(id: id, action: action)))
	}
}

extension AppFeature.State {
	internal func peekHost(_ id: UUID) -> MainFeature.State? {
		id == main.id ? (windowIsOpen ? main : nil) : windows[id: id]
	}

	internal func peekSource(
		windowID: UUID,
		paneID: UUID,
		requiresIdle: Bool = true
	) -> PeekFeature.Source? {
		if let little = littleWindows[id: windowID] {
			guard
				paneID == windowID,
				!little.isCommandOnly,
				!little.isClosing,
				!little.isPromoting,
				!little.isSwitchingProfile,
				little.pendingDestination == nil,
				little.viewer.tab?.id == little.tab.id,
				little.viewer.tab?.profileID == little.tab.profileID,
				let space = workspace.spaces.first(where: { $0.id == little.spaceID && $0.profileID == little.tab.profileID }),
				let profile = workspace.profiles[id: little.tab.profileID],
				!requiresIdle || !little.commandBar.isPresented
			else { return nil }

			return .init(
				windowID: windowID,
				paneID: windowID,
				tabID: little.tab.id,
				spaceID: space.id,
				profileID: profile.id,
				identity: "\(profile.name) · \(space.name)",
				host: .littleArx(generation: little.viewer.generation)
			)
		}

		guard
			let host = peekHost(windowID),
			!host.isPrivate,
			!host.isClosing,
			let pane = host.viewer.panes[id: paneID]
		else { return nil }

		if requiresIdle {
			let isBusy = host.transferInProgress
			|| host.pendingFolderDeletion != nil
			|| !host.pendingTabCloses.isEmpty
			|| host.archive.isWorking

			if isBusy { return nil }
		}

		let spaceID: Space.ID

		switch pane.item.tab.flatMap({ workspace.location(of: $0.id) }) {
		case let .unpinned(id), let .pinned(id, _): spaceID = id
		default: spaceID = host.sidebar.spaceID
		}
		guard
			let space = workspace.spaces[id: spaceID],
			pane.item.tab == nil || pane.item.tab?.profileID == space.profileID
		else { return nil }

		let profile = workspace.profiles[id: space.profileID]?.name ?? ""
		return .init(
			windowID: windowID,
			paneID: paneID,
			tabID: pane.item.tab?.id,
			spaceID: space.id,
			profileID: space.profileID,
			identity: "\(profile) · \(space.name)"
		)
	}

	/// The Peek in front in the window, the one its commands, Escape and closing it reach: the top
	/// of the stack over the tab its active pane shows (DEV-1536 (b)), as each pane of a Split View
	/// has a stack of its own. One parked with another space or tab doesn't count (DEV-1426).
	internal func frontPeek(in windowID: UUID) -> PeekFeature.State? {
		let shown = peeks.filter { $0.source.windowID == windowID && !$0.isHidden && !$0.isYielding }
		guard littleWindows[id: windowID] == nil, let host = peekHost(windowID) else {
			return shown.max { $0.depth < $1.depth }
		}
		let pane = host.viewer.panes[id: host.viewer.activePaneID]
		let key = PeekStackKey(windowID: windowID, paneID: host.viewer.activePaneID, tabID: pane?.item.tab?.id)
		return shown.filter { $0.source.stackKey == key }.max { $0.depth < $1.depth }
	}

	/// The top of the stack over `source`'s tab (DEV-1534, DEV-1536 (b)): the levels a Peek opened
	/// from there goes over, or replaces.
	internal func frontPeek(over source: PeekFeature.Source) -> PeekFeature.State? {
		peeks
			.filter { $0.source.stackKey == source.stackKey && !$0.isHidden && !$0.isYielding }
			.max { $0.depth < $1.depth }
	}

	/// Whether any Peek is up in the window, over any of its panes.
	internal func showsPeek(in windowID: UUID) -> Bool {
		peeks.contains { $0.source.windowID == windowID && !$0.isHidden && !$0.isYielding }
	}

	/// Whether a Peek is up over one pane of the window (DEV-1536): a stack over the tab the pane
	/// shows now. The other panes of a Split View keep their links, commands, capture and media
	/// while it's up. A window with no such pane, such as Little Arx, asks for the whole window.
	internal func showsPeek(
		in windowID: UUID,
		paneID: UUID?,
		includingYielding: Bool = true
	) -> Bool {
		let isUp = { (peek: PeekFeature.State) in !peek.isHidden && (includingYielding || !peek.isYielding) }
		guard
			littleWindows[id: windowID] == nil,
			let host = peekHost(windowID),
			let paneID = paneID ?? Optional(host.viewer.activePaneID),
			let pane = host.viewer.panes[id: paneID]
		else { return peeks.contains { $0.source.windowID == windowID && isUp($0) } }

		let key = PeekStackKey(windowID: windowID, paneID: pane.id, tabID: pane.item.tab?.id)
		return peeks.contains { $0.source.stackKey == key && isUp($0) }
	}

	/// Whether a link in `peek`'s page can open a Peek over it (DEV-1534): it's the Peek in front,
	/// and idle. There's no limit on how many (Max, 12 Dec 2026): the one below grows to the tab's
	/// space as the page behind the new one.
	internal func canOpenPeek(over peek: PeekFeature.State) -> Bool {
		peek.phase == .idle
		&& !peek.orphanCloseRequested
		&& frontPeek(over: peek.source)?.id == peek.id
	}

	/// Marks each Peek with another open over it as covered, and the rest not (DEV-1534). One
	/// closing over it uncovers it as its card goes, as the page behind the first Peek comes back.
	internal mutating func restackPeeks() {
		for peek in peeks {
			let isCovered = peeks.contains {
				$0.parentID == peek.id
				&& !$0.isHidden
				&& !$0.isYielding
				&& $0.phase != .dismissing
				&& $0.phase != .releasing
			}
			if peek.isCovered != isCovered { peeks[id: peek.id]?.isCovered = isCovered }
		}
	}

	/// Whether a Peek whose source tab isn't shown is parked now. One that's busy closing or being
	/// promoted isn't touched, and one whose page refused to close stays up over its own space.
	internal func parks(_ peek: PeekFeature.State) -> Bool {
		guard peek.phase == .idle else { return false }

		// Its tab closing in its window isn't out of sight: the Peek stays up and closes where it
		// is once the tab has gone, blurring with its page (DEV-1533).
		let host = peekHost(peek.source.windowID)
		if let tabID = peek.source.tabID, let host, !peek.isHidden {
			let isClosing = host.pendingTabCloses.contains(tabID) || host.sidebar.organization.tabs[id: tabID] == nil
			if isClosing, host.sidebar.spaceID == peek.source.spaceID { return false }
		}

		let isInItsSpace = host?.sidebar.spaceID == peek.source.spaceID
		return !(peek.orphanCloseRequested && !peek.isHidden && isInItsSpace)
	}

	/// Whether a closed Peek's card closes where it is before its tab is freed (DEV-1509): one
	/// opened from a link, whose card shrinks back into it. A Peek that appeared at once goes at
	/// once, and so does one whose window is closing, or one that's parked and has no card.
	internal func dismissesInPlace(_ peek: PeekFeature.State) -> Bool {
		peek.origin != nil
		&& !peek.isHidden
		&& !closingPeekHosts.contains(peek.source.windowID)
		&& !(peekHost(peek.source.windowID)?.isClosing ?? false)
	}

	/// Whether a closing card whose tab was closed under it finishes closing where it is (DEV-1533):
	/// a temporary Peek, whose own page is still there, over a window and pane that stay.
	internal func keepsClosing(
		_ peek: PeekFeature.State,
		standing: PeekStanding,
		closedPane: (windowID: UUID, paneID: UUID)?
	) -> Bool {
		guard
			case .orphan = standing,
			peek.isTemporary,
			!peek.isHidden,
			!closingPeekHosts.contains(peek.source.windowID),
			let host = peekHost(peek.source.windowID),
			!host.isClosing,
			host.sidebar.spaceID == peek.source.spaceID,
			!(closedPane?.windowID == peek.source.windowID && closedPane?.paneID == peek.source.paneID)
		else { return false }

		return host.viewer.panes.contains { $0.id == peek.source.paneID }
	}

	/// Whether the Peek is in front of its window, parked or over (DEV-1426).
	internal func peekStanding(_ peek: PeekFeature.State) -> PeekStanding {
		// A Peek over a Peek that has gone goes too (DEV-1534).
		if let parentID = peek.parentID {
			guard let parent = peeks[id: parentID], parent.phase != .releasing else { return .orphan }
		}

		let source = peek.source
		let borrowedTabIsGone = !peek.isTemporary && !workspace.tabs.ids.contains(peek.tab.id)
		if peekSourceIsValid(source) { return borrowedTabIsGone ? .orphan : .front(paneID: source.paneID) }

		// Only a temporary Peek over a browser window waits for its tab to come back.
		guard
			peek.isTemporary,
			source.host == .window,
			let host = peekHost(source.windowID),
			!host.isPrivate,
			!host.isClosing,
			workspace.spaces[id: source.spaceID]?.profileID == source.profileID
		else { return .orphan }

		if let tabID = source.tabID {
			guard workspace.tabs[id: tabID]?.profileID == source.profileID else { return .orphan }

			switch workspace.location(of: tabID) {
			case let .unpinned(spaceID) where spaceID == source.spaceID: break
			case let .pinned(spaceID, _) where spaceID == source.spaceID: break
			case let .favorite(profileID) where profileID == source.profileID: break
			default: return .orphan
			}
		}

		// Back in its space: over whichever pane shows its tab now.
		let isInItsSpace = host.sidebar.spaceID == source.spaceID && host.viewer.spaceID == source.spaceID
		if isInItsSpace, let pane = host.viewer.panes.first(where: { $0.item.tab?.id == source.tabID }) {
			var rebound = source
			rebound.paneID = pane.id
			if peekSourceIsValid(rebound) { return .front(paneID: pane.id) }
		}
		return .hidden
	}

	internal func peekSourceIsValid(_ source: PeekFeature.Source) -> Bool {
		guard let current = peekSource(windowID: source.windowID, paneID: source.paneID, requiresIdle: false)
		else { return false }

		return current.host == source.host
		&& current.tabID == source.tabID
		&& current.spaceID == source.spaceID
		&& current.profileID == source.profileID
	}

	internal func peekSourceIsAvailable(_ source: PeekFeature.Source) -> Bool {
		guard let current = peekSource(windowID: source.windowID, paneID: source.paneID)
		else { return false }

		return current.host == source.host
		&& current.tabID == source.tabID
		&& current.spaceID == source.spaceID
		&& current.profileID == source.profileID
	}

	internal mutating func releaseLittlePeek(_ peek: PeekFeature.State) {
		guard littleWindows[id: peek.source.windowID]?.peekID == peek.id else { return }

		// The Peek below it is Little Arx's Peek again (DEV-1534).
		let below: UUID? = peek.parentID.flatMap { peeks[id: $0]?.id }
		littleWindows[id: peek.source.windowID]?.peekID = below
	}

	internal mutating func requestPeekHostClose(_ id: UUID) -> Effect<AppFeature.Action>? {
		guard let peek = frontPeek(in: id)
		else { return nil }

		// Closing already: its tab is freed now, and the window closes after it (DEV-1509).
		if peek.phase == .dismissing {
			closingPeekHosts.insert(id)
			return .send(.peekPresentation(.finishDismissal(peek.id)))
		}
		guard peek.phase == .idle else { return .some(.none) }
		closingPeekHosts.insert(id)
		return .send(.peeks(.element(id: peek.id, action: .ui(.close))))
	}
}

/// Where a Peek stands against its window (DEV-1426).
internal enum PeekStanding: Equatable {
	/// Over its source tab, in the pane that shows it.
	case front(paneID: UUID)

	/// Parked: its source tab isn't shown now.
	case hidden

	/// Its window, space or source tab is gone.
	case orphan
}

internal struct PeekPromotionID: Hashable {
	internal let id: UUID

	internal init(id: UUID) {
		self.id = id
	}
}

/// A Peek's card waiting for its tab to take its page (29 Nov 2026).
internal struct PeekHandOverID: Hashable {
	/// How long the card waits at most: the page moves within a frame or two.
	internal static let longestHold: Duration = .milliseconds(500)

	internal let id: UUID

	internal init(id: UUID) {
		self.id = id
	}
}

/// A closed Peek's card going before its tab is freed (DEV-1509).
internal struct PeekDismissalID: Hashable {
	internal let id: UUID

	internal init(id: UUID) {
		self.id = id
	}
}

internal struct PeekHandoffID: Hashable {
	internal let id: UUID

	internal init(id: UUID) {
		self.id = id
	}
}

extension AppFeature.State {
	/// A button in the developer header over a Peek's local page (DEV-1535): it acts on the Peek's
	/// own tab, as the pane's header does on the pane's, through the Peek's command target.
	internal func peekDeveloperHeader(
		_ action: DeveloperHeaderAction,
		peekID: UUID
	) -> Effect<AppFeature.Action> {
		guard
			let peek = peeks[id: peekID],
			peek.phase == .idle,
			settings.general.developerModeEnabled,
			settings.general.developerHeaderEnabled
		else { return .none }

		let target: AppFeature.CommandTarget = .peek(peekID)
		let engine: (BrowserEngineClient.Command) -> Effect<AppFeature.Action> = { command in
			.send(.peeks(.element(id: peekID, action: .viewer(.ui(.command(command))))))
		}
		switch action {
		case .editAddress: return .send(.ui(.command(.address, target)))
		case .copyURL: return .send(.ui(.command(.copyURL, target)))
		case .toggleDeveloperTools: return .send(.ui(.command(.developerTools, target)))
		case .captureViewport: return .send(.ui(.command(.captureViewport, target)))
		case .captureRegion: return .send(.ui(.command(.captureRegion, target)))
		case .console: return engine(.showDeveloperToolsPanel(.console))
		case .network: return engine(.showDeveloperToolsPanel(.network))
		case .inspectElement: return engine(.inspectElementMode)

		// A Peek's header has no device capture popover or split menu, and is always in front.
		case .captureDevice, .split, .focus: return .none
		}
	}
}

/// The tab a stack of Peeks is over, in its window (DEV-1536 (b)): each pane of a Split View has a
/// stack of its own, over the tab it shows, and an empty pane over its own place.
internal struct PeekStackKey: Hashable, Sendable {
	internal let windowID: UUID
	internal let tabID: BrowserCore.Tab.ID?
	internal let paneID: UUID?

	internal init(
		windowID: UUID,
		paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) {
		self.windowID = windowID
		self.tabID = tabID
		self.paneID = tabID == nil ? paneID : nil
	}
}

extension PeekFeature.Source {
	internal var stackKey: PeekStackKey {
		.init(windowID: windowID, paneID: paneID, tabID: tabID)
	}
}

