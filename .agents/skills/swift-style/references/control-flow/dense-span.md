# Paragraphs

Blank lines reveal structure. A run of 120 lines with none usually hides it.

Checked by swift-format: `dense-span` (warning only)

Web: https://utils.capturecontext.dev/styleguide/dense-span

Paragraphs let a reader skim code the way they skim prose. Statements that form one step stay together, a blank line separates the steps, and each paragraph can be read, or skipped, as a unit.

## Avoid
```swift [A long function with no paragraphs]
func migrateLegacyPreferences(
	from legacy: UserDefaults,
	into preferences: inout Preferences
) {
	if let value = legacy.string(forKey: "theme") {
		preferences.appearance.theme = Theme(rawValue: value) ?? .default
	}
	legacy.removeObject(forKey: "theme")
	if let value = legacy.string(forKey: "accentColor") {
		preferences.appearance.accentColor = AccentColor(rawValue: value) ?? .default
	}
	legacy.removeObject(forKey: "accentColor")
	if let value = legacy.string(forKey: "fontSize") {
		preferences.appearance.fontSize = FontSize(rawValue: value) ?? .default
	}
	legacy.removeObject(forKey: "fontSize")
	if legacy.object(forKey: "showsFavicons") != nil {
		preferences.appearance.showsFavicons = legacy.bool(forKey: "showsFavicons")
	}
	legacy.removeObject(forKey: "showsFavicons")
	if legacy.object(forKey: "compactTabs") != nil {
		preferences.appearance.compactTabs = legacy.bool(forKey: "compactTabs")
	}
	legacy.removeObject(forKey: "compactTabs")
	if legacy.object(forKey: "sidebarWidth") != nil {
		preferences.appearance.sidebarWidth = legacy.double(forKey: "sidebarWidth")
	}
	legacy.removeObject(forKey: "sidebarWidth")
	if legacy.object(forKey: "showsStatusBar") != nil {
		preferences.appearance.showsStatusBar = legacy.bool(forKey: "showsStatusBar")
	}
	legacy.removeObject(forKey: "showsStatusBar")
	if legacy.object(forKey: "pageZoom") != nil {
		preferences.appearance.pageZoom = legacy.double(forKey: "pageZoom")
	}
	legacy.removeObject(forKey: "pageZoom")
	if legacy.object(forKey: "blocksTrackers") != nil {
		preferences.privacy.blocksTrackers = legacy.bool(forKey: "blocksTrackers")
	}
	legacy.removeObject(forKey: "blocksTrackers")
	if legacy.object(forKey: "sendsDoNotTrack") != nil {
		preferences.privacy.sendsDoNotTrack = legacy.bool(forKey: "sendsDoNotTrack")
	}
	legacy.removeObject(forKey: "sendsDoNotTrack")
	if legacy.object(forKey: "clearsHistoryOnQuit") != nil {
		preferences.privacy.clearsHistoryOnQuit = legacy.bool(forKey: "clearsHistoryOnQuit")
	}
	legacy.removeObject(forKey: "clearsHistoryOnQuit")
	if legacy.object(forKey: "blocksThirdPartyCookies") != nil {
		preferences.privacy.blocksThirdPartyCookies = legacy.bool(forKey: "blocksThirdPartyCookies")
	}
	legacy.removeObject(forKey: "blocksThirdPartyCookies")
	if legacy.object(forKey: "upgradesToHTTPS") != nil {
		preferences.privacy.upgradesToHTTPS = legacy.bool(forKey: "upgradesToHTTPS")
	}
	legacy.removeObject(forKey: "upgradesToHTTPS")
	if legacy.object(forKey: "hidesIPAddress") != nil {
		preferences.privacy.hidesIPAddress = legacy.bool(forKey: "hidesIPAddress")
	}
	legacy.removeObject(forKey: "hidesIPAddress")
	if legacy.object(forKey: "warnsBeforeQuit") != nil {
		preferences.privacy.warnsBeforeQuit = legacy.bool(forKey: "warnsBeforeQuit")
	}
	legacy.removeObject(forKey: "warnsBeforeQuit")
	if legacy.object(forKey: "restoresTabs") != nil {
		preferences.tabs.restoresTabs = legacy.bool(forKey: "restoresTabs")
	}
	legacy.removeObject(forKey: "restoresTabs")
	if legacy.object(forKey: "opensLinksInBackground") != nil {
		preferences.tabs.opensLinksInBackground = legacy.bool(forKey: "opensLinksInBackground")
	}
	legacy.removeObject(forKey: "opensLinksInBackground")
	if legacy.object(forKey: "archiveInterval") != nil {
		preferences.tabs.archiveInterval = legacy.double(forKey: "archiveInterval")
	}
	legacy.removeObject(forKey: "archiveInterval")
	if legacy.object(forKey: "closesDuplicateTabs") != nil {
		preferences.tabs.closesDuplicateTabs = legacy.bool(forKey: "closesDuplicateTabs")
	}
	legacy.removeObject(forKey: "closesDuplicateTabs")
	if legacy.object(forKey: "groupsNewTabs") != nil {
		preferences.tabs.groupsNewTabs = legacy.bool(forKey: "groupsNewTabs")
	}
	legacy.removeObject(forKey: "groupsNewTabs")
	if legacy.object(forKey: "showsTabPreviews") != nil {
		preferences.tabs.showsTabPreviews = legacy.bool(forKey: "showsTabPreviews")
	}
	legacy.removeObject(forKey: "showsTabPreviews")
	if legacy.object(forKey: "pinsNewTabs") != nil {
		preferences.tabs.pinsNewTabs = legacy.bool(forKey: "pinsNewTabs")
	}
	legacy.removeObject(forKey: "pinsNewTabs")
	if let value = legacy.string(forKey: "downloadsFolder") {
		preferences.downloads.downloadsFolder = URL(fileURLWithPath: value)
	}
	legacy.removeObject(forKey: "downloadsFolder")
	if legacy.object(forKey: "asksWhereToSave") != nil {
		preferences.downloads.asksWhereToSave = legacy.bool(forKey: "asksWhereToSave")
	}
	legacy.removeObject(forKey: "asksWhereToSave")
	if legacy.object(forKey: "opensSafeFiles") != nil {
		preferences.downloads.opensSafeFiles = legacy.bool(forKey: "opensSafeFiles")
	}
	legacy.removeObject(forKey: "opensSafeFiles")
	if legacy.object(forKey: "removesFinishedDownloads") != nil {
		preferences.downloads.removesFinishedDownloads = legacy.bool(forKey: "removesFinishedDownloads")
	}
	legacy.removeObject(forKey: "removesFinishedDownloads")
	if legacy.object(forKey: "showsDownloadsPanel") != nil {
		preferences.downloads.showsDownloadsPanel = legacy.bool(forKey: "showsDownloadsPanel")
	}
	legacy.removeObject(forKey: "showsDownloadsPanel")
	if legacy.object(forKey: "downloadsLimit") != nil {
		preferences.downloads.downloadsLimit = legacy.integer(forKey: "downloadsLimit")
	}
	legacy.removeObject(forKey: "downloadsLimit")
	if legacy.object(forKey: "unzipsArchives") != nil {
		preferences.downloads.unzipsArchives = legacy.bool(forKey: "unzipsArchives")
	}
	legacy.removeObject(forKey: "unzipsArchives")
	if legacy.object(forKey: "keepsPartialDownloads") != nil {
		preferences.downloads.keepsPartialDownloads = legacy.bool(forKey: "keepsPartialDownloads")
	}
	legacy.removeObject(forKey: "keepsPartialDownloads")
}
```

