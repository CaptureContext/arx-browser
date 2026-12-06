import BrowserCore
import Foundation
import MainFeature

// The approval card's other options beside Allow once (DEV-1474), and what Arx tells a client
// when the person allows it more (DEV-1475).
//
// A rule is the person's own security setting: made on the card, listed and removed in
// Settings › MCP › Clients › the client, never reached by `browser_settings`. It holds for one
// client, at the approved request's tier or below. A site, space or profile rule, and every
// timed one, holds in its own profile only; Always Allow holds wherever the client's own grant
// reaches. What every policy asks for keeps Allow once only (`acceptsApprovalRule`).

/// One of the approval card's other options.
public enum AutomationApprovalChoice: Equatable, Hashable, Sendable {
	/// Always on this site, in this space, in this profile, or everywhere the client reaches.
	case always(AutomationApprovalRule.Scope.Kind)

	/// For a while, in the request's profile.
	case allowFor(AutomationApprovalRule.Period)
}

extension AppFeature.State {
	/// Where a request acts, as approval rules read it: one profile, and in it one space and one
	/// site when it acts in one.
	internal func automationApprovalContext(of request: AutomationRequest) -> AutomationApprovalContext {
		let profiles = automationProfiles(of: request)
		guard profiles.count == 1, let profileID = profiles.first else { return .init() }

		let items = request.operation.namedItemIDs
		let spaces = Set(items.map(automationSpace(ofItem:)))
		let spaceID = spaces.count == 1 ? spaces.first ?? nil : nil
		return .init(profileID: profileID, spaceID: spaceID, origin: automationSite(of: request.operation))
	}

	/// The person's space a named item is in: a tab outside Favorites, a space or a folder. Nil
	/// for anything else, an agent's background tab included.
	internal func automationSpace(ofItem id: UUID) -> Space.ID? {
		if workspace.tabs[id: .init(rawValue: id)] != nil {
			switch workspace.tabLocations[.init(rawValue: id)] {
			case let .pinned(spaceID, _), let .unpinned(spaceID): return spaceID
			case .favorite, nil: return nil
			}
		}
		if workspace.spaces[id: .init(rawValue: id)] != nil { return .init(rawValue: id) }
		if let folder = workspace.folders[id: .init(rawValue: id)] { return folder.spaceID }
		return nil
	}

	/// Whether one of the person's rules lets the client's request through without asking.
	internal func automationApprovalRuleCovers(
		_ request: AutomationRequest,
		client: AutomationClient,
		now: Date
	) -> Bool {
		guard
			!automationPreferences.approvalRules.isEmpty,
			request.operation.acceptsApprovalRule
		else { return false }

		return automationPreferences.approvalRule(
			covering: client.id,
			tier: request.operation.riskTier,
			in: automationApprovalContext(of: request),
			at: now
		) != nil
	}

	/// What a waiting card offers beside Allow once, narrowest first: nothing for a request no
	/// rule may cover, or one with a press that pays, sends, posts or deletes.
	public func automationApprovalChoices(of pending: AutomationState.Pending) -> [AutomationApprovalChoice] {
		guard
			!automation.isUnattended,
			pending.awaitingApproval,
			!pending.approved,
			pending.consequence == nil,
			pending.stepConsequences.isEmpty,
			pending.request.operation.acceptsApprovalRule,
			automationPreferences.clients.contains(where: { $0.id == pending.request.clientID })
		else { return [] }

		let context = automationApprovalContext(of: pending.request)
		var choices: [AutomationApprovalChoice] = context.scopes.map { .always($0.kind) }
		if context.profileID != nil {
			choices += AutomationApprovalRule.Period.allCases.map(AutomationApprovalChoice.allowFor)
		}
		return choices
	}

