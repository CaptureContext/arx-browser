import Foundation

/// The person's lasting or timed "don't ask again" for one client (DEV-1474), made from an
/// approval card's other options beside Allow once: Always on this site, in this space, in this
/// profile or everywhere the client has a grant, or Allow for a while in this profile.
///
/// A rule covers the client's requests at its tier or below, in its scope, and nothing else: it
/// never lifts the asks every policy keeps (uploads, a site permission, a dialog's accept, an
/// extension install, a download, a script, a password sign-in, taking a page into the
/// background) or a press that pays, sends, posts or deletes. It never reaches another client,
/// and a site, space or profile rule never another profile. Only the person makes one, on the
/// card; agents can't, as no preference key or `browser_settings` section reaches them.
public struct AutomationApprovalRule: Codable, Equatable, Hashable, Identifiable, Sendable {
	/// How much a rule lets through without asking: what the approved request could change.
	public enum Tier: String, Codable, CaseIterable, Comparable, Hashable, Sendable {
		/// Changes the browser or a site in a way the person can usually undo.
		case mutate

		/// Removes or closes something too.
		case destructive

		public init?(_ tier: AutomationRiskTier) {
			switch tier {
			case .mutate: self = .mutate
			case .destructive: self = .destructive
			case .read, .consequential: return nil
			}
		}

		public var riskTier: AutomationRiskTier {
			switch self {
			case .mutate: .mutate
			case .destructive: .destructive
			}
		}

		public static func < (lhs: Self, rhs: Self) -> Bool {
			lhs.riskTier < rhs.riskTier
		}
	}

	/// Where a rule holds.
	public enum Scope: Codable, Equatable, Hashable, Sendable {
		/// One exact origin, as `AutomationAllowance.origin(of:)` writes it, in one profile.
		case site(Profile.ID, origin: String)

		/// One space, which belongs to its profile.
		case space(Profile.ID, Space.ID)
		case profile(Profile.ID)

		/// Everywhere the client's own grant reaches.
		case everywhere

		public var kind: Kind {
			switch self {
			case .site: .site
			case .space: .space
			case .profile: .profile
			case .everywhere: .everywhere
			}
		}

		public var profileID: Profile.ID? {
			switch self {
			case let .site(profileID, _), let .space(profileID, _), let .profile(profileID): profileID
			case .everywhere: nil
			}
		}

		public var isValid: Bool {
			guard case let .site(_, origin) = self else { return true }
			return AutomationSignInRequest.canonicalOrigin(origin) == origin
		}

		public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
			case site
			case space
			case profile
			case everywhere
		}
	}

	/// How long Allow for lasts.
	public enum Period: Int, Codable, CaseIterable, Hashable, Sendable {
		case fifteenMinutes = 900
		case thirtyMinutes = 1800
		case oneHour = 3600
		case threeHours = 10800
		case sixHours = 21600
		case twelveHours = 43200
		case oneDay = 86400

		public var duration: Duration { .seconds(rawValue) }
		public var interval: TimeInterval { TimeInterval(rawValue) }
	}

	public static let maximumCount: Int = 256

	public var id: UUID
	public var clientID: UUID
	public var scope: Scope
	public var tier: Tier

	/// When a timed rule ends; nil for one that lasts until the person removes it.
	public var expiresAt: Date?
	public var createdAt: Date

	public init(
		id: UUID,
		clientID: UUID,
		scope: Scope,
		tier: Tier,
		expiresAt: Date? = nil,
		createdAt: Date
	) {
		self.id = id
		self.clientID = clientID
		self.scope = scope
		self.tier = tier
		self.expiresAt = expiresAt
		self.createdAt = createdAt
	}

	public func isCurrent(at date: Date) -> Bool {
		expiresAt.map { date < $0 } ?? true
	}

	/// Whether the rule is one this version keeps: a valid scope, and a timed rule no longer than
	/// the longest period.
	public var isValid: Bool {
		guard scope.isValid else { return false }
		guard let expiresAt else { return true }
		return expiresAt.timeIntervalSince(createdAt) <= Period.oneDay.interval + 60
	}

	/// Whether the rule lets `clientID`'s request at `tier`, in `context`, through without asking.
	public func covers(
		clientID: UUID,
		tier: AutomationRiskTier,
		in context: AutomationApprovalContext,
		at date: Date
	) -> Bool {
		guard
			self.clientID == clientID,
			isCurrent(at: date),
			let requested = Tier(tier),
			requested <= self.tier
		else { return false }

		switch scope {
		case .everywhere:
			return true
		case let .profile(profileID):
			return context.profileID == profileID
		case let .space(profileID, spaceID):
			return context.profileID == profileID && context.spaceID == spaceID
		case let .site(profileID, origin):
			return context.profileID == profileID && context.origin == origin
		}
	}
}

