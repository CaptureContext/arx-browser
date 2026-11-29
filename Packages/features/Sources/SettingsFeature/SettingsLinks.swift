import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// Settings › Links: what each link gesture opens and the Little Arx launcher (DEV-1239), Link
/// Status (DEV-1111), and the three pages, Air Traffic Control (`SettingsRouting`), App Links
/// (`SettingsAppLinks`) and Proxy Links (`SettingsProxyLinks`), which share this group's domain.
/// Every value is a shared key AppFeature saves.
@Reducer
public struct SettingsLinks {
	@ObservableState
	public struct State: Equatable {
		public var routing: RoutingEditor

		/// Air Traffic Control's New Route, not saved yet: it's saved once its pattern names a
		/// host. The list's row and the bar's "+" share it.
		public var routingDraft: RoutingRule?

		/// Air Traffic Control › App Links (DEV-857).
		public var appLinks: AppLinkEditor

		/// Settings › Links' rule form, while its sheet is open.
		public var proxyLinkEditor: ProxyLinksEditor?

		/// Why Little Arx's global shortcut isn't registered, or that it is. AppFeature sets it.
		public var globalShortcutMessage: String?

		/// The `ARX_LINK_STATUS` feature flag is on (DEV-1111). Without it Links › Link Status
		/// isn't shown.
		public var linkStatusAvailable: Bool

		/// Link click gestures and the Little Arx launcher.
		@Shared
		public var linkClicks: LinkClickPreferences

		/// Air Traffic Control. Validated before every write.
		@Shared
		public var routingPreferences: RoutingPreferences

		/// Proxy Link rules. Validated before every write.
		@Shared
		public var proxyLinkRules: [ProxyLinkRule]

		/// The default Proxy Link rules the person deleted (DEV-1113).
		@Shared
		public var removedProxyLinkDefaults: [UUID]

		public init(linkStatusAvailable: Bool = false) {
			self.routing = .init()
			self.routingDraft = nil
			self.appLinks = .init()
			self.proxyLinkEditor = nil
			self.globalShortcutMessage = nil
			self.linkStatusAvailable = linkStatusAvailable
			self._linkClicks = Shared(.linkClicks)
			self._routingPreferences = Shared(.routing)
			self._proxyLinkRules = Shared(.proxyLinkRules)
			self._removedProxyLinkDefaults = Shared(.removedProxyLinkDefaults)
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			case routing(RoutingEditor.Action)
			case appLinks(AppLinkEditor.Action)
			case proxyLinks(ProxyLinksEditor.Action)
			case shiftClickLinkAction(ShiftClickLinkAction)

			/// Settings › Links › Little Arx › Archive Little Arx windows (DEV-1138).
			case littleArxArchiveInterval(LittleArxArchiveInterval?)
			case littleArxLauncherPosition(LittleArxLauncherPosition)

			/// Settings › Links › Air Traffic Control › Runway appearance.
			case runwayAppearance(RunwayAppearance)
			case littleArxLinkBinding(LittleArxLinkBinding)
			case forceClickLinkAction(ForceClickLinkAction)
			case crossSiteLinkFromFavorites(CrossSiteLinkAction)
			case crossSiteLinkFromPinnedTabs(CrossSiteLinkAction)
			case showsLinkStatus(Bool)
			case globalLittleArxEnabled(Bool)
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		SettingsProxyLinks().cached()
		SettingsRouting().cached()
		SettingsAppLinks().cached()

		// These are shared keys: AppFeature saves their edits.
		Pullback(\.ui.shiftClickLinkAction) { state, action in
			state.$linkClicks.withLock { $0.shiftClickLinkAction = action }
			return .none
		}

		Pullback(\.ui.littleArxArchiveInterval) { state, interval in
			state.$linkClicks.withLock { $0.littleArxArchiveInterval = interval }
			return .none
		}

		Pullback(\.ui.littleArxLauncherPosition) { state, position in
			state.$linkClicks.withLock { $0.littleArxLauncherPosition = position }
			return .none
		}

		Pullback(\.ui.runwayAppearance) { state, appearance in
			state.$linkClicks.withLock { $0.runwayAppearance = appearance }
			return .none
		}

		Pullback(\.ui.littleArxLinkBinding) { state, binding in
			state.$linkClicks.withLock { $0.littleArxLinkBinding = binding }
			return .none
		}

		Pullback(\.ui.forceClickLinkAction) { state, action in
			state.$linkClicks.withLock { $0.forceClickLinkAction = action }
			return .none
		}

		Pullback(\.ui.crossSiteLinkFromFavorites) { state, action in
			state.$linkClicks.withLock { $0.crossSiteLinkFromFavorites = action }
			return .none
		}

		Pullback(\.ui.crossSiteLinkFromPinnedTabs) { state, action in
			state.$linkClicks.withLock { $0.crossSiteLinkFromPinnedTabs = action }
			return .none
		}

		Pullback(\.ui.showsLinkStatus) { state, isEnabled in
			state.$linkClicks.withLock { $0.showsLinkStatus = isEnabled }
			return .none
		}

		Pullback(\.ui.globalLittleArxEnabled) { state, enabled in
			state.$linkClicks.withLock { $0.globalLittleArxEnabled = enabled }
			return .none
		}
	}
}
