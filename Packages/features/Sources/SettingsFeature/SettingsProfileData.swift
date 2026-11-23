import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

/// A profile's data on its page: Browsing History (`SettingsHistory`), the downloads folder and
/// Clear Browsing Data (`SettingsProfileDownloads`), and the saved passwords, autofill
/// (`SettingsSavedPasswords`) and site settings (`SettingsSiteSettings`) sheets, which share this
/// group's domain. A sheet opens only for a profile Settings lists, which the parent hands in
/// (`profilesChanged`); AppFeature handles the delegates.
@Reducer
public struct SettingsProfileData {
	@ObservableState
	public struct State: Equatable {
		/// The profiles Settings lists. The parent's `extensionProfiles` reads and writes them.
		public var profiles: [Profile]
		public var historyStatus: [Profile.ID: HistoryStatus]
		public var pendingHistoryClearID: Profile.ID?
		public var historyRemovalError: String?

		/// One profile's saved passwords, while its sheet is open.
		public var savedPasswords: SavedPasswordsFeature.State?

		/// One profile's addresses and payment cards (DEV-893).
		public var autofillData: AutofillDataFeature.State?

		/// One profile's site permissions and zoom, while its sheet is open.
		public var siteSettings: SiteSettingsFeature.State?

		/// One profile's Clear Browsing Data, while its sheet is open.
		public var clearBrowsingData: ClearBrowsingDataFeature.State?

		/// Each listed profile's downloads folder, once its page has read it.
		public var downloadSettings: [Profile.ID: DownloadSettings]

		/// Why a profile's downloads folder couldn't be read or changed.
		public var downloadSettingsNotice: [Profile.ID: ProfileDataFailure]

		/// Profiles with a downloads-folder change in flight; another waits for it.
		public var downloadSettingsChanging: Set<Profile.ID>

		public init() {
			self.profiles = []
			self.historyStatus = [:]
			self.pendingHistoryClearID = nil
			self.historyRemovalError = nil
			self.savedPasswords = nil
			self.autofillData = nil
			self.siteSettings = nil
			self.clearBrowsingData = nil
			self.downloadSettings = [:]
			self.downloadSettingsNotice = [:]
			self.downloadSettingsChanging = []
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case savedPasswords(SavedPasswordsFeature.Action)
		case autofillData(AutofillDataFeature.Action)
		case siteSettings(SiteSettingsFeature.Action)
		case clearBrowsingData(ClearBrowsingDataFeature.Action)

		/// The profiles Settings lists changed: a sheet whose profile went closes, and the others'
		/// entries are forgotten. The parent runs it as it takes the list.
		case profilesChanged([Profile])
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			case requestClearHistory(Profile.ID)
			case cancelClearHistory
			case confirmClearHistory
			case retryHistory(Profile.ID)

			/// Opens a listed profile's saved passwords.
			case showSavedPasswords(Profile.ID)
			case savedPasswordsPresented(Bool)

			/// A profile's addresses and payment cards (DEV-893).
			case showAutofill(Profile.ID)
			case autofillPresented(Bool)

			/// Opens a listed profile's site permissions and zoom.
			case showSiteSettings(Profile.ID)
			case siteSettingsPresented(Bool)

			/// Opens a listed profile's Clear Browsing Data.
			case showClearBrowsingData(Profile.ID)
			case clearBrowsingDataPresented(Bool)

			/// Reads a listed profile's downloads folder.
			case loadDownloadSettings(Profile.ID)
			case chooseDownloadFolder(Profile.ID, URL)
			case asksWhereToSave(Profile.ID, Bool)

			/// Goes back to the folder a new profile starts with.
			case resetDownloadFolder(Profile.ID)
		}

		@CasePathable
		public enum Event: Sendable {
			case downloadSettingsLoaded(Profile.ID, Result<DownloadSettings, ProfileDataFailure>)
			case downloadSettingsChangeFinished(Profile.ID)
		}

		@CasePathable
		public enum Delegate: Sendable {
			case clearHistory(Profile.ID)

			/// Removes history entries last visited at or after a moment (DEV-647).
			case clearHistorySince(Profile.ID, Date)

			/// A profile's cookies or cache were cleared (DEV-1142).
			case clearedSiteData(Profile.ID)
			case retryHistory(Profile.ID)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		SettingsHistory().cached()
		SettingsSavedPasswords().cached()
			.ifLet(\.savedPasswords, action: \.savedPasswords) { SavedPasswordsFeature().cached() }
			.ifLet(\.autofillData, action: \.autofillData) { AutofillDataFeature().cached() }
		SettingsSiteSettings().cached()
			.ifLet(\.siteSettings, action: \.siteSettings) { SiteSettingsFeature().cached() }
		SettingsProfileDownloads().cached()
			.ifLet(\.clearBrowsingData, action: \.clearBrowsingData) { ClearBrowsingDataFeature().cached() }
	}
}
