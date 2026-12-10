import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

/// Settings › General: windows, hover previews, tabs and unloading, Picture in Picture, autofill,
/// content blocking (DEV-884), Battery Saver (DEV-915) and Translation (DEV-996), and a profile's
/// Reset Translation Choices (DEV-871), and what sign-in fields and passkey requests use, app-wide
/// and per profile (DEV-1492). Every value is a shared key AppFeature saves.
@Reducer
public struct SettingsGeneral {
	@ObservableState
	public struct State: Equatable {
		/// The engine can turn content blocking on and off (DEV-884). Without it the Content
		/// blocking section isn't shown.
		public var contentBlockingAvailable: Bool

		/// The `ARX_NEW_TABS_AT_TOP` feature flag is on (DEV-1174): General › Tabs shows New tabs
		/// open and Tabs from links open instead of the one New tabs open.
		public var newTabsAtTopAvailable: Bool

		/// Quit warnings, windows, previews, tabs, autofill and content blocking.
		@Shared
		public var general: GeneralPreferences

		/// Automatic Picture in Picture.
		@Shared
		public var automaticPictureInPicture: AutomaticPiPPreferences

		/// The sites' and tabs' own unread badges choices (DEV-1258).
		@Shared
		public var unreadBadgeOverrides: UnreadBadgeOverrides

		/// Settings › General › Battery Saver (DEV-915).
		@Shared
		public var batterySaver: BatterySaverMode

		/// Each profile's Never and Always translate choices, and who translates pages (DEV-996).
		@Shared
		public var translation: TranslationPreferences

		/// Settings › General › Autofill › Autofill (DEV-1492).
		@Shared(.autofillSource)
		public var autofillSource: AutofillSource

		/// Settings › General › Autofill › Passkeys (DEV-1488, DEV-1492).
		@Shared(.passkeySource)
		public var passkeySource: PasskeySource

		/// Each profile's own Autofill and Passkeys choices, from Settings › Profiles (DEV-1492).
		@Shared(.signInOverrides)
		public var signInOverrides: SignInOverrides

		/// The sources profiles follow until given their own, and new profiles start with (DEV-1487).
		@Shared(.signInDefaultSources)
		public var signInDefaultSources: SignInDefaultSources

		/// The app-wide choices and each profile's, as the engine gets them.
		public var signIn: SignInSettings {
			.init(autofill: autofillSource, passkeys: passkeySource, overrides: signInOverrides, defaultSources: signInDefaultSources.sources)
		}

