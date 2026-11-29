import AppUI
import AppUpdaterClient
import BrowserCore
import Foundation
import MainFeature
import SettingsFeature
import Testing
import _ComposableArchitecture

@testable import AppFeature

/// The sidebar footer's Update button, the Arx menu's install item and Settings' Install
/// Update… while an app update waits (DEV-1437).
@Suite(.dependencies)
@MainActor
internal struct UpdateButtonTests {
	private nonisolated static let idle: AppUpdaterClient.Status = .init(
		availability: .available,
		canCheck: true,
		automaticallyChecks: true
	)

	private nonisolated static func found(_ stage: AppUpdaterClient.FoundUpdate) -> AppUpdaterClient.Status {
		var status = idle
		status.foundUpdate = stage
		return status
	}

	private nonisolated static var readyToInstall: AppUpdaterClient.Status {
		var status = idle
		status.isReadyToInstall = true
		return status
	}

	/// The main window, an ordinary window, a private window and a Little Arx window.
	private static func app() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		let spaceID = organization.spaces[0].id
		var state: AppFeature.State = .init(main: .init(organization: organization, spaceID: spaceID))
		state.windows.append(.init(organization: organization, spaceID: spaceID, id: UUID(1)))
		state.windows.append(.init(organization: organization, spaceID: spaceID, isPrivate: true, id: UUID(2)))
		let tab = BrowserCore.Tab(
			id: .init(rawValue: UUID(3)),
			profileID: organization.profiles[0].id,
			restoration: .init(title: "Little", url: URL(string: "https://capturecontext.dev")!)
		)
		state.littleWindows.append(.init(id: UUID(4), spaceID: spaceID, tab: tab))
		return state
	}

	private static func settings(_ status: AppUpdaterClient.Status?) -> SettingsFeature.State {
		var state: SettingsFeature.State = .init()
		state.updates.status = status
		return state
	}

	// MARK: - Which windows show it

	@Test(arguments: [
		(found(.available), SidebarUpdateStage.available),
		(found(.downloading), .downloading),
		(found(.downloaded), .available),
		(readyToInstall, .readyToInstall),
	])
	internal func ordinaryWindowsShowAWaitingUpdateAndPrivateOnesDoNot(
		status: AppUpdaterClient.Status,
		stage: SidebarUpdateStage
	) async {
		let store = TestStore(initialState: Self.app()) { AppFeature() }
		let little = store.state.littleWindows

		await store.send(.settings(.updates(.event(.updatesChanged(status))))) {
			$0.settings.updates.status = status
			$0.main.waitingUpdate = stage
			$0.windows[id: UUID(1)]?.waitingUpdate = stage
		}
		#expect(store.state.windows[id: UUID(2)]?.waitingUpdate == nil)
		#expect(store.state.littleWindows == little)
	}

	@Test
	internal func theButtonGoesOnceTheUpdateIsNoLongerWaiting() async {
		var initial = Self.app()
		initial.settings.updates.status = Self.found(.available)
		initial.main.waitingUpdate = .available
		initial.windows[id: UUID(1)]?.waitingUpdate = .available
		let store = TestStore(initialState: initial) { AppFeature() }

		// Skipped in Sparkle's window, or a later check found nothing newer.
		await store.send(.settings(.updates(.event(.updatesChanged(Self.idle))))) {
			$0.settings.updates.status = Self.idle
			$0.main.waitingUpdate = nil
			$0.windows[id: UUID(1)]?.waitingUpdate = nil
		}
	}

	@Test(arguments: [
		AppUpdaterClient.Status.unavailable(.debugBuild),
		.unavailable(.unsigned),
		.unavailable(.missingFeed),
		.unavailable(.automatedRun),
	])
	internal func aBuildThatCantUpdateNeverShowsIt(status: AppUpdaterClient.Status) async {
		// Even if a status said an update waits, an unavailable updater shows nothing.
		var claimed = status
		claimed.foundUpdate = .available
		claimed.isReadyToInstall = true
		let store = TestStore(initialState: Self.app()) { AppFeature() }

		await store.send(.settings(.updates(.event(.updatesChanged(claimed))))) {
			$0.settings.updates.status = claimed
		}
		#expect(store.state.main.waitingUpdate == nil)
		#expect(store.state.windows.allSatisfy { $0.waitingUpdate == nil })
	}

	@Test
	internal func aNewOrdinaryWindowOpensWithTheWaitingUpdate() {
		var state = Self.app()
		state.settings.updates.status = Self.readyToInstall
		state.appendBrowserWindow(UUID(9), spaceID: state.main.sidebar.spaceID)
		#expect(state.windows[id: UUID(9)]?.waitingUpdate == .readyToInstall)
	}

	/// Windows restored at launch, after the updater's first status, show it too.
	@Test
	internal func aRestoredWindowOpensWithTheWaitingUpdate() {
		var state = Self.app()
		state.windows.removeAll()
		state.settings.updates.status = Self.found(.available)
		state.settings.general.restoresWindowsAtStartup = true
		let spaceID = state.main.sidebar.spaceID
		state.$windowLayout.withLock {
			$0.windowPresentations = [.init(id: UUID(20), activeSpaceID: spaceID, spaces: [])]
		}
		state.restoreWindowPresentations()
		#expect(state.windows[id: UUID(20)]?.waitingUpdate == .available)
	}

	@Test
	internal func nothingIsIdleUntilTheUpdaterStarts() {
		#expect(AppUpdaterClient.Status?.none?.sidebarUpdateStage == nil)
		#expect(Self.idle.sidebarUpdateStage == nil)
	}

	// MARK: - Clicks

	@Test
	internal func aDownloadedUpdateQuitsTheUsualWay() async {
		var initial = Self.app()
		initial.settings.updates.status = Self.readyToInstall
		initial.main.waitingUpdate = .readyToInstall
		let store = TestStore(initialState: initial) { AppFeature() } withDependencies: {
			$0.browserEngine.permitsClosing = { _ in false }
			$0.appUpdater.quitCancelled = {}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.installUpdate)))
		await store.receive(\.main.delegate.installUpdate)
		await store.receive(\.settings.updates.ui.installWaitingUpdate)
		await store.receive(\.settings.updates.delegate.quitToInstallUpdate) {
			$0.quitsToInstallUpdate = true
		}

		// Arx's quit checks run as for any quit: here a page keeps Arx open.
		await store.receive(\.quit.ui.quit)
		await store.receive(\.quit.event.quitDecision)
		await store.skipReceivedActions()
		#expect(!store.state.shouldQuit)
	}

	@Test(arguments: [AppUpdaterClient.FoundUpdate.available, .downloading, .downloaded])
	internal func aFoundUpdateOpensInSparklesWindow(stage: AppUpdaterClient.FoundUpdate) async {
		let shown: LockIsolated<Int> = .init(0)
		let store = TestStore(initialState: Self.settings(Self.found(stage))) {
			SettingsFeature()
		} withDependencies: {
			$0.appUpdater.showUpdate = { shown.withValue { $0 += 1 } }
		}

		await store.send(.updates(.ui(.installWaitingUpdate)))
		await store.finish()
		#expect(shown.value == 1)
	}

	@Test
	internal func aFoundUpdateWaitsWhileSparkleCantShowIt() async {
		var busy = Self.found(.available)
		busy.canCheck = false

		// testValue's showUpdate is unimplemented, so reaching it would fail the test.
		let store = TestStore(initialState: Self.settings(busy)) { SettingsFeature() }
		await store.send(.updates(.ui(.installWaitingUpdate)))
	}

	@Test(arguments: [
		Optional<AppUpdaterClient.Status>.none,
		idle,
		.unavailable(.debugBuild),
	])
	internal func withNothingWaitingTheClickDoesNothing(status: AppUpdaterClient.Status?) async {
		let store = TestStore(initialState: Self.settings(status)) { SettingsFeature() }
		await store.send(.updates(.ui(.installWaitingUpdate)))
	}

	@Test
	internal func aPrivateWindowsClickGoesNowhere() async {
		var window = MainFeature.State(
			organization: IntegrationFeatureTests().fixture(),
			spaceID: IntegrationFeatureTests().fixture().spaces[0].id,
			isPrivate: true
		)
		window.waitingUpdate = .available
		let store = TestStore(initialState: window) { MainFeature() }
		await store.send(.ui(.installUpdate))
	}

	@Test
	internal func aWindowWithoutAWaitingUpdateSendsNothing() async {
		let organization = IntegrationFeatureTests().fixture()
		let store = TestStore(initialState: MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)) {
			MainFeature()
		}
		await store.send(.ui(.installUpdate))
	}

	// MARK: - The Arx menu

	@Test
	internal func theMenuItemReadsAsTheNextStep() {
		#expect(BrowserCommands.updateMenuTitle(for: nil) == String.localized(.appUI.menu.checkForUpdates))
		#expect(BrowserCommands.updateMenuTitle(for: Self.idle) == String.localized(.appUI.menu.checkForUpdates))
		#expect(BrowserCommands.updateMenuTitle(for: Self.found(.available)) == String.localized(.appUI.menu.installUpdate))
		#expect(BrowserCommands.updateMenuTitle(for: Self.found(.downloading)) == String.localized(.appUI.menu.installUpdate))
		#expect(BrowserCommands.updateMenuTitle(for: Self.readyToInstall) == String.localized(.appUI.menu.quitAndInstallUpdate))
		#expect(
			BrowserCommands.updateMenuTitle(for: .unavailable(.debugBuild)) == String.localized(.appUI.menu.checkForUpdates)
		)
	}
}
