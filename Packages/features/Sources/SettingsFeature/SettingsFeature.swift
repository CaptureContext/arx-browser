import AppUI
import AppUpdaterClient
import BrowserCore
import BrowserEngineClient
import BrowserExtensionsClient
import BrowserWorkspaceClient
import DefaultBrowserClient
import DiagnosticsClient
import ExtensionsFeature
import WorkspaceSync
import Foundation
import _ComposableArchitecture

@Reducer
public struct SettingsFeature {
	@ObservableState
	public struct State: Equatable {
		public var extensions: ExtensionsFeature.State
		/// The profiles Settings lists, which `configureExtensions` hands in. The profile data group
		/// keeps them: its sheets open only for a listed profile.
		public var extensionProfiles: [Profile] {
			get { profileData.profiles }
			set { profileData.profiles = newValue }
		}

		public var category: SettingsCategory
		public var panel: SettingsPanel?
		public var selectedProfileID: Profile.ID?

		/// Whether each profile has Apple's iCloud Passwords, as Settings last read it for the row
		/// that offers it (DEV-1489). A profile not read yet isn't here.
		public var iCloudPasswordsInstalled: [Profile.ID: Bool] = [:]

		/// Each profile's extensions as Settings last read them for its Passwords and Passkeys page,
		/// whose iCloud Passwords switch acts on them (DEV-1487).
		public var iCloudPasswordsInventories: [Profile.ID: BrowserExtensionInventory] = [:]

		/// The outside agent's client whose page MCP › Clients opened (DEV-1435). AppFeature owns
		/// the clients; Settings only says which one.
		public var selectedAgentClientID: UUID?

		/// A page inside the pane, such as Assistant › AI Commands, open in its place.
		public var page: SettingsPage?

		/// The row a search result scrolled to, highlighted for a moment.
		public var highlightedAnchor: SettingsAnchor?

		/// The feature flag a search result scrolled to on Feature Flags, highlighted for a moment
		/// (DEV-1557).
		public var highlightedFeatureFlag: FeatureFlag?

		/// What the page in front filters its list by, from the search in its bar (DEV-1557):
		/// Feature Flags, WebKit sites and Sites kept loaded. Another page, or none, starts with
		/// an empty one.
		public var pageQuery: String

		/// Helium's bundled !bang list; empty until the app has read it.
		public var bangs: BangCatalog

		public var profileRetirements: [ProfileRetirementStatusRow]

		/// Settings › Privacy (DEV-887).
		public var privacy: SettingsPrivacy.State

		/// Settings › Developer.
		public var developer: SettingsDeveloper.State

		/// Settings › General › Updates and What's New (DEV-859, DEV-888).
		public var updates: SettingsUpdates.State

		/// Settings › Appearance & Sound (DEV-734).
		public var appearance: SettingsAppearance.State

		/// Settings › Arx: the identity card, the Default Browser row and the member number.
		public var arx: SettingsArx.State

		/// Settings › General › Search Shortcuts' page: the shortcut editor and the bundled bangs'
		/// search. The shortcuts themselves are `searchShortcuts`, and the bangs `bangs`.
		public var searchShortcutsPage: SettingsSearchShortcuts.State

		/// Settings › Assistant › AI Commands: the person's commands and the automations
		/// (DEV-1512, DEV-1513).
		public var aiCommandsPage: SettingsAICommands.State

		/// Profiles and spaces: the editor sheet, and the change on its way to AppFeature.
		public var organization: SettingsOrganization.State

		/// Settings › Shortcuts: recording, conflicts, aliases and the list's search.
		public var shortcuts: SettingsShortcuts.State

		/// Settings › General's switches and choices, its Battery Saver and Translation, and a
		/// profile's Reset Translation Choices. Not `general`, the shared general preferences the
		/// parent keeps.
		public var generalPane: SettingsGeneral.State

		/// Settings › Links: link clicks, Little Arx, Air Traffic Control, App Links and Proxy Links.
		public var links: SettingsLinks.State

