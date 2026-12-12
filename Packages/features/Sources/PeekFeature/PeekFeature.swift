import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import ViewerItemFeature
import _ComposableArchitecture

public enum PeekDestination: Equatable, Sendable {
	case tab
	case littleArx
}

/// A temporary presentation. The parent owns session transfer and workspace commits.
@Reducer
public struct PeekFeature {
	@ObservableState
	public struct State: Equatable, Identifiable {
		public let id: UUID

		/// Where the Peek was opened. Its window, tab, space and profile never change; its pane
		/// follows the source tab when the window shows that tab in another pane (DEV-1426).
		public var source: Source
		public let isTemporary: Bool

		/// The Peek is parked: its window shows another space, or another tab of its space, so the
		/// card isn't drawn and its page is out of the window, as a background tab's is. It comes
		/// back when its source tab is shown again (DEV-1426). The parent sets it.
		public var isHidden: Bool
		public var tab: BrowserCore.Tab
		public var viewer: ViewerItemFeature.State
		public var phase: Phase
		public var location: String
		public var locationFocusRequest: Int
		public var error: String?
		public var replacementURL: URL?
		public var orphanCloseRequested: Bool

		/// A pinch apart is opening the Peek as a tab where it is (29 Nov 2026): the card grows to
		/// the tab's page and stays, and the page goes from the card to the tab without leaving the
		/// window or changing size. Only over a browser window, whose pane the tab takes.
		public var handsOver: Bool

		/// The card has reached the tab's page, so the tab can take the page.
		public var isExpanded: Bool

		/// The page's tab is ready, and waits for the card to reach its size.
		public var isPromotionReady: Bool

		/// The tab has the page under the card, which no longer holds it and shows nothing of its
		/// own until it goes.
		public var isYielding: Bool

		/// The card is closing where it is, its page still in it (DEV-1509): it shrinks, fades and
		/// blurs first, and only then is its tab freed. It stays set through the release that
		/// follows, so the card isn't shown again or animated out a second time.
		public var isDismissed: Bool

		/// Where the link was clicked, in screen coordinates; nil for keyboard, menu, and routing.
		public let origin: CGPoint?

		/// How far the Peek's first page has come (DEV-1533). Only that first load blurs the card's
		/// page, while there's nothing of it to show as the card opens; later loads in the same
		/// Peek keep the page they leave on screen sharp. A Peek of a tab has its page already.
		public var firstLoad: FirstLoad

		/// The Peek this one was opened over, from a link in its page (DEV-1534), or nil for a
		/// Peek over the page itself. A Peek over a Peek has its source, so the levels are parked,
		/// brought back and closed with their tab together.
		public let parentID: UUID?

		/// The first Peek of the levels this one is in, its own `id` for a Peek over the page.
		public let stackID: UUID

		/// 1 over the page, 2 over that Peek, and so on, with no limit (Max, 12 Dec 2026).
		public let depth: Int

		/// Another Peek is open over this one (DEV-1534): the card recedes, blurs and dims as the
		/// page behind the first Peek does, and nothing reaches it. The parent sets it.
		public var isCovered: Bool

		/// A Peek of one of the window's open tabs can move that tab into Little Arx, as dragging
		/// it out of the window does (5 Dec). The parent sets it.
		public var canMoveTabToLittleArx: Bool

		public init(
			id: UUID,
			source: Source,
			tab: BrowserCore.Tab,
			isTemporary: Bool,
			origin: CGPoint? = nil,
			phase: Phase = .idle,
			locationFocusRequest: Int = 0,
			error: String? = nil,
			replacementURL: URL? = nil,
			orphanCloseRequested: Bool = false,
			parent: (id: UUID, stackID: UUID, depth: Int)? = nil
		) {
			self.id = id
			self.parentID = parent?.id
			self.stackID = parent?.stackID ?? id
			self.depth = (parent?.depth ?? 0) + 1
			self.isCovered = false
			self.origin = origin
			self.source = source
			self.tab = tab
			self.isTemporary = isTemporary
			self.viewer = .init()
			self.phase = phase
			self.location = tab.restoration.url.absoluteString
			self.locationFocusRequest = locationFocusRequest
			self.error = error
			self.replacementURL = replacementURL
			self.orphanCloseRequested = orphanCloseRequested
			self.canMoveTabToLittleArx = false
			self.isHidden = false
			self.handsOver = false
			self.isExpanded = false
			self.isPromotionReady = false
			self.isYielding = false
			self.isDismissed = false
			self.firstLoad = isTemporary ? .pending : .done
		}
	}