	/// The rule a choice on the card makes, or nil when the card doesn't offer it.
	internal func automationApprovalRule(
		_ choice: AutomationApprovalChoice,
		for pending: AutomationState.Pending,
		id: UUID,
		now: Date
	) -> AutomationApprovalRule? {
		guard
			automationApprovalChoices(of: pending).contains(choice),
			let tier = AutomationApprovalRule.Tier(pending.request.operation.riskTier)
		else { return nil }

		let context = automationApprovalContext(of: pending.request)
		let scope: AutomationApprovalRule.Scope
		let expiresAt: Date?
		switch choice {
		case let .always(kind):
			guard let match = context.scopes.first(where: { $0.kind == kind }) else { return nil }
			scope = match
			expiresAt = nil

		case let .allowFor(period):
			guard let profileID = context.profileID else { return nil }
			scope = .profile(profileID)
			expiresAt = now.addingTimeInterval(period.interval)
		}
		return .init(
			id: id,
			clientID: pending.request.clientID,
			scope: scope,
			tier: tier,
			expiresAt: expiresAt,
			createdAt: now
		)
	}

	// MARK: - Grant notices (DEV-1475)

	/// Keeps a notice of what the person just allowed, for its client's `accessGranted` event.
	internal mutating func noteAutomationGrant(_ make: (UInt64) -> AutomationGrantNotice) {
		automation.grantSequence += 1
		automation.grantNotices.append(make(automation.grantSequence))
		if automation.grantNotices.count > AutomationGrantNotice.maximumKept {
			automation.grantNotices.removeFirst(automation.grantNotices.count - AutomationGrantNotice.maximumKept)
		}
	}

	/// The client's own notices: never another client's, and never one naming a profile it no
	/// longer reaches.
	public func automationGrantNotices(for client: AutomationClient) -> [AutomationGrantNotice] {
		let reached = Set(client.scopes.map(\.profileID))
		return automation.grantNotices.filter { notice in
			notice.clientID == client.id && (notice.profileID.map(reached.contains) ?? true)
		}
	}

	/// Notes what a grant change gave clients that they didn't hold before (DEV-1475): access
	/// classes, or a policy that asks less, in each profile they reach. A change that gives only
	/// less, or nothing, notes nothing.
	internal mutating func noteAutomationWidening(
		from before: AutomationPreferences,
		developerModeWas: Bool? = nil,
		clients ids: Set<UUID>? = nil,
		now: Date
	) {
		let developerMode = settings.general.developerModeEnabled

		// The grants before the change, compared with the ones after: no request is checked here.
		let previous = Dictionary(before.clients.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		for client in automationPreferences.clients where ids?.contains(client.id) ?? true {
			guard let old = previous[client.id] else { continue }

			let was = before.grantsByProfile(of: old, developerMode: developerModeWas ?? developerMode)
			let grants = automationPreferences.grantsByProfile(of: client, developerMode: developerMode)
			let widened: [(Profile.ID?, Set<AutomationCapability>, AutomationApprovalRule.Tier?)] = grants
				.compactMap { profileID, grant in
					let previous = was[profileID]
					let added = grant.capabilities.subtracting(previous?.capabilities ?? [])
					let approvals = grant.approvalPolicy.asksLess(than: previous?.approvalPolicy ?? .alwaysAsk)
					? grant.approvalPolicy.skippedTier
					: nil
					guard !added.isEmpty || approvals != nil else { return nil }
					return (profileID, added, approvals)
				}
				.sorted { ($0.0?.rawValue.uuidString ?? "") < ($1.0?.rawValue.uuidString ?? "") }

			// The grant outside any profile (app-wide calls) is announced only when no profile's changed.
			let profiles = widened.filter { $0.0 != nil }
			for (profileID, added, approvals) in profiles.isEmpty ? widened : profiles {
				noteAutomationGrant { sequence in
					.init(
						sequence: sequence,
						clientID: client.id,
						capabilities: Array(added),
						approvals: approvals,
						scope: profileID == nil ? .everywhere : .profile,
						profileID: profileID,
						time: now
					)
				}
			}
		}
	}
}

extension AutomationApprovalPolicy {
	/// Whether this policy lets more through without asking than `other`.
	fileprivate func asksLess(than other: Self) -> Bool {
		order > other.order
	}

	private var order: Int {
		switch self {
		case .alwaysAsk: 0
		case .destructiveOnly: 1
		case .never: 2
		}
	}

	/// The highest tier the policy lets through without asking.
	fileprivate var skippedTier: AutomationApprovalRule.Tier? {
		switch self {
		case .alwaysAsk: nil
		case .destructiveOnly: .mutate
		case .never: .destructive
		}
	}
}