		/// Settings › Advanced: memory, windows and haptics, and its Kept loaded, WebKit and Feature
		/// Flags pages.
		public var advanced: SettingsAdvanced.State

		/// A profile's data on its page: history, downloads, and the saved passwords, autofill,
		/// site settings and Clear Browsing Data sheets.
		public var profileData: SettingsProfileData.State

		/// Settings › Arx › iCloud Sync, shown only with the `ARX_ICLOUD_SYNC` feature flag (DEV-560).
		public var iCloudSync: ICloudSyncSettingsFeature.State

		/// The app-wide chrome tint and grain that profiles and spaces build on.
		@Shared
		public var chromeAppearance: ChromeAppearance

		/// What see-through surfaces draw behind their color, for light and for dark.
		@Shared
		public var windowMaterials: WindowMaterials

		/// The user's search shortcuts. Validated before every write.
		@Shared
		public var searchShortcuts: [SearchShortcut]

		/// Air Traffic Control. Validated before every write.
		@Shared
		public var routingPreferences: RoutingPreferences

		/// Proxy Link rules. Validated before every write.
		@Shared
		public var proxyLinkRules: [ProxyLinkRule]

		/// Keyboard shortcut overrides. Validated before every write.
		@Shared
		public var keyboardShortcuts: [ShortcutBinding]

		/// Words that find commands in the command bar. Validated before every write.
		@Shared
		public var commandAliases: [CommandAlias]

		/// Conflict resolution per command (DEV-1332), where it differs from the default.
		@Shared
		public var shortcutConflictChoices: [ShortcutConflictOverride]

		/// Link click gestures and the Little Arx launcher.
		@Shared
		public var linkClicks: LinkClickPreferences

		/// Quit warnings, developer mode and the identity card style.
		@Shared
		public var general: GeneralPreferences

		/// Automatic Picture in Picture.
		@Shared
		public var automaticPictureInPicture: AutomaticPiPPreferences

		/// Opt-in experiments. There are none now.
		@Shared
		public var experiments: ExperimentalPreferences

		/// Settings › Advanced › WebKit: the sites that open in WebKit pages (DEV-877).
		@Shared
		public var webKitPages: WebKitPagePreferences

		/// Settings › Advanced › WebKit › Protected Video and each profile's remembered sites
		/// (DEV-1519).
		@Shared
		public var protectedVideo: ProtectedVideoPreferences

		/// Settings › General › Battery Saver (DEV-915).
		@Shared
		public var batterySaver: BatterySaverMode

		/// The sites' and tabs' own unread badges choices (DEV-1258): the site menu and the tab's
		/// menu set them, and General › Tabs lists the sites.
		@Shared
		public var unreadBadgeOverrides: UnreadBadgeOverrides

		/// Each profile's Never and Always translate choices, from the site menu (DEV-904), and
		/// Settings › General › Translation (DEV-996).
		@Shared
		public var translation: TranslationPreferences

		/// Pages each tab keeps for Back and Forward from the next launch (DEV-943).
		@Shared
		public var backForwardCachePages: Int

