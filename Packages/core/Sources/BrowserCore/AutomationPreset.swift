import Foundation

/// A named grant for agents (DEV-1421): a set of access classes and an approval policy, from the
/// most careful to the least. Settings holds one for all profiles and an optional one per
/// profile; a client that follows the presets holds what they give for the profiles it reaches.
///
/// No preset changes what asks under every policy: a consequential action, each uploaded file,
/// an accepted page dialog, a site permission and an extension install.
public enum AutomationPreset: String, Codable, CaseIterable, Comparable, Hashable, Sendable {
	/// Looks and answers: the inventory, page content and screenshots. Nothing to approve.
	case readOnly

	/// Read only, and acts on pages, organizes tabs, downloads and hands sign-ins over, asking
	/// before every change.
	case askFirst

	/// The same access as `askFirst`, asking only before destructive actions.
	case standard

	/// Standard, and history, profiles, spaces and settings, file uploads, page recordings, saving
	/// files (DEV-1461), and the developer classes while developer mode is on. Asks before
	/// destructive actions.
	case extensive

	/// The same access as `extensive`, asking only for what every policy asks for.
	case full

	/// What a profile uses until the person chooses.
	public static let `default`: Self = .standard

	/// Which presets are also a ceiling for a grant set by hand (DEV-1428).
	public enum HandMadeGrantCeiling: Equatable, Sendable {
		/// None: a hand-made grant is exactly what the person set.
		case none

		/// A profile's own preset, chosen in that profile's settings. The preset for all profiles
		/// stays what clients that follow the presets get, so one trusted client can hold more
		/// than the rest, and a grant made before presets keeps working as it did.
		case profilesOwnPreset

		/// Every profile's preset in force, the one for all profiles included.
		case everyPreset
	}

	/// The one switch for the cap on hand-made grants: `AutomationPreferences.handMadeCeiling`
	/// is its only reader. A client that follows the presets gets each profile's preset
	/// whatever this says, since that is what following is.
	public static let handMadeGrantCeiling: HandMadeGrantCeiling = .profilesOwnPreset

	/// From the most careful to the least: each preset allows everything the one before it does
	/// and asks no more often.
	public static func < (lhs: Self, rhs: Self) -> Bool {
		let order: [Self] = allCases
		return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
	}

	/// The classes developer mode gates, which a preset holds only while it is on.
	public static let developerCapabilities: Set<AutomationCapability> = [.devtools, .networkDetails, .script]

	public func capabilities(developerMode: Bool) -> Set<AutomationCapability> {
		let reading: Set<AutomationCapability> = [.read, .screenshots, .pageContent]
		let acting: Set<AutomationCapability> = reading.union([.interact, .organize, .downloads, .signIn])
		switch self {
		case .readOnly:
			return reading

		case .askFirst, .standard:
			return acting

		case .extensive, .full:
			let everything: Set<AutomationCapability> = acting.union([.history, .browserAdmin, .files, .recording, .saveFiles])
			return developerMode ? everything.union(Self.developerCapabilities) : everything
		}
	}

	/// Read only has nothing to approve, so it keeps the most careful policy.
	public var approvalPolicy: AutomationApprovalPolicy {
		switch self {
		case .readOnly, .askFirst: .alwaysAsk
		case .standard, .extensive: .destructiveOnly
		case .full: .never
		}
	}

	public func grant(developerMode: Bool) -> AutomationPresetGrant {
		.init(capabilities: capabilities(developerMode: developerMode), approvalPolicy: approvalPolicy)
	}

	/// The preset a stored grant equals with developer mode as it is now, or nil for a hand-made
	/// one, which Settings shows as Custom. Read only matches on its classes alone, since a policy
	/// has nothing to decide for reads.
	public static func matching(
		capabilities: Set<AutomationCapability>,
		approvalPolicy: AutomationApprovalPolicy,
		developerMode: Bool
	) -> Self? {
		allCases.first { preset in
			guard preset.capabilities(developerMode: developerMode) == capabilities else { return false }
			return preset == .readOnly || preset.approvalPolicy == approvalPolicy
		}
	}
}