## Prefer
```swift [Steps as paragraphs]
internal func save(_ draft: Draft) async throws {
	guard let profile = profiles[draft.profileID] else { return }
	guard draft.isValid else { throw DraftError.invalid }

	let record: Record = .init(draft, owner: profile.id)
	let encoded: Data = try encoder.encode(record)

	try await store.write(encoded, at: record.path)
	events.send(.saved(record.id))
}
```

```swift [A long function split into named steps]
internal func migrateLegacyPreferences(
	from legacy: UserDefaults,
	into preferences: inout Preferences
) {
	migrateAppearance(from: legacy, into: &preferences.appearance)
	migratePrivacy(from: legacy, into: &preferences.privacy)
	migrateTabs(from: legacy, into: &preferences.tabs)
	migrateDownloads(from: legacy, into: &preferences.downloads)

	legacy.removePersistentDomain(forName: LegacyPreferences.domain)
}
```

```swift [Related assignments stay together]
internal init(
	id: Tab.ID,
	url: URL,
	title: String,
	isPinned: Bool
) {
	self.id = id
	self.url = url
	self.title = title
	self.isPinned = isPinned
}
```

```swift [A run of guards stays together]
guard let input else { return .missing }
guard input.isValid else { return .invalid }
guard input.isSupported else { return .unsupported }
guard cache[input.id] == nil else { return .cached }
```

Don't add blank lines mechanically or where they say nothing: four assignments that set up one value are one paragraph. A long function often reads better split into functions named after its paragraphs, as the migration above shows.

swift-format reports 120 lines or more with no empty line, except a run of guards. String literal content doesn't count.