/// Where a request acts, as approval rules read it: its one profile, space and site, each nil
/// when it acts in none or in several.
public struct AutomationApprovalContext: Equatable, Hashable, Sendable {
	public var profileID: Profile.ID?
	public var spaceID: Space.ID?
	public var origin: String?

	public init(
		profileID: Profile.ID? = nil,
		spaceID: Space.ID? = nil,
		origin: String? = nil
	) {
		self.profileID = profileID
		self.spaceID = profileID == nil ? nil : spaceID
		self.origin = profileID == nil ? nil : origin
	}

	/// The scopes a card may offer here, narrowest first.
	public var scopes: [AutomationApprovalRule.Scope] {
		var scopes: [AutomationApprovalRule.Scope] = []
		guard let profileID else { return [.everywhere] }
		if let origin { scopes.append(.site(profileID, origin: origin)) }
		if let spaceID { scopes.append(.space(profileID, spaceID)) }
		scopes.append(.profile(profileID))
		scopes.append(.everywhere)
		return scopes
	}
}

extension AutomationOperation {
	/// Whether an approval rule may ever cover it, and so whether its card offers more than
	/// Allow once (DEV-1474). What every policy asks for, and what a temporary grant never
	/// covers, stays Allow once only; so does a press that pays, sends, posts or deletes, which
	/// keeps DEV-1466's Always on This Site instead.
	public var acceptsApprovalRule: Bool {
		guard !alwaysAsks, !ignoresTemporaryGrant, !asksInExtensionReview else { return false }
		return AutomationApprovalRule.Tier(riskTier) != nil
	}
}

extension AutomationPreferences {
	/// The client's current rule that lets this request through, if any.
	public func approvalRule(
		covering clientID: UUID,
		tier: AutomationRiskTier,
		in context: AutomationApprovalContext,
		at date: Date
	) -> AutomationApprovalRule? {
		approvalRules.first { $0.covers(clientID: clientID, tier: tier, in: context, at: date) }
	}

	/// Keeps a new rule, replacing one of the client's with the same scope and kind (lasting or
	/// timed) that it covers, and dropping the ones that ended. Past
	/// `AutomationApprovalRule.maximumCount`, the oldest go.
	public mutating func addApprovalRule(
		_ rule: AutomationApprovalRule,
		now: Date
	) {
		guard rule.isValid else { return }
		approvalRules.removeAll { existing in
			!existing.isCurrent(at: now)
			|| (
				existing.clientID == rule.clientID
				&& existing.scope == rule.scope
				&& (existing.expiresAt == nil) == (rule.expiresAt == nil)
				&& existing.tier <= rule.tier
			)
		}
		approvalRules.append(rule)
		if approvalRules.count > AutomationApprovalRule.maximumCount {
			approvalRules.removeFirst(approvalRules.count - AutomationApprovalRule.maximumCount)
		}
	}
}

