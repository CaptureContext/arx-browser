import BrowserCore
import Foundation
import _ComposableArchitecture

// Agent permission presets (DEV-1421). Settings holds a preset for all profiles and an optional
// one per profile; a client that follows them holds the most careful preset among the profiles
// its scopes reach, written into the same stored grant every check reads. A hand-made grant is
// never changed here.

extension AppFeature.State {
	/// Gives every client that follows the presets what they give now. The clients that changed
	/// get a new grant revision at once, and the event ends what was bound to the old one.
	internal mutating func applyAgentPresets() -> Effect<AppFeature.Action> {
		@Dependency(\.uuid)
		var uuid

		let updated: AutomationPreferences = automationPreferences.applyingPresets(
			developerMode: settings.general.developerModeEnabled,
			makeID: { uuid() }
		)
		let changed: [UUID] = zip(automationPreferences.clients, updated.clients)
			.filter { $0.grantRevision != $1.grantRevision }
			.map(\.0.id)
		guard !changed.isEmpty else { return .none }

		automationPreferences = updated
		return .send(.automation(.event(.presetGrantsChanged(changed))))
	}

	/// Extensive and Full hold the developer classes only while developer mode is on, so
	/// turning it on or off gives the clients that follow them a new grant.
	internal mutating func reconcileAgentPresetsWithDeveloperMode() -> Effect<AppFeature.Action> {
		guard main.developerModeEnabled != settings.general.developerModeEnabled else { return .none }
		return applyAgentPresets()
	}
}