		/// Settings opens on Arx, the sidebar's first pane, at its first opening after launch (Max);
		/// after that it shows the pane it last showed, until quit. A link to a pane or a row sets
		/// its own before Settings opens.
		public init(
			category: SettingsCategory = .arx,
			panel: SettingsPanel? = nil,
			selectedProfileID: Profile.ID? = nil,
			shortcutQuery: String = "",
			error: String? = nil,
			draft: SearchShortcut = .init(
				name: "",
				keyword: "",
				template: "https://capturecontext.dev/search?q={query}"
			),
			editingKeyword: String? = nil,
			bangs: BangCatalog = .empty,
			bangQuery: String = ""
		) {
			self.extensions = .init()
			self.category = category
			self.panel = panel
			self.selectedProfileID = selectedProfileID
			self.selectedAgentClientID = nil
			self.page = nil
			self.highlightedAnchor = nil
			self.highlightedFeatureFlag = nil
			self.pageQuery = ""
			self.bangs = bangs
			self.organization = .init()
			self.shortcuts = .init(query: shortcutQuery)
			self.generalPane = .init()
			self.links = .init()
			self.advanced = .init()
			self.profileData = .init()
			self.searchShortcutsPage = .init(error: error, draft: draft, editingKeyword: editingKeyword, bangQuery: bangQuery)
			self.aiCommandsPage = .init()
			self.profileRetirements = []
			self.privacy = .init()
			self.developer = .init()
			self.updates = .init()
			self.appearance = .init()
			self.arx = .init()

			@Dependency(\.workspaceSync)
			var workspaceSync

			self.iCloudSync = .init(isAvailable: workspaceSync.isAvailable())
			self._chromeAppearance = Shared(.chromeAppearance)
			self._windowMaterials = Shared(.windowMaterials)
			self._searchShortcuts = Shared(.searchShortcuts)
			self._routingPreferences = Shared(.routing)
			self._proxyLinkRules = Shared(.proxyLinkRules)
			self._keyboardShortcuts = Shared(.keyboardShortcuts)
			self._commandAliases = Shared(.commandAliases)
			self._shortcutConflictChoices = Shared(.shortcutConflictChoices)
			self._linkClicks = Shared(.linkClicks)
			self._general = Shared(.general)
			self._automaticPictureInPicture = Shared(.automaticPictureInPicture)
			self._experiments = Shared(.experiments)
			self._webKitPages = Shared(.webKitPages)
			self._protectedVideo = Shared(.protectedVideo)
			self._batterySaver = Shared(.batterySaver)
			self._unreadBadgeOverrides = Shared(.unreadBadgeOverrides)
			self._translation = Shared(.translation)
			self._backForwardCachePages = Shared(.backForwardCachePages)
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case extensions(ExtensionsFeature.Action)
		case iCloudSync(ICloudSyncSettingsFeature.Action)
		case privacy(SettingsPrivacy.Action)
		case developer(SettingsDeveloper.Action)
		case updates(SettingsUpdates.Action)
		case appearance(SettingsAppearance.Action)
		case arx(SettingsArx.Action)
		case searchShortcutsPage(SettingsSearchShortcuts.Action)
		case aiCommandsPage(SettingsAICommands.Action)
		case organization(SettingsOrganization.Action)
		case shortcuts(SettingsShortcuts.Action)
		case generalPane(SettingsGeneral.Action)
		case links(SettingsLinks.Action)
		case advanced(SettingsAdvanced.Action)
		case profileData(SettingsProfileData.Action)
		case configureExtensions([Profile])
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		public enum UI: Sendable {

			case categorySelected(SettingsCategory)

			/// A result of the sidebar's search: its pane, then its row, page or sheet.
			case searchResultChosen(SettingsDestination)
			case panelPresented(SettingsPanel?)
			case profileSelected(Profile.ID)

			/// Opens a page inside the pane, or goes back with nil.
			case pagePresented(SettingsPage?)

			/// The search in the bar of the page in front changed (DEV-1557).
			case pageQueryChanged(String)

			/// Opens a client's page under MCP › Clients (DEV-1435).
			case agentClientSelected(UUID)

			/// A sign-in choice of iCloud Passwords is on screen for the profile, or Settings came
			/// back to the front: read whether the profile has the extension (DEV-1489).
			case iCloudPasswordsShown(Profile.ID)

			/// The Passwords and Passkeys page's switch turns iCloud Passwords on or off in the
			/// profile, as the Extensions sheet does (DEV-1487).
			case iCloudPasswordsEnabled(Profile.ID, Bool)
		}

		@CasePathable
		public enum Event: Sendable {

			/// A search result's highlight has been shown long enough.
			case highlightEnded(SettingsAnchor)

			/// A found feature flag's highlight has been shown long enough (DEV-1557).
			case featureFlagHighlightEnded(FeatureFlag)

			/// Whether the profile has iCloud Passwords; nil when its extensions couldn't be read.
			case iCloudPasswordsRead(Profile.ID, Bool?)

			/// The profile's extensions, read or changed for the iCloud Passwords switch (DEV-1487).
			case iCloudPasswordsInventory(Profile.ID, BrowserExtensionInventory)
		}

		@CasePathable
		public enum Delegate: Sendable {
			/// MCP › Clients' "+": the app opens Add Client's form (DEV-1435).
			case addAgentClient
		}

		@CasePathable
		public enum Observation: Equatable, Sendable {}
	}

