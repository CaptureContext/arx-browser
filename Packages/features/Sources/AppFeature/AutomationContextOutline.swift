import BrowserCore
import Foundation

/// Which rows of a client's Permitted context are open (DEV-1435).
///
/// The context is a tree: each profile, then its Favorites and spaces, then their tabs. A profile
/// starts open, so its spaces show; Favorites and every space start closed, so a space with many
/// tabs is one row saying how many it holds and how many are chosen. What a person opens or closes
/// is kept while Arx runs, for every client's page.
public struct AutomationContextOutline: Equatable, Sendable {
	public enum Node: Hashable, Sendable {
		case profile(Profile.ID)

		/// A profile's Favorites, which have no grant of their own; each is chosen as a tab.
		case favorites(Profile.ID)
		case space(Space.ID)
	}

	/// The rows whose state differs from how they start.
	private var changed: Set<Node>

	public init() {
		self.changed = []
	}

	/// How a row starts: a profile open, the rest closed.
	public static func startsExpanded(_ node: Node) -> Bool {
		if case .profile = node { return true }
		return false
	}

	public func isExpanded(_ node: Node) -> Bool {
		changed.contains(node) != Self.startsExpanded(node)
	}

	public mutating func setExpanded(
		_ node: Node,
		_ isExpanded: Bool
	) {
		if isExpanded == Self.startsExpanded(node) {
			changed.remove(node)
		} else {
			changed.insert(node)
		}
	}
}

/// The rows of a client's Permitted context, from the organization: what the page lists, in the
/// sidebar's order. It grants nothing; each row's switch edits the client's scopes as the flat list
/// did before (DEV-1435).
internal struct AutomationContextTree: Equatable {
	internal struct Item: Equatable, Identifiable {
		internal var tab: BrowserCore.Tab
		internal var location: AutomationTabLocation

		internal var id: BrowserCore.Tab.ID { tab.id }
	}

	internal struct SpaceRow: Equatable, Identifiable {
		internal var space: Space
		internal var tabs: [Item]

		internal var id: Space.ID { space.id }
	}

	internal struct ProfileRow: Equatable, Identifiable {
		internal var profile: Profile
		internal var favorites: [Item]
		internal var spaces: [SpaceRow]

		internal var id: Profile.ID { profile.id }
	}

	/// What a space's row says about its tabs.
	internal enum TabSummary: Equatable {
		/// None chosen.
		case tabs(Int)

		/// Every tab, through the space's grant or its profile's.
		case included(Int)

		/// Some chosen one by one.
		case chosen(Int, of: Int)
	}

	internal var profiles: [ProfileRow]

	internal init(_ organization: BrowserOrganization) {
		var tabs: [Space.ID: [Item]] = [:]
		var favorites: [Profile.ID: [Item]] = [:]
		for tab in organization.tabs {
			guard let location = AutomationAccess.location(of: tab.id, in: organization) else { continue }

			let item: Item = .init(tab: tab, location: location)
			switch location {
			case let .space(id): tabs[id, default: []].append(item)
			case .favorites: favorites[tab.profileID, default: []].append(item)
			}
		}
		self.profiles = organization.profiles.map { profile in
			ProfileRow(
				profile: profile,
				favorites: favorites[profile.id] ?? [],
				spaces: organization.spaces
					.filter { $0.profileID == profile.id }
					.map { SpaceRow(space: $0, tabs: tabs[$0.id] ?? []) }
			)
		}
	}

	/// What `space`'s row says for a client with these scopes.
	internal static func summary(
		of space: SpaceRow,
		scopes: [AutomationScope]
	) -> TabSummary {
		let count: Int = space.tabs.count
		if scopes.contains(.profile(space.space.profileID)) || scopes.contains(.space(space.id, profileID: space.space.profileID)) {
			return .included(count)
		}
		let chosen: Int = space.tabs.count { item in
			scopes.contains(.tab(item.id, profileID: item.tab.profileID, location: item.location))
		}
		return chosen == 0 ? .tabs(count) : .chosen(chosen, of: count)
	}

	/// How many of `items` a client with these scopes chose one by one.
	internal static func chosen(
		_ items: [Item],
		scopes: [AutomationScope]
	) -> Int {
		items.count { item in
			scopes.contains(.tab(item.id, profileID: item.tab.profileID, location: item.location))
		}
	}
}