		public init(
			contentBlockingAvailable: Bool = false,
			newTabsAtTopAvailable: Bool = false
		) {
			self.contentBlockingAvailable = contentBlockingAvailable
			self.newTabsAtTopAvailable = newTabsAtTopAvailable
			self._general = Shared(.general)
			self._automaticPictureInPicture = Shared(.automaticPictureInPicture)
			self._unreadBadgeOverrides = Shared(.unreadBadgeOverrides)
			self._batterySaver = Shared(.batterySaver)
			self._translation = Shared(.translation)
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
			/// Settings › General › Notifications open closed sites (DEV-885).
			case notificationsOpenClosedSites(Bool)

			/// Settings › General › Handoff (DEV-922).
			case handoffEnabled(Bool)
			case warnsBeforeQuitting(Bool)
			case hoverPreviewsEnabled(Bool)

			/// Folders, mail and recent pages in hover previews (DEV-802).
			case hoverPreviewSources(HoverPreviewSources)
			case fetchesUnloadedSiteIcons(Bool)

			/// How long a hidden tab keeps its page loaded (DEV-873).
			case tabUnloadDelay(TabUnloadDelay)

			/// Filling a saved password asks for Touch ID or the login password first (DEV-875).
			case asksBeforeFillingPasswords(Bool)

			/// Where passkey requests go, app-wide (DEV-1492).
			case passkeySource(PasskeySource)

			/// A profile's own passkeys choice; nil follows the app's (DEV-1492).
			case profilePasskeySource(Profile.ID, PasskeySource?)

			/// A profile's sources, or with nil the default for profiles (DEV-1487).
			case signInSources(Profile.ID?, SignInSources)

			/// The profile follows the default for profiles again (DEV-1487).
			case signInSourcesFollowDefault(Profile.ID)

			/// Opens Apple's iCloud Passwords on the Chrome Web Store in the profile (DEV-1492).
			case getICloudPasswords(Profile.ID)

			/// Addresses and payment cards fill in ordinary profiles (DEV-893).
			case fillsAddresses(Bool)
			case fillsPaymentCards(Bool)

			/// Arx's content blocking, and its cookie notice lists (DEV-884).
			case blocksContent(Bool)
			case blocksCookieBanners(Bool)

			/// Opens uBlock Origin's dashboard in a tab (DEV-884).
			case openContentBlockingDashboard

			/// Delete in an empty command bar or address field closes it (DEV-750).
			case closesCommandBarOnEmptyDelete(Bool)
			case automaticPictureInPicture(Bool)
			case closesPictureInPictureOnReturn(Bool)

			/// Settings › General › Tabs › Show unread badges: the browser default (DEV-907, DEV-1258).
			case showsUnreadBadges(Bool)

			/// Settings › General › Tabs: a site's tabs follow the profile and the browser default
			/// again (DEV-1258).
			case resetUnreadBadgeSite(String)

			/// Settings › General › Tabs (DEV-913).
			case newTabPlacement(NewTabPlacement)

			/// Settings › General › Tabs › New tabs open while `ARX_NEW_TABS_AT_TOP` is on (DEV-1174).
			case openedTabPlacement(NewTabPlacement)

			/// Settings › General › Tabs: a tab a link opens comes forward (DEV-952).
			case switchesToLinkTabs(Bool)

			/// Settings › General › Tabs: a launch opens to the empty page with every folder collapsed
			/// (DEV-1234).
			case opensEmptyPageAtLaunch(Bool)

			/// Settings › General › Battery Saver (DEV-915).
			case batterySaverMode(BatterySaverMode)

			/// Settings › General › Translation (DEV-996).
			case translationProvider(TranslationProvider)
			case translationQuality(TranslationQuality)

			/// Nil translates into the person's first preferred language.
			case translationTarget(String?)

			/// Forgets a profile's never-translate sites and always-translate languages (DEV-871).
			case resetTranslationChoices(Profile.ID)
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {
			/// Opens uBlock Origin's dashboard in a tab of the front window (DEV-884).
			case openContentBlockingDashboard

			/// Opens a store page in a tab of the profile, whose Add to Chrome asks to install
			/// there (DEV-1492: Apple's iCloud Passwords).
			case openStorePage(URL, Profile.ID)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.signInRoutes)
	private var signInRoutes

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.passkeySource) { state, source in
			state.$passkeySource.withLock { $0 = source }
			return applySignIn(state)
		}

		Pullback(\.ui.profilePasskeySource) { state, change in
			let (profileID, source) = change
			state.$signInOverrides.withLock { $0[profileID].passkeys = source }
			return applySignIn(state)
		}

		Pullback(\.ui.signInSources) { state, change in
			let (profileID, sources) = change
			if let profileID {
				state.$signInOverrides.withLock { $0[profileID].sources = sources }
			} else {
				state.$signInDefaultSources.withLock { $0.sources = sources }
			}
			return applySignIn(state)
		}

		Pullback(\.ui.signInSourcesFollowDefault) { state, profileID in
			state.$signInOverrides.withLock {
				$0[profileID].sources = nil
				$0[profileID].autofill = nil
			}
			return applySignIn(state)
		}

		Pullback(\.ui.getICloudPasswords) { _, profileID in
			.send(.delegate(.openStorePage(BrowserExtension.iCloudPasswordsStoreURL, profileID)))
		}

		Pullback(\.ui.notificationsOpenClosedSites) { state, isEnabled in
			state.$general.withLock { $0.notificationsOpenClosedSites = isEnabled }
			return .none
		}

