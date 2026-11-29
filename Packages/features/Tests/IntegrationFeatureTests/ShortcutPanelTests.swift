import AppUI
import BrowserCore
import CustomDump
@testable import SettingsFeature
import Testing
import _ComposableArchitecture

/// Settings › Shortcuts' list and the panel beside it (DEV-1416): the reducer owns which command is
/// chosen, the recording, and every edit the panel makes.
@Suite(.dependencies)
@MainActor
internal struct ShortcutPanelTests {
	private func makeStore() -> TestStoreOf<SettingsFeature> {
		let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
		store.exhaustivity = .off(showSkippedAssertions: false)
		store.state.$keyboardShortcuts.withLock { $0 = [] }
		store.state.$commandAliases.withLock { $0 = [] }
		store.state.$shortcutConflictChoices.withLock { $0 = [] }
		return store
	}

	// MARK: - Selection

	@Test
	internal func nothingIsChosenUntilARowIs() async {
		let store = makeStore()
		#expect(store.state.shortcuts.selectedCommand == nil)

		await store.send(.shortcuts(.ui(.selectKeyboardCommand(.reload))))
		#expect(store.state.shortcuts.selectedCommand == .reload)

		await store.send(.shortcuts(.ui(.selectKeyboardCommand(nil))))
		#expect(store.state.shortcuts.selectedCommand == nil)
	}

