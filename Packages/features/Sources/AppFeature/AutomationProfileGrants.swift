import BrowserCore
import Foundation
import MainFeature

// Per-profile grants (DEV-1428). A client's stored grant is its own; what it may do in a profile
// is that grant under the profile's ceiling: its preset for a client that follows the presets,
// and the profile's own preset, when it has one, for a grant set by hand. Every check of a request reads the client through
// `automationClient(_:for:)`, which names the profiles the request acts in and hands back the
// client holding what those profiles allow, so the checks themselves stay as they were.
// `AutomationGrantLookupTests` fails for a check that reads a stored client directly.

extension AppFeature.State {
	/// The profile a named item is in: a tab, space, folder, profile, window, archived tab or
	/// download. Nil for an ID that names none of them, such as one that is stale.
	internal func automationProfile(ofItem id: UUID) -> Profile.ID? {
		if let tab = automationTab(.init(rawValue: id)) { return tab.profileID }
		if let space = workspace.spaces[id: .init(rawValue: id)] { return space.profileID }
		if let agentSpace = automation.agentSpaces[id: .init(rawValue: id)] { return agentSpace.profileID }
		if let folder = workspace.folders[id: .init(rawValue: id)] {
			return workspace.spaces[id: folder.spaceID]?.profileID
		}
		if let profile = workspace.profiles[id: .init(rawValue: id)] { return profile.id }
		if let host = id == main.id ? main : windows[id: id] {
			return workspace.spaces[id: host.sidebar.spaceID]?.profileID
		}
		if let entry = workspace.archive.first(where: { $0.id.rawValue == id }) { return entry.tab.profileID }
		if let handle = automation.hostHandles[id] { return handle.profileID }
		return downloads.queue.downloads.first { $0.id.automationID == id }?.id.profileID
	}

	/// The profiles an operation acts in now. Empty for one that names no item, or none that
	/// exists: it is then app-wide, and gets the most careful grant among the profiles the
	/// client reaches.
	///
	/// App-wide today: the inventory, history, archive and download lists (their items are
	/// filtered by each one's own profile instead), link tools, app preferences, Air Traffic
	/// Control, search and keyboard shortcut settings, creating a profile, and listing media.
	internal func automationProfiles(of operation: AutomationOperation) -> Set<Profile.ID> {
		// A sign-in's status and cancel name no tab: they belong to the handoff's own profile.
		if
			case let .signIn(request) = operation,
			request.targetID == nil,
			let record = automation.signIn.records[request.operationID]
		{
			return [record.profileID]
		}
		return Set(operation.namedItemIDs.compactMap(automationProfile(ofItem:)))
	}

	/// The profiles a request acts in: where its items are now, and where they were when it
	/// arrived. Both must allow it, so a target that has since gone, such as a tab the request
	/// closed, keeps its profile, and a request routed into another profile needs that one too.
	///
	/// Fail-safe: an item it names that can't be placed in a profile (stale, private, or a kind
	/// the resolver doesn't know) never narrows the set to the items it can place. Without a
	/// binding from its arrival, such a request is also in every profile the client reaches, so
	/// it gets the most careful grant among them, never the widest.
	internal func automationProfiles(of request: AutomationRequest) -> Set<Profile.ID> {
		let binding = automation.requestProfiles
			.last { $0.requestID == request.id && $0.clientID == request.clientID }
		let current = automationProfiles(of: request.operation)
		if let binding { return current.union(binding.profiles) }
		guard
			automationNamesAnUnplacedItem(request.operation)
			|| automationHasAnAppWideStep(request.operation)
		else { return current }

		let reached = automationPreferences.clients
			.first { $0.id == request.clientID }
			.map { Set($0.scopes.map(\.profileID)) } ?? []
		return current.union(reached)
	}