	/// The Peek's first page: not reported yet, loading, or shown (loaded, committed or failed).
	public enum FirstLoad: Equatable, Sendable {
		case pending
		case loading
		case done
	}

	public struct Source: Equatable, Sendable {
		public enum Host: Equatable, Sendable {
			case window
			case littleArx(generation: Int)
		}

		public let host: Host
		public let windowID: UUID
		public var paneID: UUID
		public let tabID: BrowserCore.Tab.ID?
		public let spaceID: Space.ID
		public let profileID: Profile.ID
		public let identity: String

		public init(
			windowID: UUID,
			paneID: UUID,
			tabID: BrowserCore.Tab.ID?,
			spaceID: Space.ID,
			profileID: Profile.ID,
			identity: String,
			host: Host = .window
		) {
			self.host = host
			self.windowID = windowID
			self.paneID = paneID
			self.tabID = tabID
			self.spaceID = spaceID
			self.profileID = profileID
			self.identity = identity
		}
	}

	public enum Phase: Equatable, Sendable {
		case idle
		case closing

		/// Closed, with its card animating out over its page (DEV-1509). Its tab is freed after,
		/// as `releasing`, or at once when something interrupts the animation.
		case dismissing
		case replacing
		case promoting
		case releasing
	}

	@CasePathable
	public enum Action: Sendable {
		case viewer(ViewerItemFeature.Action)
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		public enum UI: Sendable {
			case task
			case close
			case focusLocation
			case locationChanged(String)
			case previewLocation
			case replace(URL)
			case promote(PeekDestination)

			/// A pinch apart opens the Peek as a tab where it is (`handsOver`).
			case expand

			/// The card has grown to the tab's page.
			case expanded

			/// The page has left the card for its tab.
			case pageHandedOver

			/// A button in the developer header over the card's local page (DEV-1535).
			case developerHeader(DeveloperHeaderAction)
		}

		@CasePathable
		public enum Event: Sendable {
			case closeDecision(Bool)
			case promotionFailed(String)
		}

		@CasePathable
		public enum Delegate: Sendable {
			case close
			case replace(URL)
			case promote(PeekDestination)
			case navigation(BrowserCore.Tab.ID, BrowserNavigation)

			/// The card has grown to the tab's page, which the tab may now take.
			case expanded

			/// The tab has the page, and the card can go.
			case handedOver

			/// A button in the developer header over the card's page, for its tab (DEV-1535).
			case developerHeader(DeveloperHeaderAction)
		}

		@CasePathable
		public enum Observation: Equatable, Sendable {}
	}

	@Dependency(\.browserEngine)
	private var engine

	public init() {}