	@Test
	internal func theArrowsWalkTheRowsOnScreenAndStopAtTheEnds() async {
		let store = makeStore()
		let rows: [BrowserCommand] = [.pinTab, .reload, .findInPage]

		// With nothing chosen, ↓ takes the first row and ↑ the last.
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: 1, among: rows))))
		#expect(store.state.shortcuts.selectedCommand == .pinTab)
		await store.send(.shortcuts(.ui(.selectKeyboardCommand(nil))))
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: -1, among: rows))))
		#expect(store.state.shortcuts.selectedCommand == .findInPage)

		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: 1, among: rows))))
		#expect(store.state.shortcuts.selectedCommand == .findInPage)
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: -1, among: rows))))
		#expect(store.state.shortcuts.selectedCommand == .reload)
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: -1, among: rows))))
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: -1, among: rows))))
		#expect(store.state.shortcuts.selectedCommand == .pinTab)

		// A chosen row the search has filtered out starts over from an end.
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: 1, among: [.quit, .newTab]))))
		#expect(store.state.shortcuts.selectedCommand == .quit)

		// No rows, nothing to move to.
		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: 1, among: []))))
		#expect(store.state.shortcuts.selectedCommand == .quit)
	}

	@Test
	internal func choosingAnotherRowEndsTheRecordingAndItsMessages() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, .init(key: "t")))))
		await store.send(.shortcuts(.ui(.commandAliasChanged(.reload, "two words"))))
		#expect(store.state.shortcuts.shortcutConflict != nil)
		#expect(store.state.shortcuts.aliasError != nil)

		await store.send(.shortcuts(.ui(.moveKeyboardSelection(by: 1, among: [.reload, .pinTab]))))
		#expect(store.state.shortcuts.selectedCommand == .pinTab)
		#expect(store.state.shortcuts.recordingCommand == nil)
		#expect(store.state.shortcuts.shortcutConflict == nil)
		#expect(store.state.shortcuts.shortcutError == nil)
		#expect(store.state.shortcuts.aliasError == nil)
		expectNoDifference(store.state.keyboardShortcuts, [])
	}

	// MARK: - Recording

	@Test
	internal func recordingFromARowsChipChoosesTheRow() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.pinTab))))
		#expect(store.state.shortcuts.selectedCommand == .pinTab)
		#expect(store.state.shortcuts.recordingCommand == .pinTab)
	}

	@Test
	internal func returnRecordsTheChosenRowAndEscapeCancels() async {
		let store = makeStore()

		// Nothing chosen, nothing to record.
		await store.send(.shortcuts(.ui(.recordSelectedKeyboardShortcut)))
		#expect(store.state.shortcuts.recordingCommand == nil)

		await store.send(.shortcuts(.ui(.selectKeyboardCommand(.reload))))
		await store.send(.shortcuts(.ui(.recordSelectedKeyboardShortcut)))
		await store.receive(\.shortcuts.ui.recordKeyboardShortcut)
		#expect(store.state.shortcuts.recordingCommand == .reload)

		// Escape in the recorder, which hands the keys back to the list.
		#expect(store.state.shortcuts.listFocusRequests == 0)
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(nil))))
		#expect(store.state.shortcuts.listFocusRequests == 1)
		#expect(store.state.shortcuts.recordingCommand == nil)
		#expect(store.state.shortcuts.selectedCommand == .reload)
		expectNoDifference(store.state.keyboardShortcuts, [])
	}

	@Test
	internal func aPressedShortcutIsSavedAndEndsTheRecording() async {
		let store = makeStore()
		let shortcut = BrowserCore.KeyboardShortcut(key: "y", modifiers: [.command, .shift])
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, shortcut))))
		#expect(store.state.shortcuts.listFocusRequests == 1)
		#expect(store.state.shortcuts.recordingCommand == nil)
		#expect(store.state.shortcuts.selectedCommand == .reload)
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .reload), [shortcut])
	}

	@Test
	internal func aRefusedShortcutKeepsRecordingWithItsReason() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, .init(key: "y", modifiers: [])))))
		#expect(store.state.shortcuts.recordingCommand == .reload)
		#expect(store.state.shortcuts.shortcutError == String.localized(.appUI.settings.shortcutInvalid))
	}

	@Test
	internal func aRecordingThatLosesTheKeysEndsUnlessAConflictWaits() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))

		// Another command's recorder going away changes nothing.
		await store.send(.shortcuts(.ui(.keyboardRecordingLostFocus(.pinTab))))
		#expect(store.state.shortcuts.recordingCommand == .reload)

		await store.send(.shortcuts(.ui(.keyboardRecordingLostFocus(.reload))))
		#expect(store.state.shortcuts.recordingCommand == nil)
		#expect(store.state.shortcuts.selectedCommand == .reload)

		// Whatever took the keys, such as the Alias field, keeps them: the list isn't asked to.
		#expect(store.state.shortcuts.listFocusRequests == 0)

		// While "already assigned" waits for its answer, a click on its buttons mustn't end it.
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, .init(key: "t")))))
		await store.send(.shortcuts(.ui(.keyboardRecordingLostFocus(.reload))))
		#expect(store.state.shortcuts.recordingCommand == .reload)
		#expect(store.state.shortcuts.shortcutConflict != nil)
	}

	// MARK: - Already assigned

	@Test
	internal func aShortcutAnotherCommandHasAsksBeforeReplacingIt() async {
		let store = makeStore()
		let newTab = BrowserCore.KeyboardShortcut(key: "t")
		await store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, newTab))))
		expectNoDifference(store.state.shortcuts.shortcutConflict, .init(command: .reload, shortcut: newTab))
		expectNoDifference(store.state.keyboardShortcuts, [])

		// Cancel keeps recording, so other keys can be pressed.
		await store.send(.shortcuts(.ui(.cancelKeyboardConflict)))
		#expect(store.state.shortcuts.shortcutConflict == nil)
		#expect(store.state.shortcuts.recordingCommand == .reload)
		expectNoDifference(store.state.keyboardShortcuts, [])

		// Replace Assignment takes the keys from New Tab.
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, newTab))))
		await store.send(.shortcuts(.ui(.replaceKeyboardShortcut)))
		#expect(store.state.shortcuts.shortcutConflict == nil)
		#expect(store.state.shortcuts.recordingCommand == nil)
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .reload), [newTab])
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .newTab), [])
	}

	// MARK: - Alias, conflict choice, reset, the command's own option

	@Test
	internal func theAliasIsEditedForTheChosenCommand() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.selectKeyboardCommand(.toggleSidebar))))
		await store.send(.shortcuts(.ui(.commandAliasChanged(.toggleSidebar, "SB"))))
		expectNoDifference(store.state.commandAliases, [.init(command: .toggleSidebar, alias: "sb")])
		#expect(store.state.shortcuts.selectedCommand == .toggleSidebar)
		#expect(store.state.shortcuts.isCustomized(.toggleSidebar))

		await store.send(.shortcuts(.ui(.commandAliasChanged(.toggleSidebar, ""))))
		expectNoDifference(store.state.commandAliases, [])
	}

	@Test
	internal func theConflictChoiceIsStoredForTheChosenCommand() async {
		let store = makeStore()
		await store.send(.shortcuts(.ui(.selectKeyboardCommand(.toggleSidebar))))
		#expect(BrowserCommand.toggleSidebar.defaultConflictResolution == .both)

		await store.send(.shortcuts(.ui(.shortcutConflictResolutionChanged(.toggleSidebar, .delayed))))
		expectNoDifference(store.state.shortcutConflictChoices, [.init(command: .toggleSidebar, resolution: .delayed)])
		#expect(store.state.shortcuts.selectedCommand == .toggleSidebar)
	}

	@Test
	internal func resetRestoresOneCommandsShortcutAndLeavesTheOthers() async {
		let store = makeStore()
		let reload = BrowserCore.KeyboardShortcut(key: "y", modifiers: [.command, .shift])
		let pinTab = BrowserCore.KeyboardShortcut(key: "u", modifiers: [.command, .shift])
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, reload))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.pinTab, pinTab))))

		await store.send(.shortcuts(.ui(.resetKeyboardShortcut(.reload))))
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .reload), BrowserCommand.reload.defaultShortcuts)
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .pinTab), [pinTab])
		#expect(!store.state.keyboardShortcuts.contains { $0.command == .reload })
	}

	@Test
	internal func resetFromARowsMenuAsksInThePanelWhenADefaultIsTaken() async {
		let store = makeStore()

		// Reload gives up ⌘R, which Pin Tab takes.
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, .init(key: "y", modifiers: [.command, .shift])))))
		await store.send(.shortcuts(.ui(.assignKeyboardShortcut(.pinTab, .init(key: "r")))))
		await store.send(.shortcuts(.ui(.selectKeyboardCommand(.quit))))

		await store.send(.shortcuts(.ui(.resetKeyboardShortcut(.reload))))
		#expect(store.state.shortcuts.selectedCommand == .reload)
		expectNoDifference(store.state.shortcuts.shortcutConflict, .init(command: .reload, shortcut: .init(key: "r")))

		await store.send(.shortcuts(.ui(.replaceKeyboardShortcut)))
		expectNoDifference(store.state.keyboardShortcuts.shortcuts(for: .reload), BrowserCommand.reload.defaultShortcuts)
		#expect(!store.state.keyboardShortcuts.shortcuts(for: .pinTab).contains(.init(key: "r")))
	}

	@Test
	internal func theGlobalLittleArxShortcutIsTheSettingLinksEdits() async {
		let store = makeStore()
		store.state.$linkClicks.withLock { $0.globalLittleArxEnabled = false }

		await store.send(.shortcuts(.ui(.globalLittleArxEnabled(true))))
		#expect(store.state.linkClicks.globalLittleArxEnabled)
		#expect(store.state.shortcuts.linkClicks.globalLittleArxEnabled)

		await store.send(.links(.ui(.globalLittleArxEnabled(false))))
		#expect(!store.state.shortcuts.linkClicks.globalLittleArxEnabled)
	}
}