		Pullback(\.ui.handoffEnabled) { state, isEnabled in
			state.$general.withLock { $0.handoffEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.warnsBeforeQuitting) { state, warns in
			state.$general.withLock { $0.warnsBeforeQuitting = warns }
			return .none
		}

		Pullback(\.ui.hoverPreviewsEnabled) { state, isEnabled in
			state.$general.withLock { $0.hoverPreviewsEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.hoverPreviewSources) { state, sources in
			state.$general.withLock { $0.hoverPreviewSources = sources }
			return .none
		}

		Pullback(\.ui.fetchesUnloadedSiteIcons) { state, isEnabled in
			state.$general.withLock { $0.fetchesUnloadedSiteIcons = isEnabled }
			return .none
		}

		Pullback(\.ui.tabUnloadDelay) { state, delay in
			state.$general.withLock { $0.tabUnloadDelay = delay }
			return .none
		}

		Pullback(\.ui.asksBeforeFillingPasswords) { state, isEnabled in
			state.$general.withLock { $0.asksBeforeFillingPasswords = isEnabled }
			return .none
		}

		Pullback(\.ui.fillsAddresses) { state, isEnabled in
			state.$general.withLock { $0.fillsAddresses = isEnabled }
			return .none
		}

		Pullback(\.ui.fillsPaymentCards) { state, isEnabled in
			state.$general.withLock { $0.fillsPaymentCards = isEnabled }
			return .none
		}

		Pullback(\.ui.blocksContent) { state, isEnabled in
			guard state.contentBlockingAvailable else { return .none }

			state.$general.withLock { $0.blocksContent = isEnabled }
			return .none
		}

		Pullback(\.ui.blocksCookieBanners) { state, isEnabled in
			guard state.contentBlockingAvailable else { return .none }

			state.$general.withLock { $0.blocksCookieBanners = isEnabled }
			return .none
		}

		Pullback(\.ui.openContentBlockingDashboard) { state in
			guard state.contentBlockingAvailable, state.general.blocksContent else { return .none }

			return .send(.delegate(.openContentBlockingDashboard))
		}

		Pullback(\.ui.closesCommandBarOnEmptyDelete) { state, isEnabled in
			state.$general.withLock { $0.closesCommandBarOnEmptyDelete = isEnabled }
			return .none
		}

		Pullback(\.ui.automaticPictureInPicture) { state, enabled in
			state.$automaticPictureInPicture.withLock { $0.isEnabled = enabled }
			return .none
		}

		Pullback(\.ui.closesPictureInPictureOnReturn) { state, closes in
			state.$automaticPictureInPicture.withLock { $0.closesOnReturn = closes }
			return .none
		}

		Pullback(\.ui.showsUnreadBadges) { state, isOn in
			state.$general.withLock { $0.showsUnreadBadges = isOn }
			return .none
		}

		Pullback(\.ui.resetUnreadBadgeSite) { state, host in
			state.$unreadBadgeOverrides.withLock { $0.sites[host] = nil }
			return .none
		}

		Pullback(\.ui.newTabPlacement) { state, placement in
			state.$general.withLock { $0.newTabPlacement = placement }
			return .none
		}

		Pullback(\.ui.openedTabPlacement) { state, placement in
			state.$general.withLock { $0.openedTabPlacement = placement }
			return .none
		}

		Pullback(\.ui.switchesToLinkTabs) { state, isEnabled in
			state.$general.withLock { $0.switchesToLinkTabs = isEnabled }
			return .none
		}

		Pullback(\.ui.opensEmptyPageAtLaunch) { state, isEnabled in
			state.$general.withLock { $0.opensEmptyPageAtLaunch = isEnabled }
			return .none
		}

		Pullback(\.ui.batterySaverMode) { state, mode in
			state.$batterySaver.withLock { $0 = mode }
			return .none
		}

		Pullback(\.ui.translationProvider) { state, provider in
			state.$translation.withLock { $0.provider = provider }
			return .none
		}

		Pullback(\.ui.translationQuality) { state, quality in
			state.$translation.withLock { $0.quality = quality }
			return .none
		}

		Pullback(\.ui.translationTarget) { state, target in
			state.$translation.withLock { $0.targetLanguage = target }
			return .none
		}

		// That profile's choices only: the provider, quality, target language and every other
		// profile's choices stay (DEV-871).
		Pullback(\.ui.resetTranslationChoices) { state, profileID in
			state.$translation.withLock { $0[profileID] = .init() }
			return .none
		}
	}
}

extension SettingsGeneral {
	/// The engine takes the new choices for requests and lists that start afterwards.
	private func applySignIn(_ state: State) -> Effect<Action> {
		let settings = state.signIn
		MainActor.assumeIsolated { [signInRoutes] in signInRoutes.apply(settings) }
		return .none
	}
}