/// What a preset, or the presets of several profiles, give a client.
public struct AutomationPresetGrant: Equatable, Hashable, Sendable {
	public var capabilities: Set<AutomationCapability>
	public var approvalPolicy: AutomationApprovalPolicy

	public init(
		capabilities: Set<AutomationCapability>,
		approvalPolicy: AutomationApprovalPolicy
	) {
		self.capabilities = capabilities
		self.approvalPolicy = approvalPolicy
	}

	/// What a client that reaches no profile holds: the grant of a new client.
	public static let none: Self = .init(capabilities: [], approvalPolicy: .alwaysAsk)

	/// This grant under a ceiling: the classes both hold, and the more careful of the two
	/// policies.
	public func capped(by ceiling: Self) -> Self {
		.init(
			capabilities: capabilities.intersection(ceiling.capabilities),
			approvalPolicy: approvalPolicy.moreCareful(than: ceiling.approvalPolicy)
		)
	}
}

extension AutomationApprovalPolicy {
	/// The policy that asks more often of the two.
	public func moreCareful(than other: Self) -> Self {
		let order: [Self] = [.alwaysAsk, .destructiveOnly, .never]
		return (order.firstIndex(of: self) ?? 0) <= (order.firstIndex(of: other) ?? 0) ? self : other
	}
}

/// One profile's own preset, in place of the one for all profiles.
public struct AutomationProfilePreset: Codable, Equatable, Hashable, Sendable {
	public var profileID: Profile.ID
	public var preset: AutomationPreset

	public init(
		profileID: Profile.ID,
		preset: AutomationPreset
	) {
		self.profileID = profileID
		self.preset = preset
	}
}

extension AutomationScope {
	/// The profile the scope is in.
	public var profileID: Profile.ID {
		switch self {
		case let .profile(id): id
		case let .space(_, profileID): profileID
		case let .tab(_, profileID, _): profileID
		}
	}
}

extension AutomationClient {
	/// The preset the client's own grant equals, or nil for Custom.
	public func matchingPreset(developerMode: Bool) -> AutomationPreset? {
		AutomationPreset.matching(
			capabilities: capabilities,
			approvalPolicy: approvalPolicy,
			developerMode: developerMode
		)
	}
}

extension AutomationPreferences {
	/// The profile's own preset, or nil while it uses the one for all profiles.
	public func presetOverride(for profileID: Profile.ID) -> AutomationPreset? {
		profilePresets.first { $0.profileID == profileID }?.preset
	}

	/// The preset in force for a profile.
	public func preset(for profileID: Profile.ID) -> AutomationPreset {
		presetOverride(for: profileID) ?? preset
	}

	/// Sets or clears a profile's own preset.
	public mutating func setPresetOverride(
		_ override: AutomationPreset?,
		for profileID: Profile.ID
	) {
		profilePresets.removeAll { $0.profileID == profileID }
		if let override { profilePresets.append(.init(profileID: profileID, preset: override)) }
	}

	/// The widest preset among the profiles these scopes are in, or nil without a scope. It is
	/// what a client that follows the presets stores as its own grant: everything it may do in
	/// some profile. What it may do in one profile is `grant(of:in:developerMode:)`.
	public func widestPreset(reaching scopes: [AutomationScope]) -> AutomationPreset? {
		Set(scopes.map(\.profileID)).map { preset(for: $0) }.max()
	}

	/// What a client that follows the presets stores with these scopes.
	public func presetGrant(
		following scopes: [AutomationScope],
		developerMode: Bool
	) -> AutomationPresetGrant {
		widestPreset(reaching: scopes)?.grant(developerMode: developerMode) ?? .none
	}

	/// The preset that caps a grant set by hand in a profile, or nil where none does.
	public func handMadeCeiling(for profileID: Profile.ID) -> AutomationPreset? {
		switch AutomationPreset.handMadeGrantCeiling {
		case .none: nil
		case .profilesOwnPreset: presetOverride(for: profileID)
		case .everyPreset: preset(for: profileID)
		}
	}