/// What the person just allowed a client (DEV-1475), as `arx://events` tells that client in an
/// `accessGranted` event, and as Arx tells its own assistant: access classes it was refused, or
/// requests it no longer needs to wait on. Kept by the app for the client's helper, which records
/// the ones after its subscription began. Names nothing of another client's or another
/// profile's: a notice goes to its own client only, and names a profile only when it is one the
/// client reaches.
public struct AutomationGrantNotice: Codable, Equatable, Hashable, Sendable {
	public enum Scope: String, Codable, Hashable, Sendable {
		case site
		case space
		case profile

		/// The client's own access, everywhere it reaches.
		case everywhere
	}

	/// The most kept, newest last.
	public static let maximumKept: Int = 32

	/// Counts up across the app session, so a helper reads each once.
	public var sequence: UInt64
	public var clientID: UUID

	/// Access classes the client may now use there. Empty for an approvals-only notice.
	public var capabilities: [AutomationCapability]

	/// Requests up to this tier no longer wait for the person there. Nil when approvals didn't change.
	public var approvals: AutomationApprovalRule.Tier?
	public var scope: Scope

	/// The exact origin, for a site notice.
	public var site: String?
	public var profileID: Profile.ID?
	public var spaceID: Space.ID?

	/// When it ends; nil when it lasts until the person changes it.
	public var expiresAt: Date?

	/// The refused request this answers, when it answers one, so the agent knows which call to retry.
	public var refusedRequestID: UUID?
	public var time: Date

	public init(
		sequence: UInt64,
		clientID: UUID,
		capabilities: [AutomationCapability] = [],
		approvals: AutomationApprovalRule.Tier? = nil,
		scope: Scope,
		site: String? = nil,
		profileID: Profile.ID? = nil,
		spaceID: Space.ID? = nil,
		expiresAt: Date? = nil,
		refusedRequestID: UUID? = nil,
		time: Date
	) {
		self.sequence = sequence
		self.clientID = clientID
		self.capabilities = Array(Set(capabilities)).sorted()
		self.approvals = approvals
		self.scope = scope
		self.site = site
		self.profileID = profileID
		self.spaceID = spaceID
		self.expiresAt = expiresAt
		self.refusedRequestID = refusedRequestID
		self.time = time
	}

	/// The notice for a rule the person made on an approval card.
	public init(
		sequence: UInt64,
		rule: AutomationApprovalRule,
		time: Date
	) {
		let (scope, site, profileID, spaceID): (Scope, String?, Profile.ID?, Space.ID?) = switch rule.scope {
		case let .site(profileID, origin): (.site, origin, profileID, nil)
		case let .space(profileID, spaceID): (.space, nil, profileID, spaceID)
		case let .profile(profileID): (.profile, nil, profileID, nil)
		case .everywhere: (.everywhere, nil, nil, nil)
		}
		self.init(
			sequence: sequence,
			clientID: rule.clientID,
			approvals: rule.tier,
			scope: scope,
			site: site,
			profileID: profileID,
			spaceID: spaceID,
			expiresAt: rule.expiresAt,
			time: time
		)
	}

	/// What Arx tells its own assistant, in English like every agent-facing text: what it may do
	/// now, and the one next step.
	public var agentMessage: String {
		var granted: [String] = []
		if !capabilities.isEmpty {
			granted.append(capabilities.map(\.agentDescription).joined(separator: ", "))
		}
		if let approvals {
			granted.append(
				approvals == .mutate
				? "changes without asking each time"
				: "changes and removals without asking each time"
			)
		}
		let what = granted.joined(separator: ", and ")
		let place: String = switch scope {
		case .site: site.flatMap { URL(string: $0)?.host() }.map { " on " + $0 } ?? " on that site"
		case .space: " in that space"
		case .profile: " in that profile"
		case .everywhere: ""
		}
		let until = expiresAt.map { " until " + $0.formatted(.iso8601) } ?? ""
		return "Arx: the user allowed \(what)\(place)\(until). Retry the call that was refused or "
		+ "waiting, with a fresh operationID; read the page again first if it may have changed."
	}
}