	/// Whether the operation names an item no profile holds now.
	internal func automationNamesAnUnplacedItem(_ operation: AutomationOperation) -> Bool {
		if
			case let .signIn(request) = operation,
			request.targetID == nil,
			automation.signIn.records[request.operationID] != nil
		{
			return false
		}
		return operation.namedItemIDs.contains { automationProfile(ofItem: $0) == nil }
	}

	/// Whether a batch has a step that names no profile, such as creating one: the batch is then
	/// app-wide too, though its other steps name profiles.
	internal func automationHasAnAppWideStep(_ operation: AutomationOperation) -> Bool {
		guard case let .batch(plan) = operation else { return false }
		return plan.steps.contains { step in
			automationHasAnAppWideStep(step)
			|| (step.namedItemIDs.isEmpty && automationProfiles(of: step).isEmpty)
		}
	}

	/// Adds profiles a pending request has come to act in, such as the space routing chose, to
	/// what it was bound to as it arrived: its reply and every later check need them all.
	internal mutating func extendAutomationProfiles(
		of request: AutomationRequest,
		with profiles: Set<Profile.ID>
	) {
		let bound = automationProfiles(of: request)
		unbindAutomationProfiles(of: request.id)
		automation.requestProfiles.append(.init(
			requestID: request.id,
			clientID: request.clientID,
			profiles: bound.union(profiles)
		))
	}

	/// Remembers the profiles a request acts in as it arrives, in place of anything bound to its
	/// ID before: an ID sent again names a new request, app-wide ones included. A binding stays
	/// while its request is pending or its reply unreleased; past 64, the oldest of the others go.
	internal mutating func bindAutomationProfiles(of request: AutomationRequest) {
		unbindAutomationProfiles(of: request.id)
		let profiles = automationProfiles(of: request)
		guard !profiles.isEmpty else { return }

		automation.requestProfiles.append(.init(requestID: request.id, clientID: request.clientID, profiles: profiles))
		var excess = automation.requestProfiles.count - 64
		guard excess > 0 else { return }

		let active = Set(automation.pending.keys)
			.union(automation.unreleasedReplies.map(\.requestID))
			.union([request.id])
		automation.requestProfiles.removeAll { binding in
			guard excess > 0, !active.contains(binding.requestID) else { return false }
			excess -= 1
			return true
		}
	}

	internal mutating func unbindAutomationProfiles(of requestID: UUID) {
		automation.requestProfiles.removeAll { $0.requestID == requestID }
	}

	/// The client as the checks of `request` see it: holding its own grant under the ceilings of
	/// the profiles the request acts in. Nil for a client that no longer exists.
	internal func automationClient(for request: AutomationRequest) -> AutomationClient? {
		guard let stored = automationPreferences.clients.first(where: { $0.id == request.clientID })
		else { return nil }
		if case .data = request.operation { return automationClientAnywhere(stored) }

		let profiles = automationProfiles(of: request)
		let client = automationPreferences.client(
			stored,
			in: profiles,
			developerMode: settings.general.developerModeEnabled
		)

		// What the person allowed from a refusal, on this call's site (DEV-1459).
		return applyingAutomationAllowances(client, for: request, in: profiles)
	}

	/// The same for an operation outside a request, by where its items are now.
	internal func automationClient(
		_ id: UUID?,
		for operation: AutomationOperation
	) -> AutomationClient? {
		automationClient(for: .init(id: UUID(), clientID: id ?? UUID(), sessionID: UUID(), operation: operation))
	}

	/// The client holding what it may do in at least one profile it reaches. Only for reads
	/// that then filter their items by each item's own profile, with `automationClient(_:in:)`.
	private func automationClientAnywhere(_ stored: AutomationClient) -> AutomationClient {
		let grant = automationPreferences.widestGrant(
			of: stored,
			developerMode: settings.general.developerModeEnabled
		)
		var client = stored
		client.capabilities = grant.capabilities
		return client
	}

	/// A request's client as a check about one profile's item sees it, such as a Peek the
	/// request lists among others in other profiles. Nil for a client that no longer exists.
	internal func automationClient(
		for request: AutomationRequest,
		in profileID: Profile.ID
	) -> AutomationClient? {
		automationPreferences.clients
			.first { $0.id == request.clientID }
			.map { automationClient($0, in: profileID) }
	}