	/// The preset that limits `client` in a profile: the profile's preset for a client that
	/// follows the presets, and `handMadeCeiling(for:)` for a grant set by hand.
	private func ceiling(
		of client: AutomationClient,
		in profileID: Profile.ID
	) -> AutomationPreset? {
		client.followsPresets ? preset(for: profileID) : handMadeCeiling(for: profileID)
	}

	/// What a client may do in these profiles at once (DEV-1428): its own stored grant under
	/// each profile's ceiling. This is the one resolver every check goes through.
	///
	/// - One profile: the profile the thing acted on is in.
	/// - Several: an action that touches them all, such as a move or a batch, which each must
	///   allow.
	/// - None: something app-wide that names no profile, such as the inventory, app settings or
	///   creating a profile. It gets the most careful result among the profiles the client's
	///   scopes reach.
	///
	/// A ceiling caps by what its preset allows with developer mode on. Developer mode is its own
	/// check: a developer class the profile allows answers `developerModeRequired` while it is
	/// off, not `deniedByProfile`. A follower's stored grant already leaves those classes out
	/// then, so `developerMode` changes nothing here; it stays for the callers' symmetry.
	public func grant(
		of client: AutomationClient,
		in profiles: Set<Profile.ID>,
		developerMode: Bool
	) -> AutomationPresetGrant {
		let own = AutomationPresetGrant(capabilities: client.capabilities, approvalPolicy: client.approvalPolicy)
		let profiles: Set<Profile.ID> = profiles.isEmpty ? Set(client.scopes.map(\.profileID)) : profiles
		return profiles
			.compactMap { ceiling(of: client, in: $0) }
			.reduce(own) { $0.capped(by: $1.grant(developerMode: true)) }
	}

	/// The client as the checks of an action in these profiles see it: the same client, holding
	/// `grant(of:in:developerMode:)`. Its scopes, revision and identity are untouched.
	public func client(
		_ client: AutomationClient,
		in profiles: Set<Profile.ID>,
		developerMode: Bool
	) -> AutomationClient {
		let grant = grant(of: client, in: profiles, developerMode: developerMode)
		var client = client
		client.capabilities = grant.capabilities
		client.approvalPolicy = grant.approvalPolicy
		return client
	}

	/// Everything the client may do in at least one profile it reaches: its own grant under the
	/// widest of their ceilings, and all of it when one of them has none. The tools it is
	/// offered come from this, so a tool shows when some profile allows it, and a call against a
	/// profile that doesn't is refused there.
	public func widestGrant(
		of client: AutomationClient,
		developerMode: Bool
	) -> AutomationPresetGrant {
		let own = AutomationPresetGrant(capabilities: client.capabilities, approvalPolicy: client.approvalPolicy)
		let ceilings: [AutomationPreset?] = Set(client.scopes.map(\.profileID)).map { ceiling(of: client, in: $0) }
		guard let widest = ceilings.compactMap(\.self).max(), !ceilings.contains(nil) else { return own }
		return .init(
			capabilities: own.capabilities.intersection(widest.capabilities(developerMode: true)),
			approvalPolicy: own.approvalPolicy
		)
	}

	/// What the client may do in each profile it reaches, and app-wide. When this changes, what
	/// was approved or released under the old value no longer stands, whether or not the stored
	/// grant changed: a profile's preset can get more careful under a client that stays as wide
	/// elsewhere.
	public func grantsByProfile(
		of client: AutomationClient,
		developerMode: Bool
	) -> [Profile.ID?: AutomationPresetGrant] {
		var grants: [Profile.ID?: AutomationPresetGrant] = [nil: grant(of: client, in: [], developerMode: developerMode)]
		for profileID in Set(client.scopes.map(\.profileID)) {
			grants[profileID] = grant(of: client, in: [profileID], developerMode: developerMode)
		}
		return grants
	}

