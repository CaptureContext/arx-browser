import Foundation

/// The person's lasting or timed "don't ask again" for one client (DEV-1474, DEV-1560), made from
/// an approval card's choices beside Allow once: always in this tab, on this site, in this space,
/// in this profile or wherever the client has a grant, or allow for a while in this profile.
///
/// A rule covers one kind of action (`Action`): ordinary changes at its tier or below, or one of
/// the actions every policy asks for (uploads, a site permission, a dialog's accept, taking a page
/// out of sight, a download, a script) or a press that pays, sends, posts, deletes or submits.
/// Allowing changes never allows uploads, and allowing sends never allows payments. A rule never
/// reaches another client, and a tab, site, space or profile rule never another profile. Only the
/// person makes one, on the card; agents can't, as no preference key or `browser_settings`
/// section reaches them. An extension install keeps its review and a password sign-in its own
/// per-site setting, so neither takes a rule.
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

	/// What a rule lets through: one kind of action, never another (DEV-1560).
	public enum Action: String, Codable, CaseIterable, Hashable, Sendable {
		/// Ordinary changes (clicks, typing, scrolling, organizing tabs, settings), up to the rule's tier.
		case changes

		/// Putting files on a page.
		case upload

		/// Allowing a site a permission that prompts.
		case sitePermission

		/// Accepting a page's dialog.
		case acceptDialog

		/// Taking a page out of the person's sight, or keeping an agent's pages after it leaves.
		case background

		case download
		case script

		/// Presses that pay, send, post, delete or do another last step (DEV-1008).
		case pay
		case send
		case post
		case delete
		case submit

		public init(_ consequence: AutomationConsequence.Kind) {
			switch consequence {
			case .pay: self = .pay
			case .send: self = .send
			case .post: self = .post
			case .delete: self = .delete
			case .submit: self = .submit
			}
		}

		/// A press Arx can't undo on the website, whose choices on the card carry a warning.
		public var isConsequential: Bool {
			switch self {
			case .pay, .send, .post, .delete, .submit: true
			case .changes, .upload, .sitePermission, .acceptDialog, .background, .download, .script: false
			}
		}
	}

	/// Where a rule holds.
	public enum Scope: Codable, Equatable, Hashable, Sendable {
		/// One tab while it shows one exact origin: it ends when the tab closes, and asks again on
		/// another site.
		case tab(Profile.ID, Tab.ID, origin: String)

		/// One exact origin, as `AutomationAllowance.origin(of:)` writes it, in one profile.
		case site(Profile.ID, origin: String)

		/// One space, which belongs to its profile.
		case space(Profile.ID, Space.ID)
		case profile(Profile.ID)

		/// Everywhere the client's own grant reaches.
		case everywhere

		public var kind: Kind {
			switch self {
			case .tab: .tab
			case .site: .site
			case .space: .space
			case .profile: .profile
			case .everywhere: .everywhere
			}
		}

		public var profileID: Profile.ID? {
			switch self {
			case let .tab(profileID, _, _), let .site(profileID, _), let .space(profileID, _), let .profile(profileID): profileID
			case .everywhere: nil
			}
		}

		public var isValid: Bool {
			switch self {
			case let .site(_, origin), let .tab(_, _, origin):
				AutomationSignInRequest.canonicalOrigin(origin) == origin
			case .space, .profile, .everywhere:
				true
			}
		}

		/// The tab a tab rule holds in.
		public var tabID: Tab.ID? {
			guard case let .tab(_, tabID, _) = self else { return nil }
			return tabID
		}

		public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
			case tab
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

	/// What the rule lets through; rules from before DEV-1560 are `changes`.
	public var action: Action

	/// How far `changes` reaches: changes, or changes and removals. Other actions ignore it.
	public var tier: Tier

	/// When a timed rule ends; nil for one that lasts until the person removes it.
	public var expiresAt: Date?
	public var createdAt: Date

	public init(
		id: UUID,
		clientID: UUID,
		scope: Scope,
		action: Action = .changes,
		tier: Tier,
		expiresAt: Date? = nil,
		createdAt: Date
	) {
		self.id = id
		self.clientID = clientID
		self.scope = scope
		self.action = action
		self.tier = tier
		self.expiresAt = expiresAt
		self.createdAt = createdAt
	}

	private enum CodingKeys: String, CodingKey {
		case id, clientID, scope, action, tier, expiresAt, createdAt
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.init(
			id: try values.decode(UUID.self, forKey: .id),
			clientID: try values.decode(UUID.self, forKey: .clientID),
			scope: try values.decode(Scope.self, forKey: .scope),
			action: try values.decodeIfPresent(Action.self, forKey: .action) ?? .changes,
			tier: try values.decode(Tier.self, forKey: .tier),
			expiresAt: try values.decodeIfPresent(Date.self, forKey: .expiresAt),
			createdAt: try values.decode(Date.self, forKey: .createdAt)
		)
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

	/// Whether the rule lets `clientID`'s `action` at `tier`, in `context`, through without asking.
	public func covers(
		clientID: UUID,
		action: Action = .changes,
		tier: AutomationRiskTier,
		in context: AutomationApprovalContext,
		at date: Date
	) -> Bool {
		guard
			self.clientID == clientID,
			self.action == action,
			isCurrent(at: date),
			let requested = Tier(tier),
			action != .changes || requested <= self.tier
		else { return false }

		switch scope {
		case let .tab(profileID, tabID, origin):
			return context.profileID == profileID && context.tabID == tabID && context.origin == origin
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

/// Where a request acts, as approval rules read it: its one profile, tab, space and site, each nil
/// when it acts in none or in several.
public struct AutomationApprovalContext: Equatable, Hashable, Sendable {
	public var profileID: Profile.ID?
	public var tabID: Tab.ID?
	public var spaceID: Space.ID?
	public var origin: String?

	public init(
		profileID: Profile.ID? = nil,
		tabID: Tab.ID? = nil,
		spaceID: Space.ID? = nil,
		origin: String? = nil
	) {
		self.profileID = profileID
		self.tabID = profileID == nil ? nil : tabID
		self.spaceID = profileID == nil ? nil : spaceID
		self.origin = profileID == nil ? nil : origin
	}

	/// The scopes a card may offer here, narrowest first.
	public var scopes: [AutomationApprovalRule.Scope] {
		var scopes: [AutomationApprovalRule.Scope] = []
		guard let profileID else { return [.everywhere] }
		if let tabID, let origin { scopes.append(.tab(profileID, tabID, origin: origin)) }
		if let origin { scopes.append(.site(profileID, origin: origin)) }
		if let spaceID { scopes.append(.space(profileID, spaceID)) }
		scopes.append(.profile(profileID))
		scopes.append(.everywhere)
		return scopes
	}
}

extension AutomationOperation {
	/// The one kind of action a rule for it covers, before any press it makes; nil for one no rule
	/// may cover: a read, an extension install (its review shows what each extension asks for)
	/// and a password sign-in (Arx's own per-site setting decides).
	public var approvalAction: AutomationApprovalRule.Action? {
		guard AutomationApprovalRule.Tier(riskTier) != nil, !asksInExtensionReview else { return nil }
		switch self {
		case let .form(request) where request.kind == .upload: return .upload
		case let .dialog(request) where request.action == .accept: return .acceptDialog
		case let .command(command) where command.action == .sendToBackground || command.action == .keepBackground:
			return .background
		case let .command(command) where command.action == .startDownload: return .download
		case let .settings(request) where request.change?.edit.grantsSitePermission == true: return .sitePermission
		case .script: return .script
		case .passwordSignIn: return nil
		default: return .changes
		}
	}

	/// The kinds of action rules must cover for it to run without asking (DEV-1560): its own,
	/// and each press it makes. A single press is what a click or a keypress does, so its kind
	/// stands for the change; a batch's other steps still need `changes`. Nil when no rule may
	/// cover it.
	public func approvalActions(
		presses: [AutomationConsequence.Kind]
	) -> Set<AutomationApprovalRule.Action>? {
		guard let action = approvalAction else { return nil }
		let pressed = Set(presses.map(AutomationApprovalRule.Action.init))
		if pressed.isEmpty { return [action] }
		if action == .changes, !isBatch { return pressed }
		return pressed.union([action])
	}

	/// Whether an approval rule may ever cover it, and so whether its card offers more than
	/// Allow once (DEV-1474, DEV-1560).
	public var acceptsApprovalRule: Bool {
		approvalAction != nil
	}
}

extension AutomationPreferences {
	/// The client's current rule that lets this request through, if any.
	public func approvalRule(
		covering clientID: UUID,
		action: AutomationApprovalRule.Action = .changes,
		tier: AutomationRiskTier,
		in context: AutomationApprovalContext,
		at date: Date
	) -> AutomationApprovalRule? {
		approvalRules.first { $0.covers(clientID: clientID, action: action, tier: tier, in: context, at: date) }
	}

	/// Whether the client's current rules cover every one of `actions` here: one rule each,
	/// never one kind standing in for another.
	public func approvalRulesCover(
		_ actions: Set<AutomationApprovalRule.Action>,
		clientID: UUID,
		tier: AutomationRiskTier,
		in context: AutomationApprovalContext,
		at date: Date
	) -> Bool {
		!actions.isEmpty && actions.allSatisfy { action in
			approvalRule(covering: clientID, action: action, tier: tier, in: context, at: date) != nil
		}
	}

	/// Keeps a new rule, replacing one of the client's with the same scope, action and kind
	/// (lasting or timed) that it covers, and dropping the ones that ended, tab rules of tabs no
	/// longer open among them. Past `AutomationApprovalRule.maximumCount`, the oldest go.
	public mutating func addApprovalRule(
		_ rule: AutomationApprovalRule,
		openTabs: Set<Tab.ID>? = nil,
		now: Date
	) {
		guard rule.isValid else { return }
		approvalRules.removeAll { existing in
			!existing.isCurrent(at: now)
			|| existing.scope.tabID.map { tabID in openTabs.map { !$0.contains(tabID) } ?? false } == true
			|| (
				existing.clientID == rule.clientID
				&& existing.scope == rule.scope
				&& existing.action == rule.action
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
		case tab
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

	/// The kind of action those requests are (DEV-1560): `changes` up to `approvals`, or one the
	/// person allowed on its own, such as `upload`. Nil for notices before it, which were changes.
	public var action: AutomationApprovalRule.Action?
	public var scope: Scope

	/// The tab, for a tab notice: until it closes or goes to another site.
	public var tabID: UUID?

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
		action: AutomationApprovalRule.Action? = nil,
		scope: Scope,
		tabID: UUID? = nil,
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
		self.action = approvals == nil ? nil : action
		self.scope = scope
		self.tabID = scope == .tab ? tabID : nil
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
		case let .tab(profileID, _, origin): (.tab, origin, profileID, nil)
		case let .site(profileID, origin): (.site, origin, profileID, nil)
		case let .space(profileID, spaceID): (.space, nil, profileID, spaceID)
		case let .profile(profileID): (.profile, nil, profileID, nil)
		case .everywhere: (.everywhere, nil, nil, nil)
		}
		self.init(
			sequence: sequence,
			clientID: rule.clientID,
			approvals: rule.tier,
			action: rule.action,
			scope: scope,
			tabID: rule.scope.tabID?.rawValue,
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
			granted.append((action ?? .changes).agentDescription(approvals) + " without asking each time")
		}
		let what = granted.joined(separator: ", and ")
		let place: String = switch scope {
		case .tab: " in that tab while it stays on its site"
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

extension AutomationApprovalRule.Action {
	/// What the action is, in English for agents.
	public func agentDescription(_ tier: AutomationApprovalRule.Tier) -> String {
		switch self {
		case .changes: tier == .mutate ? "changes" : "changes and removals"
		case .upload: "file uploads"
		case .sitePermission: "allowing sites a permission"
		case .acceptDialog: "accepting page dialogs"
		case .background: "taking pages into the background"
		case .download: "downloads"
		case .script: "scripts"
		case .pay: "presses that pay"
		case .send: "presses that send"
		case .post: "presses that post"
		case .delete: "presses that delete"
		case .submit: "presses that submit"
		}
	}
}
