import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// Settings › Advanced: windows at startup, haptics, memory (DEV-873, DEV-932, DEV-943), and its
/// pages: Kept loaded sites and WebKit sites, whose form `SettingsSiteLists` handles (DEV-1001),
/// WebKit (`SettingsWebKitPages`, DEV-877) and Feature Flags (`SettingsFeatureFlagsPage`,
/// DEV-1115), which share this group's domain. A kept-loaded site is an organization change: the
/// form sends it as `delegate(.changeOrganization)` and the parent hands it to the organization
/// group in the same action.
@Reducer
public struct SettingsAdvanced {
	@ObservableState
	public struct State: Equatable {
		/// The Add Site or Edit Site form, while its sheet is open (DEV-1001).
		public var siteDraft: SettingsSiteDraft?

		/// Each flag's value and what set it, read when the page opens.
		public var featureFlagStates: [FeatureFlag: FeatureFlagState] = [:]

		/// The flags as Arx launched with them, read when this state is made at launch, so the page
		/// knows which changes wait for a relaunch.
		public var launchFeatureFlags: [FeatureFlag: Bool] = Dictionary(
			uniqueKeysWithValues: FeatureFlag.allCases.map { ($0, $0.isOn()) }
		)

		/// The pages kept for Back and Forward when this run started, which the engine uses
		/// until the next launch (DEV-943).
		public let backForwardCachePagesAtLaunch: Int

		/// Windows at startup, haptics and unloading. A shared key: AppFeature saves its edits.
		@Shared
		public var general: GeneralPreferences

		/// The sites that open in WebKit pages (DEV-877).
		@Shared
		public var webKitPages: WebKitPagePreferences

		/// How protected video plays, and each profile's remembered sites (DEV-1519).
		@Shared
		public var protectedVideo: ProtectedVideoPreferences

		/// Pages each tab keeps for Back and Forward from the next launch (DEV-943).
		@Shared
		public var backForwardCachePages: Int

		public init() {
			self.siteDraft = nil
			self._general = Shared(.general)
			self._webKitPages = Shared(.webKitPages)
			self._protectedVideo = Shared(.protectedVideo)
			let backForwardCachePages = Shared(.backForwardCachePages)
			self._backForwardCachePages = backForwardCachePages
			self.backForwardCachePagesAtLaunch = backForwardCachePages.wrappedValue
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
			case restoresWindowsAtStartup(Bool)
			case hapticsEnabled(Bool)

			/// How hard Arx saves memory for hidden tabs (DEV-1539).
			case memoryOptimization(MemoryOptimization)

			/// How long a tab stays hidden before low memory may unload it (DEV-873).
			case tabUnloadPressureGrace(TabUnloadPressureGrace)

			/// Pinned tabs and Favorites never unload (DEV-932).
			case keepsPinnedTabsLoaded(Bool)

			/// Pages each tab keeps for Back and Forward, from the next launch (DEV-943).
			case backForwardCachePages(Int)

			/// The site lists' Add Site and Edit Site form (DEV-1001).
			case siteDraft(SettingsSiteDraft.Action)

			/// Settings › Advanced › WebKit (DEV-877): the switch, and adding, editing and removing
			/// a listed site, or bringing back the built-in ones.
			case webKitPagesEnabled(Bool)
			case addWebKitSite(String)
			case editWebKitSite(String, String)
			case removeWebKitSite(String)
			case restoreWebKitSites

			/// Protected media (DEV-1144): FairPlay in the tab or a WebKit page, and the Widevine answer.
			case protectedMediaPlayback(ProtectedMediaPlayback)
			case widevineAnswer(Bool)

			/// Protected video (DEV-1519): WebKit, Widevine or Ask each time, and a profile's
			/// remembered site changed (nil forgets it).
			case protectedVideoMode(ProtectedVideoMode)
			case protectedVideoSite(Profile.ID, site: String, ProtectedVideoPlayer?)

			/// Settings › Advanced › Feature Flags (DEV-1115): reads every flag, saves one, and
			/// relaunches Arx for the changes that wait for it.
			case featureFlagsAppeared
			case featureFlagChanged(FeatureFlag, Bool)
			case relaunchForFeatureFlags
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {
			/// Feature Flags' Relaunch (DEV-1115): AppFeature quits as usual and, once the quit
			/// goes ahead, Arx opens again.
			case quitToRelaunch

			/// The site form's kept-loaded site: an organization change, which the parent hands to
			/// the organization group in the same action.
			case changeOrganization(OrganizationChange)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		SettingsSiteLists().cached()

		Pullback(\.ui.restoresWindowsAtStartup) { state, restores in
			state.$general.withLock { $0.restoresWindowsAtStartup = restores }
			return .none
		}

		Pullback(\.ui.hapticsEnabled) { state, isEnabled in
			state.$general.withLock { $0.hapticsEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.memoryOptimization) { state, level in
			state.$general.withLock { $0.memoryOptimization = level }
			return .none
		}

		Pullback(\.ui.tabUnloadPressureGrace) { state, grace in
			state.$general.withLock { $0.tabUnloadPressureGrace = grace }
			return .none
		}

		Pullback(\.ui.keepsPinnedTabsLoaded) { state, isOn in
			state.$general.withLock { $0.keepsPinnedTabsLoaded = isOn }
			return .none
		}

		Pullback(\.ui.backForwardCachePages) { state, count in
			guard BackForwardCachePages.counts.contains(count) else { return .none }
			state.$backForwardCachePages.withLock { $0 = count }
			return .none
		}

		SettingsWebKitPages().cached()
		SettingsFeatureFlagsPage().cached()
	}
}
