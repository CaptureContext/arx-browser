import AppUI
import AppUpdaterClient
import MainFeature
import SettingsFeature
import _ComposableArchitecture

/// The sidebar footer's Update button (DEV-1437). SettingsFeature follows Sparkle; every
/// ordinary browser window shows a waiting update from it, and the button's click goes back to
/// Settings' updater, which quits to install a downloaded update or shows a found one in
/// Sparkle's window. Private windows and Little Arx never show it.
@Reducer
internal struct UpdateButtonPresentation {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	internal init() {}

	internal var body: some ReducerOf<Self> {
		Pullback(\.settings.updates.event.updatesChanged) { state, status in
			state.showWaitingUpdate(status.sidebarUpdateStage)
			return .none
		}

		WindowDelegate(\.installUpdate) { _, _, _ in
			.send(.settings(.updates(.ui(.installWaitingUpdate))))
		}
	}
}

extension AppUpdaterClient.Status {
	/// What the sidebar's Update button shows: nothing unless an update waits in a build that
	/// updates.
	internal var sidebarUpdateStage: SidebarUpdateStage? {
		guard hasWaitingUpdate
		else { return nil }

		if isReadyToInstall { return .readyToInstall }
		switch foundUpdate {
		case .downloading: return .downloading
		case .available, .downloaded, nil: return .available
		}
	}
}

extension AppFeature.State {
	/// The main window and every ordinary window show `stage`; private windows show nothing.
	internal mutating func showWaitingUpdate(_ stage: SidebarUpdateStage?) {
		let mainShown: SidebarUpdateStage? = main.isPrivate ? nil : stage
		if main.waitingUpdate != mainShown { main.waitingUpdate = mainShown }
		for id in windows.ids {
			let shown: SidebarUpdateStage? = windows[id: id]?.isPrivate == true ? nil : stage
			if windows[id: id]?.waitingUpdate != shown { windows[id: id]?.waitingUpdate = shown }
		}
	}

	/// The update a new ordinary window opens with.
	internal var waitingUpdateStage: SidebarUpdateStage? {
		settings.updates.status?.sidebarUpdateStage
	}
}
