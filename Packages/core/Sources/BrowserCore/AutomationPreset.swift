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

	/// Standard, and history, profiles, spaces and settings, file uploads, and the developer
	/// classes while developer mode is on. Asks before destructive actions.
	case extensive

	/// The same access as `extensive`, asking only for what every policy asks for.
	case full

	/// What a profile uses until the person chooses.
	public static let `default`: Self = .standard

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
			let everything: Set<AutomationCapability> = acting.union([.history, .browserAdmin, .files])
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

	/// The preset a client with these scopes follows: the most careful one among the profiles
	/// the scopes are in, so reaching one profile never brings more than another allows. Nil
	/// without a scope.
	public func preset(following scopes: [AutomationScope]) -> AutomationPreset? {
		Set(scopes.map(\.profileID)).map { preset(for: $0) }.min()
	}

	/// What a client that follows the presets holds with these scopes.
	public func presetGrant(
		following scopes: [AutomationScope],
		developerMode: Bool
	) -> AutomationPresetGrant {
		preset(following: scopes)?.grant(developerMode: developerMode) ?? .none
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