	/// What the MCP helper lists tools from. Developer classes stay listed while the client
	/// holds them, as before: the tools answer `developerModeRequired` while it is off.
	public func grantSummary(for client: AutomationClient) -> AutomationGrantSummary {
		var summary = AutomationGrantSummary(client)
		// A class the person allowed on a site lists its tools too, so the agent can call them
		// there; elsewhere the call is refused as before (DEV-1459).
		let allowed = allowances
			.filter { $0.clientID == client.id }
			.reduce(into: Set<AutomationCapability>()) { $0.formUnion($1.capabilities) }
		summary.capabilities = widestGrant(of: client, developerMode: true).capabilities.union(allowed).sorted()
		return summary
	}

	/// The reached profiles whose preset gives the client less than its own grant, with that
	/// preset, in the order given. Settings names them in the client's row.
	public func cappingProfiles(
		of client: AutomationClient,
		among profiles: [Profile.ID],
		developerMode: Bool
	) -> [AutomationProfilePreset] {
		let own = AutomationPresetGrant(capabilities: client.capabilities, approvalPolicy: client.approvalPolicy)
		let reached = Set(client.scopes.map(\.profileID))
		return profiles.filter(reached.contains).compactMap { profileID in
			guard
				let ceiling = ceiling(of: client, in: profileID),
				grant(of: client, in: [profileID], developerMode: developerMode) != own
			else { return nil }
			return .init(profileID: profileID, preset: ceiling)
		}
	}

	/// Keeps every client set to reach all profiles holding a whole-profile scope for each of
	/// `profiles`, so one created later is included, with a new grant revision when it gains one.
	/// Private windows have no profile here and are never included.
	public func reachingAllProfiles(
		_ profiles: [Profile.ID],
		makeID: () -> UUID = UUID.init
	) -> Self {
		var preferences = self
		for index in preferences.clients.indices where preferences.clients[index].reachesAllProfiles {
			let scopes = preferences.clients[index].scopes.reachingAllProfiles(profiles)
			guard scopes != preferences.clients[index].scopes else { continue }

			preferences.clients[index].scopes = scopes
			preferences.clients[index].grantRevision = makeID()
		}
		return preferences
	}

	/// Whether a client that follows the presets stores something other than what they give
	/// now, or one given all profiles lacks one of `profiles`. Either is put right by
	/// `reachingAllProfiles` and `applyingPresets`.
	public func needsPresetReconciliation(
		of client: AutomationClient,
		profiles: [Profile.ID],
		developerMode: Bool
	) -> Bool {
		if client.reachesAllProfiles, client.scopes.reachingAllProfiles(profiles) != client.scopes { return true }
		guard client.followsPresets else { return false }

		let grant = presetGrant(following: client.scopes, developerMode: developerMode)
		return client.capabilities != grant.capabilities || client.approvalPolicy != grant.approvalPolicy
	}

	/// Gives every client that follows the presets what they give now, with a new grant revision
	/// for each one that changed. A hand-made grant is never touched.
	public func applyingPresets(
		developerMode: Bool,
		makeID: () -> UUID = UUID.init
	) -> Self {
		var preferences = self
		for index in preferences.clients.indices where preferences.clients[index].followsPresets {
			let client = preferences.clients[index]
			let grant = presetGrant(following: client.scopes, developerMode: developerMode)
			guard client.capabilities != grant.capabilities || client.approvalPolicy != grant.approvalPolicy
			else { continue }

			preferences.clients[index].capabilities = grant.capabilities
			preferences.clients[index].approvalPolicy = grant.approvalPolicy
			preferences.clients[index].grantRevision = makeID()
		}
		return preferences
	}
}