	public var body: some ReducerOf<Self> {
		Scope(state: \.viewer, action: \.viewer) { ViewerItemFeature().cached() }
		Pullback(\.viewer) { state, action in
			state.advanceFirstLoad(after: action)
			return .none
		}
		Pullback(\.ui.task) { state in .send(.viewer(.show(state.tab))) }
		Pullback(\.ui.focusLocation) { state in
			guard state.phase == .idle else { return .none }
			state.locationFocusRequest += 1
			return .none
		}
		Pullback(\.ui.locationChanged) { state, location in
			state.location = location
			return .none
		}
		Pullback(\.ui.previewLocation) { state in
			guard let url = Self.previewURL(state.location) else {
				state.error = String.localized(.appUI.peek.invalidURL)
				return .none
			}
			return .send(.ui(.replace(url)))
		}
		Pullback(\.ui.replace) { state, url in
			guard
				state.phase == .idle,
				Self.previewURL(url.absoluteString) != nil
			else { return .none }
			state.phase = .replacing
			state.replacementURL = url
			state.error = nil
			return closeDecision(state)
		}
		Pullback(\.ui.close) { state in
			guard state.phase == .idle else { return .none }
			state.phase = .closing
			state.error = nil
			return closeDecision(state)
		}
		Pullback(\.event.closeDecision) { state, permitted in
			guard state.phase == .closing || state.phase == .replacing else { return .none }
			guard permitted else {
				state.phase = .idle
				state.replacementURL = nil
				return .none
			}
			if let replacement = state.replacementURL {
				return .send(.delegate(.replace(replacement)))
			}
			return .send(.delegate(.close))
		}
		Pullback(\.ui.promote) { state, destination in
			guard
				state.phase == .idle,
				state.isTemporary || destination == .tab || state.canMoveTabToLittleArx
			else { return .none }
			state.phase = .promoting
			state.error = nil
			return .send(.delegate(.promote(destination)))
		}
		Pullback(\.ui.expand) { state in
			guard state.phase == .idle else { return .none }

			// A Little Arx window's Peek becomes a tab in another window: it can't stay where it is.
			state.handsOver = state.source.host == .window
			state.isExpanded = false
			state.isPromotionReady = false
			state.phase = .promoting
			state.error = nil
			return .send(.delegate(.promote(.tab)))
		}
		Pullback(\.ui.expanded) { state in
			guard state.handsOver, state.phase == .promoting, !state.isExpanded else { return .none }
			state.isExpanded = true
			return .send(.delegate(.expanded))
		}
		Pullback(\.ui.pageHandedOver) { state in
			guard state.isYielding else { return .none }
			return .send(.delegate(.handedOver))
		}
		Pullback(\.ui.developerHeader) { state, action in
			guard state.phase == .idle else { return .none }
			return .send(.delegate(.developerHeader(action)))
		}
		Pullback(\.event.promotionFailed) { state, message in
			state.phase = .idle
			state.error = message
			state.handsOver = false
			state.isExpanded = false
			state.isPromotionReady = false
			return .none
		}
		Pullback(\.viewer.delegate.navigation) { state, value in
			let (id, navigation) = value
			guard id == state.tab.id else { return .none }
			if !navigation.isLoading, navigation.errorCode == nil {
				if let url = navigation.url {
					state.tab.restoration.url = url
					state.location = url.absoluteString
				}
				if !navigation.title.isEmpty { state.tab.restoration.title = navigation.title }
			}
			return state.isTemporary ? .none : .send(.delegate(.navigation(id, navigation)))
		}
	}

	private func closeDecision(_ state: State) -> Effect<Action> {
		// Returning an existing session to its owner does not discard page state.
		guard state.isTemporary else { return .send(.event(.closeDecision(true))) }
		return .run { [engine, id = state.tab.id] send in
			let permitted = await engine.permitsClosing(id)
			guard !Task.isCancelled else { return }
			await send(.event(.closeDecision(permitted)))
		}
	}

	public static func previewURL(_ text: String) -> URL? {
		let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard
			let components = URLComponents(string: trimmedText),
			["http", "https"].contains(components.scheme?.lowercased() ?? ""),
			components.host?.isEmpty == false,
			components.user == nil,
			components.password == nil
		else { return nil }
		return components.url
	}
}

extension PeekFeature.State {
	/// Whether the Peek's first page is still on its way: loading, or not reported by the engine
	/// yet (DEV-1533). Later loads in the same Peek, a page that failed, a Peek of a tab, and a
	/// Peek on its way out aren't.
	public var isLoadingPage: Bool {
		firstLoad != .done
		&& phase != .releasing
		&& phase != .dismissing
		&& viewer.failure == nil
	}

	/// Moves the first load on from what the engine reports to the viewer, once the viewer has
	/// taken it: loading starts it; a page that isn't loading, or one that failed, ends it for
	/// good. Showing the tab, before the engine has said anything, moves nothing.
	internal mutating func advanceFirstLoad(after action: ViewerItemFeature.Action) {
		guard firstLoad != .done else { return }

		if viewer.failure != nil {
			firstLoad = .done
			return
		}
		guard
			case let .event(.navigation(id, generation, _)) = action,
			id == viewer.tab?.id,
			generation == viewer.generation
		else { return }

		if viewer.navigation.isLoading {
			firstLoad = .loading
		} else if viewer.navigation.url != nil {
			firstLoad = .done
		}
	}

	/// The tab this Peek was opened from, with the site it shows, for that tab's sidebar row and
	/// Favorite tile (DEV-1224). `nil` for a Peek that didn't come from a tab, and once it's
	/// released into a tab or Little Arx.
	public var peekedTab: BrowserPeekedTab? {
		guard let tabID = source.tabID, phase != .releasing, phase != .dismissing, phase != .promoting else { return nil }

		let url: URL = viewer.navigation.url ?? tab.restoration.url
		let title: String = viewer.navigation.title.isEmpty ? tab.restoration.title : viewer.navigation.title
		return .init(
			tabID: tabID.rawValue,
			siteIcon: .init(profileID: tab.profileID.rawValue, pageURL: url),
			title: title.isEmpty ? url.host() ?? url.absoluteString : title
		)
	}
}
