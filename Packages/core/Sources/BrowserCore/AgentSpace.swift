import Foundation

/// Where an agent's request acts (DEV-868).
///
/// `user` is the person's windows, spaces and tabs, as MCP has always worked, and the default.
/// `background` is the client's own agent space in a profile: pages with no window that the
/// person doesn't see unless they look at them in the Agents list (DEV-867).
public enum AutomationTarget: String, Codable, CaseIterable, Hashable, Sendable {
	case user
	case background
}

/// One MCP client's background space in one profile (DEV-867).
///
/// Its tabs render with no window at a viewport of their own and belong to no space, window or
/// sidebar, so the person's selection, focus and spaces never change for them. Tab search, the
/// sidebar and the organization never list them. It lives in memory only: it ends with the
/// client's last connection unless the client asked to keep it and the person allowed it, and
/// never outlives the app.
public struct AgentSpace: Equatable, Identifiable, Sendable {
	/// Shares `Space`'s identifiers, so the space and its tabs can stand in the organization a
	/// client's checks read.
	public let id: Space.ID
	public let clientID: UUID
	public let profileID: Profile.ID

	/// The client's name, as the space's title.
	public var name: String

	/// In the order the agent opened them.
	public var tabs: IdentifiedArrayOf<Tab>

	/// The person allowed the space to outlive the client's connection.
	public var keepsAfterDisconnect: Bool

	public init(
		id: Space.ID,
		clientID: UUID,
		profileID: Profile.ID,
		name: String,
		tabs: [Tab] = [],
		keepsAfterDisconnect: Bool = false
	) {
		self.id = id
		self.clientID = clientID
		self.profileID = profileID
		self.name = name
		self.tabs = .init(tabs, uniquingIDsWith: { first, _ in first })
		self.keepsAfterDisconnect = keepsAfterDisconnect
	}

	/// Tabs one agent keeps in one profile at once.
	///
	/// Each takes one of the profile's `PageViewport.maximumPerProfile` viewports, which the
	/// engine enforces too, so two agents can work side by side with a few left for `openTab`'s
	/// own viewports in the person's spaces.
	public static let maximumTabs: Int = 4

	/// The viewport a background tab gets when its `openTab` names none: a laptop's window.
	public static let defaultViewport: PageViewport = .init(width: 1280, height: 800, scale: 1)

	/// The space as it stands in the organization a client's checks read: its tabs open, none
	/// selected, with no saved items.
	public var space: Space {
		.init(
			id: id,
			profileID: profileID,
			name: name,
			unpinnedTabs: tabs.map(\.id)
		)
	}
}

extension BrowserOrganization {
	/// The organization as one client sees it (DEV-867): this one with the client's background
	/// spaces after the person's spaces, their tabs after the person's tabs.
	///
	/// With `onlyBackground`, for a grant limited to the background target, the person's
	/// spaces, folders, tabs, Favorites, splits and groups are left out and only the profiles and
	/// the background spaces remain. The result is never validated or saved: it's a view for
	/// checks and inventories.
	public func addingAgentSpaces(
		_ agentSpaces: some Collection<AgentSpace>,
		onlyBackground: Bool = false
	) -> Self {
		guard !agentSpaces.isEmpty || onlyBackground else { return self }

		var result = self
		if onlyBackground {
			result.spaces = []
			result.folders = []
			result.tabs = []
			result.splits = []
			result.tabGroups = []
			for index in result.profiles.indices {
				result.profiles[index].favorites = []
			}
		}
		for agentSpace in agentSpaces where result.profiles[id: agentSpace.profileID] != nil {
			result.spaces.append(agentSpace.space)
			for tab in agentSpace.tabs {
				result.tabs.append(tab)
			}
		}
		return result
	}
}