extension AutomationPreferences {
	/// Moves preferences an earlier version saved to per-profile presets (DEV-1428) without
	/// widening anyone. Before, a client that followed the presets held the most careful preset
	/// among the profiles it reached, everywhere. Now it would hold each profile's own, which is
	/// wider in the less careful ones. Each follower that would gain anywhere keeps exactly what it
	/// held, as access of its own (Custom), until the person puts it back on From Settings.
	/// Access set by hand only narrows, where a profile has its own preset, and stays as it is.
	///
	/// Returns the clients taken off the presets. Run once: it sets `presetsApplyPerProfile`.
	public func migratingToPerProfilePresets(developerMode: Bool) -> (preferences: Self, keptAsTheyWere: [UUID]) {
		guard !presetsApplyPerProfile else { return (self, []) }

		var preferences = self
		preferences.presetsApplyPerProfile = true
		var kept: [UUID] = []
		for index in preferences.clients.indices where preferences.clients[index].followsPresets {
			let old = preferences.clients[index]
			let before = AutomationPresetGrant(capabilities: old.capabilities, approvalPolicy: old.approvalPolicy)

			// What it would hold now, in each profile it reaches.
			var now = old
			let grant = presetGrant(following: old.scopes, developerMode: developerMode)
			now.capabilities = grant.capabilities
			now.approvalPolicy = grant.approvalPolicy
			let gains = Set(old.scopes.map(\.profileID)).contains { profileID in
				let there = self.grant(of: now, in: [profileID], developerMode: developerMode)
				return !there.capabilities.isSubset(of: before.capabilities)
				|| there.approvalPolicy.moreCareful(than: before.approvalPolicy) != there.approvalPolicy
			}
			guard gains else { continue }

			preferences.clients[index].followsPresets = false
			kept.append(old.id)
		}
		return (preferences, kept)
	}
}

extension [AutomationScope] {
	/// These scopes with a whole-profile one for each of `profiles`. The space and tab scopes
	/// those cover are dropped, as they add nothing, so the list stays within the 128 a client
	/// may hold; a profile that still wouldn't fit is left out rather than saved invalid.
	public func reachingAllProfiles(_ profiles: [Profile.ID]) -> Self {
		let missing = profiles.filter { !contains(.profile($0)) }
		guard !missing.isEmpty else { return self }

		let covered = Set(profiles)
		let kept = filter { scope in
			if case .profile = scope { return true }
			return !covered.contains(scope.profileID)
		}
		return Array((kept + missing.map(AutomationScope.profile)).prefix(128))
	}
}

extension AutomationOperation {
	/// Every tab, space, folder, profile, window, archived tab or download the operation names:
	/// what it acts on and where it puts it. The profiles these are in decide which presets
	/// apply (DEV-1428). Empty for an operation that names nothing, which is app-wide.
	public var namedItemIDs: [UUID] {
		switch self {
		// Saving a file names no tab, space or profile: it's app-wide (DEV-1461).
		case .inventory, .data, .link, .saveFile:
			return []

		case let .command(command):
			// A new profile is in none of the existing ones: its target only stands in, so the
			// command is app-wide and every reached profile must allow it.
			if command.action == .createProfile { return [] }

			let optional: [UUID?] = [command.destinationID, command.sourceTabID, command.windowID, command.presentationID]
			return [command.targetID] + optional.compactMap(\.self) + (command.splitTabs ?? []).map(\.id)

		case .capture, .record, .inspect, .wait, .pdf, .findInPage, .dialog, .script, .click, .form, .scroll:
			return pageTargets

		case let .signIn(request):
			return request.targetID.map { [$0] } ?? []

		case let .load(request):
			return [request.targetID]

		case let .logs(request):
			return [request.targetID]

		case let .passwordSignIn(request):
			return [request.targetID]

		case let .person(request):
			return request.targetID.map { [$0] } ?? []

		case let .media(request):
			return request.targetID.map { [$0] } ?? []

		case let .settings(request):
			switch request.kind {
			case let .read(_, profileID): return profileID.map { [$0] } ?? []
			// Its answer carries the app-wide Air Traffic Control rules, whatever space it starts from.
			case .testRoute: return []
			case let .change(change): return change.edit.profileID.map { [$0] } ?? []
			}

		case let .batch(plan):
			return plan.steps.flatMap(\.namedItemIDs)
		}
	}
}