	/// The client as a check inside one profile sees it.
	internal func automationClient(
		_ client: AutomationClient,
		in profileID: Profile.ID
	) -> AutomationClient {
		automationPreferences.client(
			client,
			in: [profileID],
			developerMode: settings.general.developerModeEnabled
		)
	}

	/// Why a request the capped client may not run is refused: `deniedByProfile` when the
	/// client's own grant covers it and a profile's preset doesn't, else `denied`.
	internal func automationDenial(_ request: AutomationRequest) -> AutomationFailure {
		guard let stored = automationPreferences.clients.first(where: { $0.id == request.clientID })
		else { return .denied }

		let own = applyingAutomationAllowances(stored, for: request, in: automationProfiles(of: request))
		return own.allows(request.operation.requiredCapabilities) ? .deniedByProfile : .denied
	}

	/// The client a request came from, as stored: for what only its own grant answers, such as why
	/// the request was refused and the name its note shows (DEV-1459). Never for a check.
	internal func automationStoredClient(of request: AutomationRequest) -> AutomationClient? {
		automationPreferences.clients.first { $0.id == request.clientID }
	}

	/// Why `request` was refused (DEV-1459): the classes it needs that the client's own access or a
	/// profile's preset leaves out, or, when it holds them all, its reach or another rule.
	internal func automationDenialReason(_ request: AutomationRequest) -> AutomationDenial {
		guard
			let stored = automationStoredClient(of: request),
			let effective = automationClient(for: request)
		else { return .init(source: .grantChanged) }

		let required = request.operation.requiredCapabilities
		let profiles = automationProfiles(of: request)
		let profileID = profiles.count == 1 ? profiles.first : nil
		let site = automationSite(of: request.operation)

		// The allowances this call already has count as the client's own.
		let own = stored.capabilities.union(
			applyingAutomationAllowances(stored, for: request, in: profiles).capabilities
		)
		let missingOwn = required.subtracting(own)
		if !missingOwn.isEmpty {
			let preset: AutomationPreset? = stored.followsPresets
			? profileID.map(automationPreferences.preset(for:)) ?? automationPreferences.widestPreset(reaching: stored.scopes)
			: nil
			return .init(source: .clientGrant, missing: Array(missingOwn), preset: preset, profileID: profileID, site: site)
		}

		let missing = required.subtracting(effective.capabilities)
		if !missing.isEmpty {
			let named = profiles.isEmpty ? Set(stored.scopes.map(\.profileID)) : profiles
			let refusing = workspace.profiles.filter { profile in
				named.contains(profile.id)
				&& !automationClient(stored, in: profile.id).allows(required)
			}
			return .init(
				source: .profilePreset,
				missing: Array(missing),
				preset: refusing.first.map { automationPreferences.preset(for: $0.id) },
				profiles: refusing.map(\.name),
				profileID: profileID,
				site: site
			).bounded
		}

		let organization = automationOrganization(for: effective)
		let outOfReach = automationPages(of: request.operation).contains { page in
			!AutomationAccess.permitsTab(page, client: effective, organization: organization)
		}
		return .init(source: outOfReach ? .outOfReach : .rule, profileID: profileID, site: site)
	}

	/// The names of the profiles whose preset refuses the request, for Arx's own activity list.
	internal func automationRefusingProfiles(_ request: AutomationRequest) -> [String] {
		guard let stored = automationPreferences.clients.first(where: { $0.id == request.clientID })
		else { return [] }

		let named = automationProfiles(of: request)
		let profiles = named.isEmpty ? Set(stored.scopes.map(\.profileID)) : named
		return workspace.profiles
			.filter { profiles.contains($0.id) }
			.filter { !automationClient(stored, in: $0.id).allows(request.operation.requiredCapabilities) }
			.map(\.name)
	}
}
