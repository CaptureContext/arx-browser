import AppUI
import BrowserCore
import ChatFeature
import Foundation
import _ComposableArchitecture

// Refusals the person sees and can lift (DEV-1459). Every `denied` and `deniedByProfile` an agent
// hears says what refused it (`AutomationDenial`). Arx shows the person the same note without
// blocking anything: in the assistant's chat for its own client, and on the page's agent pill for
// an outside one. From the note they allow it once (that site, five minutes), allow it on the
// site until they remove it, or open the access that refused it in Settings.

/// A refusal the person is shown, by the request it answered.
public struct AgentDenialNote: Equatable, Identifiable, Sendable {
	/// How long the page's note stays when nobody answers it.
	public static let linger: TimeInterval = 20

	/// The most notes kept, newest last.
	public static let maximumCount: Int = 8

	/// The refused request's ID.
	public let id: UUID
	public var clientID: UUID
	public var clientName: String
	public var denial: AutomationDenial

	/// The page the note shows on: the request's own, or the page in front when it named none.
	public var tabID: BrowserCore.Tab.ID?

	/// The profile of an assistant's own client, whose chat shows the note instead of the page.
	public var assistantProfileID: Profile.ID?
	public var date: Date

	public init(
		id: UUID,
		clientID: UUID,
		clientName: String,
		denial: AutomationDenial,
		tabID: BrowserCore.Tab.ID? = nil,
		assistantProfileID: Profile.ID? = nil,
		date: Date
	) {
		self.id = id
		self.clientID = clientID
		self.clientName = clientName
		self.denial = denial
		self.tabID = tabID
		self.assistantProfileID = assistantProfileID
		self.date = date
	}

	/// Allow once and Allow on this site lift it.
	public var canAllow: Bool { denial.isAllowable && denial.profileID != nil }
	public var canAllowOnSite: Bool { canAllow && denial.site != nil }

	public func isVisible(at date: Date) -> Bool {
		date < self.date.addingTimeInterval(Self.linger)
	}
}

/// The person's answer on a refusal's note.
public enum AgentDenialAnswer: Equatable, Sendable {
	/// The missing classes on the note's site (or in its profile, for a call on no page) for
	/// `AutomationAllowance.onceDuration`.
	case allowOnce

	/// The missing classes on the note's site in its profile, until the person removes it.
	case allowOnSite

	/// Settings at the access that refused it: the profile's preset or the client's own.
	case openSettings
	case dismiss
}

extension AppFeature.State {
	/// The pages an operation reads or acts on.
	internal func automationPages(of operation: AutomationOperation) -> [BrowserCore.Tab.ID] {
		var pages = operation.pageTargets.map(BrowserCore.Tab.ID.init(rawValue:))
		for page in [operation.presenceTabID, operation.pageTabID].compactMap(\.self) where !pages.contains(page) {
			pages.append(page)
		}
		return pages.filter { automationTab($0) != nil }
	}

	/// The one site an operation acts on, or nil when it acts on no page, on pages of several
	/// sites, or on a page that isn't an https site.
	internal func automationSite(of operation: AutomationOperation) -> String? {
		let origins = Set(automationPages(of: operation).map { page in
			AutomationAllowance.origin(of: automationTab(page)?.restoration.url)
		})
		guard origins.count == 1, let origin = origins.first else { return nil }
		return origin
	}

	/// What the person's allowances add to `client` for `request` (DEV-1459): only when the
	/// request acts in one profile, and then on its one site, or for a call on no page.
	internal func applyingAutomationAllowances(
		_ client: AutomationClient,
		for request: AutomationRequest,
		in profiles: Set<Profile.ID>
	) -> AutomationClient {
		@Dependency(\.date.now) var now
		guard
			!automationPreferences.allowances.isEmpty,
			profiles.count == 1,
			let profileID = profiles.first
		else { return client }

		let allowed = automationPreferences.allowedCapabilities(
			for: client.id,
			in: profileID,
			origin: automationSite(of: request.operation),
			at: now
		)
		guard !allowed.isSubset(of: client.capabilities) else { return client }

		var client = client
		client.capabilities.formUnion(allowed)
		return client
	}

	/// Keeps a refusal's note for the person, and where it shows.
	internal mutating func noteAutomationDenial(
		_ request: AutomationRequest,
		denial: AutomationDenial,
		now: Date
	) -> AgentDenialNote? {
		guard
			!automation.isUnattended,
			let client = automationStoredClient(of: request)
		else { return nil }

		let assistant = automationPreferences.assistantClients.first { $0.clientID == client.id }?.profileID
		let tabID = automationPages(of: request.operation).first ?? frontPageTab
		let note = AgentDenialNote(
			id: request.id,
			clientID: client.id,
			clientName: client.name,
			denial: denial,
			tabID: tabID,
			assistantProfileID: assistant,
			date: now
		)

		// One note a page and client: the newest says it.
		automation.denials.removeAll { $0.id == note.id || ($0.clientID == note.clientID && $0.tabID == note.tabID) }
		automation.denials.append(note)
		if automation.denials.count > AgentDenialNote.maximumCount {
			automation.denials.removeFirst(automation.denials.count - AgentDenialNote.maximumCount)
		}
		return note
	}

	/// The page in front of the person: the focused window's, outside private windows.
	internal var frontPageTab: BrowserCore.Tab.ID? {
		let windowID = focusedWindowID ?? main.id
		guard
			let window = windowID == main.id ? main : windows[id: windowID],
			!window.isPrivate
		else { return nil }
		return window.focusedPageTab?.id
	}

	/// The newest refusal the page shows for an outside agent, while it lasts.
	public func agentDenial(
		on tabID: BrowserCore.Tab.ID,
		at date: Date
	) -> AgentDenialNote? {
		automation.denials.last { note in
			note.tabID == tabID
			&& note.assistantProfileID == nil
			&& note.isVisible(at: date)
		}
	}
}

extension ChatDenial {
	/// The chat's copy of an assistant's refusal.
	internal init(_ note: AgentDenialNote) {
		self.init(id: note.id, clientName: note.clientName, denial: note.denial, canAllow: note.canAllow)
	}
}

extension AppFeature.State {
	/// What the assistant's chat shows and tells the assistant when the person allows what it was
	/// refused (DEV-1475).
	internal func automationChatGrant(
		_ note: AgentDenialNote,
		allowance: AutomationAllowance,
		notice: AutomationGrantNotice?
	) -> ChatGrant {
		let classes = allowance.capabilities.map(AgentDenialText.capabilityName).formatted(.list(type: .and))
		let text: String
		if let origin = allowance.origin {
			let site = AgentDenialText.siteName(origin)
			text = allowance.expiresAt == nil
			? String.localized(.appUI.automation.granted.onSite(classes, site))
			: String.localized(.appUI.automation.granted.onceOnSite(classes, site))
		} else {
			let profile = workspace.profiles[id: allowance.profileID]?.name ?? ""
			text = String.localized(.appUI.automation.granted.onceInProfile(classes, profile))
		}
		let told = notice.flatMap { $0.clientID == note.clientID ? $0 : nil } ?? AutomationGrantNotice(
			sequence: 0,
			clientID: note.clientID,
			capabilities: allowance.capabilities,
			scope: allowance.origin == nil ? .profile : .site,
			site: allowance.origin,
			profileID: allowance.profileID,
			expiresAt: allowance.expiresAt,
			refusedRequestID: note.id,
			time: .distantPast
		)
		let agentText = told.agentMessage
		return .init(id: note.id, note: text, agentText: agentText)
	}
}
