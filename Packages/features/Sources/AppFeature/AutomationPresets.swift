import BrowserCore
import Foundation
import _ComposableArchitecture

// Agent permission presets (DEV-1421). Settings holds a preset for all profiles and an optional
// one per profile. A client that follows them stores the widest preset among the profiles its
// scopes reach; a hand-made grant is never changed here. What either may do in one profile is
// its stored grant under that profile's preset, which `AutomationProfileGrants.swift` resolves
// for every check (DEV-1428).

extension AppFeature.State {
	/// Gives every client that follows the presets what they give now. The clients that changed
	/// get a new grant revision at once, and the event ends what was bound to the old one.
	///
	/// `previous` and `developerModeWas` are the presets and developer mode before the change
	/// that led here. A client whose stored grant stays the same can still get less in one
	/// profile, a hand-made grant included; it gets a new revision too, so an approval given
	/// under the old preset doesn't run under the new one.
	///
	/// `only` limits the update to those clients; the rest stay exactly as they are.
	/// Once, for preferences an earlier version saved (DEV-1428): no client gains access from the
	/// update. It compares with the grants as they were saved, so it runs before anything rewrites
	/// the clients that follow the presets: every path that does calls it first. True when it ran;
	/// the caller saves.
	@discardableResult
	internal mutating func migrateAgentPresetsIfNeeded() -> Bool {
		guard !automationPreferences.presetsApplyPerProfile else { return false }

		// Under developer mode as Settings has it, which the saved grants were made under.
		automationPreferences = automationPreferences.migratingToPerProfilePresets(
			developerMode: settings.general.developerModeEnabled
		).preferences
		return true
	}

	internal mutating func applyAgentPresets(
		since previous: AutomationPreferences? = nil,
		developerModeWas: Bool? = nil,
		only: Set<UUID>? = nil
	) -> Effect<AppFeature.Action> {
		@Dependency(\.uuid)
		var uuid

		migrateAgentPresetsIfNeeded()

		// A client given all profiles gets its scope for a new one first, then its grant.
		var updated: AutomationPreferences = automationPreferences
			.reachingAllProfiles(workspace.profiles.map(\.id), makeID: { uuid() })
			.applyingPresets(developerMode: settings.general.developerModeEnabled, makeID: { uuid() })
		if let only {
			for index in updated.clients.indices where !only.contains(updated.clients[index].id) {
				if let kept = automationPreferences.clients.first(where: { $0.id == updated.clients[index].id }) {
					updated.clients[index] = kept
				}
			}
		}
		let before: AutomationPreferences = previous ?? automationPreferences
		for index in updated.clients.indices {
			let client = updated.clients[index]
			guard
				let old = before.clients.first(where: { $0.id == client.id }),
				client.grantRevision == old.grantRevision
			else { continue }

			let was = before.grantsByProfile(
				of: old,
				developerMode: developerModeWas ?? settings.general.developerModeEnabled
			)
			let now = updated.grantsByProfile(of: client, developerMode: settings.general.developerModeEnabled)
			if was != now { updated.clients[index].grantRevision = uuid() }
		}
		let changed: [UUID] = zip(automationPreferences.clients, updated.clients)
			.filter { $0.grantRevision != $1.grantRevision }
			.map(\.0.id)
		guard !changed.isEmpty, (try? updated.validate()) != nil else { return .none }

		// A 15-minute pass was given under the old presets: it ends with them wherever a profile
		// the client already reached now gives it something else, as Stop ends it. A profile it
		// only gains, such as one created under All profiles, leaves the pass alone, and so does
		// a headless run's grant, which lasts for the run.
		@Dependency(\.date.now)
		var now
		for index in updated.clients.indices where changed.contains(updated.clients[index].id) {
			let client = updated.clients[index]
			guard
				case .temporary = automation.mutationGrant(for: client, now: now),
				let old = before.clients.first(where: { $0.id == client.id })
			else { continue }

			let was = before.grantsByProfile(of: old, developerMode: developerModeWas ?? settings.general.developerModeEnabled)
			let grants = updated.grantsByProfile(of: client, developerMode: settings.general.developerModeEnabled)
			if was.contains(where: { profile, grant in grants[profile].map { $0 != grant } ?? false }) {
				updated.clients[index].mutationGrantUntil = nil
			}
		}

		automationPreferences = updated

		// What the presets now give that they didn't is news each client can act on (DEV-1475).
		noteAutomationWidening(from: before, developerModeWas: developerModeWas, clients: Set(changed), now: now)
		return .send(.automation(.event(.presetGrantsChanged(changed))))
	}

	/// Extensive and Full hold the developer classes only while developer mode is on, so
	/// turning it on or off gives the clients that follow them a new grant.
	internal mutating func reconcileAgentPresetsWithDeveloperMode() -> Effect<AppFeature.Action> {
		guard main.developerModeEnabled != settings.general.developerModeEnabled else { return .none }
		return applyAgentPresets(developerModeWas: main.developerModeEnabled)
	}

	/// Keeps what the presets promise true without waiting for a Settings edit: a profile created
	/// after a client was given all profiles is one of them, and a client that follows the
	/// presets stores what they give now, whichever version of Arx saved it.
	///
	/// A client with a request in flight, or a reply not yet released, waits until it is: the
	/// new grant revision would otherwise refuse that request, such as the one that just created
	/// the profile.
	internal mutating func reconcileAgentProfiles() -> Effect<AppFeature.Action> {
		if migrateAgentPresetsIfNeeded() { return .merge(saveWorkspace(), reconcileAgentProfiles()) }

		let clients = automationPreferences.clients
		guard clients.contains(where: { $0.followsPresets || $0.reachesAllProfiles }) else { return .none }

		// A reply still on its way is checked against the stored client as the host releases it.
		let profiles = workspace.profiles.map(\.id)
		let busy = Set(automation.pending.values.map(\.request.clientID))
			.union(automation.unreleasedReplies.map(\.clientID))
		let behind: Set<UUID> = Set(clients.filter { client in
			!busy.contains(client.id)
			&& automationPreferences.needsPresetReconciliation(
				of: client,
				profiles: profiles,
				developerMode: settings.general.developerModeEnabled
			)
		}.map(\.id))
		guard !behind.isEmpty else { return .none }

		// Only those: a busy client waits for its own turn.
		return .merge(applyAgentPresets(only: behind), saveWorkspace())
	}
}
