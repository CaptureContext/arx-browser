import BrowserCore
import Foundation
import MainFeature

// The approval card's choices beside Allow once (DEV-1474, DEV-1560), and what Arx tells a
// client when the person allows it more (DEV-1475).
//
// A rule is the person's own security setting: made on the card, listed and removed in
// Settings › MCP › Clients › the client, never reached by `browser_settings`. It holds for one
// client and one kind of action: ordinary changes at the approved request's tier or below, or
// the one thing every policy asks for that the request does (an upload, a press that pays…). A
// tab, site, space or profile rule, and every timed one, holds in its own profile only; the
// client's own rule holds wherever its grant reaches. An extension install and a password
// sign-in keep Allow once only (`approvalAction`).

/// One of the approval card's choices beside Allow once.
public enum AutomationApprovalChoice: Equatable, Hashable, Sendable {
	/// Always in this tab, on this site, in this space, in this profile, or wherever the client reaches.
	case always(AutomationApprovalRule.Scope.Kind)

	/// For a while, in the request's profile.
	case allowFor(AutomationApprovalRule.Period)
}

extension AppFeature.State {
	/// Where a request acts, as approval rules read it: one profile, and in it one tab, one space
	/// and one site when it acts in one.
	internal func automationApprovalContext(of request: AutomationRequest) -> AutomationApprovalContext {
		let profiles = automationProfiles(of: request)
		guard profiles.count == 1, let profileID = profiles.first else { return .init() }

		let items = request.operation.namedItemIDs
		let spaces = Set(items.map(automationSpace(ofItem:)))
		let spaceID = spaces.count == 1 ? spaces.first ?? nil : nil
		let pages = automationPages(of: request.operation)
		return .init(
			profileID: profileID,
			tabID: pages.count == 1 ? pages.first : nil,
			spaceID: spaceID,
			origin: automationSite(of: request.operation)
		)
	}

	/// The kinds of action a waiting request needs rules for: its own, and each press it makes
	/// that the person's site rules didn't already allow (DEV-1560).
	internal func automationApprovalActions(of pending: AutomationState.Pending) -> Set<AutomationApprovalRule.Action>? {
		let presses = pending.request.operation.isBatch
		? pending.stepConsequences.sorted { $0.key < $1.key }.map(\.value.kind)
		: pending.consequence.map { [$0.kind] } ?? []
		return pending.request.operation.approvalActions(presses: presses)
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

	/// Whether the person's rules let the client's request through without asking: one rule for
	/// each kind of action it is, uploads and presses that pay, send, post or delete included.
	internal func automationApprovalRuleCovers(
		_ request: AutomationRequest,
		actions: Set<AutomationApprovalRule.Action>?,
		clientID: UUID,
		now: Date
	) -> Bool {
		guard
			!automationPreferences.approvalRules.isEmpty,
			let actions
		else { return false }

		return automationPreferences.approvalRulesCover(
			actions,
			clientID: clientID,
			tier: request.operation.riskTier,
			in: automationApprovalContext(of: request),
			at: now
		)
	}

	/// What a waiting card offers beside Allow once: Allow for each period, then always in this
	/// tab, on this site, in this space, in this profile and for this client, as far as the
	/// request acts in one of each. Nothing for a request no rule may cover.
	public func automationApprovalChoices(of pending: AutomationState.Pending) -> [AutomationApprovalChoice] {
		guard
			!automation.isUnattended,
			pending.awaitingApproval,
			!pending.approved,
			automationApprovalActions(of: pending) != nil,
			automationPreferences.clients.contains(where: { $0.id == pending.request.clientID })
		else { return [] }

		let context = automationApprovalContext(of: pending.request)
		var choices: [AutomationApprovalChoice] = []
		if context.profileID != nil {
			choices += AutomationApprovalRule.Period.allCases.map(AutomationApprovalChoice.allowFor)
		}
		choices += context.scopes.map { .always($0.kind) }
		return choices
	}

	/// The rules a choice on the card makes, one for each kind of action the request is, or none
	/// when the card doesn't offer it.
	internal func automationApprovalRules(
		_ choice: AutomationApprovalChoice,
		for pending: AutomationState.Pending,
		id: () -> UUID,
		now: Date
	) -> [AutomationApprovalRule] {
		guard
			automationApprovalChoices(of: pending).contains(choice),
			let actions = automationApprovalActions(of: pending),
			let tier = AutomationApprovalRule.Tier(pending.request.operation.riskTier)
		else { return [] }

		let context = automationApprovalContext(of: pending.request)
		let scope: AutomationApprovalRule.Scope
		let expiresAt: Date?
		switch choice {
		case let .always(kind):
			guard let match = context.scopes.first(where: { $0.kind == kind }) else { return [] }
			scope = match
			expiresAt = nil

		case let .allowFor(period):
			guard let profileID = context.profileID else { return [] }
			scope = .profile(profileID)
			expiresAt = now.addingTimeInterval(period.interval)
		}
		return AutomationApprovalRule.Action.allCases.filter(actions.contains).map { action in
			.init(
				id: id(),
				clientID: pending.request.clientID,
				scope: scope,
				action: action,
				tier: tier,
				expiresAt: expiresAt,
				createdAt: now
			)
		}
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