	@Dependency(\.continuousClock)
	private var clock

	@Dependency(\.browserExtensions)
	private var browserExtensions

	private struct HighlightID: Hashable, Sendable {}

	/// How long a search result's row stays highlighted.
	internal static let highlightDuration: Duration = .seconds(1.6)

	public init() {}

	public var body: some ReducerOf<Self> {
		Scope(state: \.extensions, action: \.extensions) {
			ExtensionsFeature().cached()
		}

		Scope(state: \.iCloudSync, action: \.iCloudSync) {
			ICloudSyncSettingsFeature().cached()
		}

		// The profile data group closes a sheet whose profile went and forgets the others' entries,
		// in this same action, after the extensions are configured.
		Pullback(\.configureExtensions) { [
			extensions = ExtensionsFeature().cached(),
			profileData = SettingsProfileData().cached()
		] state, profiles in
			state.extensionProfiles = profiles
			let selected = profiles.first { $0.id == state.selectedProfileID } ?? profiles.first

			return .merge(
				extensions
					._reduce(into: &state.extensions, action: .configure(selected))
					.map(Action.extensions),
				profileData
					._reduce(into: &state.profileData, action: .profilesChanged(profiles))
					.map(Action.profileData)
			)
		}

		Scope(state: \.profileData, action: \.profileData) {
			SettingsProfileData().cached()
		}
		Scope(state: \.organization, action: \.organization) {
			SettingsOrganization().cached()
		}
		Scope(state: \.links, action: \.links) {
			SettingsLinks().cached()
		}
		Scope(state: \.advanced, action: \.advanced) {
			SettingsAdvanced().cached()
		}

		// The site form's kept-loaded site goes to the organization group in this same action, as
		// the change the form used to send.
		Pullback(\.advanced.delegate.changeOrganization) { [organization = SettingsOrganization().cached()] state, change in
			organization
				._reduce(into: &state.organization, action: .ui(.changeOrganization(change)))
				.map(Action.organization)
		}
		Scope(state: \.arx, action: \.arx) {
			SettingsArx().cached()
		}
		Scope(state: \.updates, action: \.updates) {
			SettingsUpdates().cached()
		}
		Scope(state: \.developer, action: \.developer) {
			SettingsDeveloper().cached()
		}
		Scope(state: \.privacy, action: \.privacy) {
			SettingsPrivacy().cached()
		}
		Scope(state: \.generalPane, action: \.generalPane) {
			SettingsGeneral().cached()
		}

		Scope(state: \.shortcuts, action: \.shortcuts) {
			SettingsShortcuts().cached()
		}

		// Choosing another pane stops recording a shortcut.
		Pullback(\.ui.categorySelected) { state, _ in
			state.shortcuts.recordingCommand = nil
			state.shortcuts.recordingAICommand = nil
			return .none
		}

		Scope(state: \.appearance, action: \.appearance) {
			SettingsAppearance().cached()
		}

		Pullback(\.ui.categorySelected) { state, category in
			state.category = category
			state.panel = nil
			state.page = nil
			state.pageQuery = ""
			state.highlightedAnchor = nil
			state.highlightedFeatureFlag = nil
			return .cancel(id: HighlightID())
		}

		Pullback(\.ui.searchResultChosen) { state, destination in
			state.category = destination.category
			state.panel = nil

			// A page this build doesn't list opens its pane instead (DEV-871). A feature flag opens
			// Feature Flags with the whole list, so the flag is on it (DEV-1557).
			if case let .page(page) = destination, SettingsPage.available.contains(page) {
				state.page = page
			} else if destination.featureFlag != nil {
				state.page = .featureFlags
			} else {
				state.page = nil
			}
			state.pageQuery = ""
			state.highlightedAnchor = destination.anchor
			state.highlightedFeatureFlag = destination.featureFlag
			var effects: [Effect<Action>] = []
			switch destination {
			case let .panel(panel, _):
				state.panel = panel

			case .extensions:
				let profileID = state.selectedProfileID
				?? state.extensions.profile?.id
				?? state.extensionProfiles.first?.id
				guard let profileID else { break }

				state.page = .profile
				effects.append(.concatenate(
					.send(.ui(.profileSelected(profileID))),
					.send(.extensions(.ui(.present)))
				))

			case .pane, .row, .page, .featureFlag:
				break
			}
			if let flag = destination.featureFlag {
				let timer: Effect<Action> = .run { [clock] send in
					try await clock.sleep(for: Self.highlightDuration)
					await send(.event(.featureFlagHighlightEnded(flag)))
				}
				.cancellable(id: HighlightID())
				effects.append(.concatenate(.cancel(id: HighlightID()), timer))
			} else if let anchor = destination.anchor {
				let timer: Effect<Action> = .run { [clock] send in
					try await clock.sleep(for: Self.highlightDuration)
					await send(.event(.highlightEnded(anchor)))
				}
				.cancellable(id: HighlightID())

				// Cancelled in reducer order: `cancelInFlight` cancels only when the task registers,
				// off the main actor, so an older timer could cancel this one and keep the newer
				// highlight. One that registers late ends only its own anchor's highlight.
				effects.append(.concatenate(.cancel(id: HighlightID()), timer))
			} else {
				effects.append(.cancel(id: HighlightID()))
			}
			return .merge(effects)
		}

		Pullback(\.ui.iCloudPasswordsShown) { [browserExtensions] _, profileID in
			.run { send in
				let inventory: BrowserExtensionInventory? = await MainActor.run { browserExtensions.isAvailable }
					? try? await browserExtensions.inspect(profileID)
					: nil
				if let inventory {
					await send(.event(.iCloudPasswordsInventory(profileID, inventory)))
				}
				let installed: Bool? = inventory.map { $0.extensions.contains { $0.id == BrowserExtension.iCloudPasswordsID } }
				await send(.event(.iCloudPasswordsRead(profileID, installed)))
			}
		}

		Pullback(\.event.iCloudPasswordsRead) { state, read in
			let (profileID, installed) = read
			state.iCloudPasswordsInstalled[profileID] = installed
			return .none
		}

		Pullback(\.event.iCloudPasswordsInventory) { state, read in
			let (profileID, inventory) = read
			guard inventory.profileID == profileID else { return .none }

			state.iCloudPasswordsInventories[profileID] = inventory
			state.iCloudPasswordsInstalled[profileID] = inventory.extensions.contains { $0.id == BrowserExtension.iCloudPasswordsID }
			return .none
		}

		Pullback(\.ui.iCloudPasswordsEnabled) { [browserExtensions] state, change in
			let (profileID, isOn) = change
			let action: BrowserExtensionAction = isOn ? .enable : .disable
			guard
				let inventory = state.iCloudPasswordsInventory(profileID),
				let item = inventory.extensions.first(where: { $0.id == BrowserExtension.iCloudPasswordsID }),
				item.allows(action)
			else { return .none }

			let request = BrowserExtensionRequest(inventory: inventory, extensionID: item.id, action: action)
			return .run { send in
				guard let changed = try? await browserExtensions.manage(request) else {
					// Read again, so the switch shows what the profile has.
					await send(.ui(.iCloudPasswordsShown(profileID)))
					return
				}
				await send(.event(.iCloudPasswordsInventory(profileID, changed)))
			}
		}

		Pullback(\.event.highlightEnded) { state, anchor in
			if state.highlightedAnchor == anchor { state.highlightedAnchor = nil }
			return .none
		}

		Pullback(\.event.featureFlagHighlightEnded) { state, flag in
			if state.highlightedFeatureFlag == flag { state.highlightedFeatureFlag = nil }
			return .none
		}

		Pullback(\.ui.pageQueryChanged) { state, query in
			state.pageQuery = query
			return .none
		}

		// A page's search belongs to it: another page, or going back, starts with an empty one.
		Pullback(\.ui.pagePresented) { state, page in
			if page != state.page { state.pageQuery = "" }
			return .none
		}

		Pullback(\.ui.pagePresented) { state, page in

			// A page this build doesn't list stays closed (DEV-871).
			guard let page, SettingsPage.available.contains(page) else {
				state.page = nil
				return .none
			}

			// A client's page needs its client; without one, Clients opens instead.
			if page == .agentClient, state.selectedAgentClientID == nil {
				state.page = page.parent
				return .none
			}

			// A profile's Passwords and Passkeys page needs its profile (DEV-1487).
			if page == .profileSignIn, state.selectedProfileID == nil {
				state.page = page.parent
				return .none
			}
			state.page = page
			return .none
		}

		Pullback(\.ui.agentClientSelected) { state, id in
			state.category = .agents
			state.panel = nil
			state.selectedAgentClientID = id
			state.page = .agentClient
			state.pageQuery = ""
			return .none
		}

		Pullback(\.ui.panelPresented) { state, panel in
			state.panel = panel
			return .none
		}

		Pullback(\.ui.profileSelected) { [extensions = ExtensionsFeature().cached()] state, id in
			state.selectedProfileID = id
			let profile = state.extensionProfiles.first { $0.id == id }

			return extensions
				._reduce(into: &state.extensions, action: .configure(profile))
				.map(Action.extensions)
		}

		Scope(state: \.searchShortcutsPage, action: \.searchShortcutsPage) {
			SettingsSearchShortcuts().cached()
		}

		Scope(state: \.aiCommandsPage, action: \.aiCommandsPage) {
			SettingsAICommands().cached()
		}
	}
}

extension SettingsFeature.Action {
	/// Whether this is the person's input on a Settings page, in any page group: the parent's
	/// own `ui` actions and each group's. Child features' actions aren't.
	public var isUI: Bool {
		switch self {
		case .ui, .privacy(.ui), .developer(.ui), .updates(.ui), .appearance(.ui), .arx(.ui),
			.searchShortcutsPage(.ui), .aiCommandsPage(.ui), .organization(.ui), .shortcuts(.ui), .generalPane(.ui), .links(.ui),
			.advanced(.ui), .profileData(.ui):
			true

		// The site form's kept-loaded change, the person's as the form's own action was, and
		// MCP › Clients' "+", the person's as the row it replaced.
		case .advanced(.delegate(.changeOrganization)), .delegate(.addAgentClient):
			true

		default:
			false
		}
	}
}

extension SettingsFeature.State {
	/// Bundled bangs listed in Settings: the most popular first, or those matching the page's
	/// `bangQuery`.
	public var bundledBangResults: [BangCatalog.Bang] {
		SettingsSearchShortcuts.bundledBangResults(bangs, query: searchShortcutsPage.bangQuery)
	}
}

extension SettingsFeature.State {
	public struct AliasError: Equatable, Sendable {
		public let command: BrowserCommand
		public let message: String

		public init(
			command: BrowserCommand,
			message: String
		) {
			self.command = command
			self.message = message
		}
	}
}

extension SearchShortcut {
	/// The search shortcut editor's starting point for a new shortcut.
	internal static var newSearchShortcut: Self {
		.init(
			name: "",
			keyword: "",
			template: "https://capturecontext.dev/search?q={query}"
		)
	}
}
