import BrowserCore
import Foundation
import WorkspaceDatabase

// MARK: - Abandoned profiles (DEV-1483)

extension WorkspaceMerge {
	/// Whether `profile` holds nothing of the person's: the empty Default a first launch makes
	/// (``ProvisionalProfile``), as every Mac joining sync used to upload.
	///
	/// - Its name is the one a first launch gives, ignoring case and spaces, or it's flagged
	///   ``ProfileRecord/isStarter``.
	/// - Every synced setting of its own is still unset or as a first launch writes it.
	/// - It has at most one space, a first-launch one too: named Default (or a starter), with no
	///   icon or colors of its own.
	/// - It has no folders, pinned tabs or Favorites.
	///
	/// Open tabs, history and Tab Archive entries don't count: they're one Mac's own and never sync,
	/// and a profile that gives way takes them along.
	public static func isAbandoned(
		_ profile: ProfileRecord,
		in snapshot: Snapshot
	) -> Bool {
		let firstLaunch: FirstLaunchRows = .shared
		guard
			profile.isStarter || nameKey(profile.name) == nameKey(ProvisionalProfile.name),
			firstLaunch.hasDefaultSettings(profile),
			!snapshot.favorites.contains(where: { $0.profileID == profile.id })
		else { return false }

		let spaces: [SpaceRecord] = snapshot.spaces.filter { $0.profileID == profile.id }
		guard spaces.count <= 1 else { return false }
		guard let space = spaces.first else { return true }

		return (space.isStarter || nameKey(space.name) == nameKey(ProvisionalProfile.name))
			&& firstLaunch.hasDefaultSettings(space)
			&& !snapshot.folders.contains(where: { $0.spaceID == space.id })
			&& !snapshot.pinnedTabs.contains(where: { $0.spaceID == space.id })
	}

	/// The profiles and spaces some Mac removed from iCloud: a deletion that isn't "Delete from This
	/// Mac Only" (DEV-1336). A joining Mac merges nothing into them.
	public static func removedFromICloud(_ snapshot: Snapshot) -> Set<UUID> {
		Set(
			snapshot.deletions
				.filter { !$0.keepsElsewhere && [ProfileRecord.tableName, SpaceRecord.tableName].contains($0.itemTable) }
				.map(\.itemID)
		)
	}

	/// iCloud's abandoned profiles a joining Mac doesn't take: those some Mac deleted, and all of them
	/// when iCloud has a profile that isn't abandoned and wasn't removed. With only abandoned ones
	/// left, the first stays, as the profile this Mac's own gives way to.
	public static func hiddenProfiles(_ cloud: Snapshot) -> Set<UUID> {
		let deleted: Set<UUID> = Set(
			cloud.deletions.filter { $0.itemTable == ProfileRecord.tableName }.map(\.itemID)
		)
		let removed: Set<UUID> = removedFromICloud(cloud)
		let profiles: [ProfileRecord] = cloud.profiles.sorted(by: ordered)
		let abandoned: [ProfileRecord] = profiles.filter { isAbandoned($0, in: cloud) }
		guard !abandoned.isEmpty else { return [] }

		let hasLive: Bool = profiles.contains { profile in
			!removed.contains(profile.id) && !abandoned.contains(where: { $0.id == profile.id })
		}
		if hasLive { return Set(abandoned.map(\.id)) }

		var hidden: Set<UUID> = Set(abandoned.filter { deleted.contains($0.id) }.map(\.id))
		let kept: ProfileRecord? = abandoned.first { !hidden.contains($0.id) }
		for profile in abandoned where profile.id != kept?.id {
			hidden.insert(profile.id)
		}
		return hidden
	}
}

/// The synced rows a first launch writes for its Default profile and space, to compare settings
/// with: unset, or what the encoding of a default setting gives.
private struct FirstLaunchRows: Sendable {
	static let shared: Self = .init()

	let profile: ProfileRecord?
	let space: SpaceRecord?

	init() {
		let provisional: ProvisionalProfile = .init(
			profileID: .init(rawValue: UUID()),
			spaceID: .init(rawValue: UUID())
		)
		let rows: OrganizationRows? = try? OrganizationRows(provisional.organization)
		self.profile = rows?.profiles.values.first
		self.space = rows?.spaces.values.first
	}

	func hasDefaultSettings(_ profile: ProfileRecord) -> Bool {
		func matches<Value: Equatable>(_ path: KeyPath<ProfileRecord, Value?>) -> Bool {
			profile[keyPath: path] == nil || profile[keyPath: path] == self.profile?[keyPath: path]
		}
		return matches(\.searchEngine)
			&& matches(\.appearance)
			&& matches(\.tabArchiveInterval)
			&& matches(\.remoteSearchSuggestions)
			&& matches(\.showsFullURL)
			&& matches(\.keptLoadedSites)
			&& matches(\.darkPagesOffSites)
			&& matches(\.unreadBadges)
	}

	func hasDefaultSettings(_ space: SpaceRecord) -> Bool {
		func matches<Value: Equatable>(_ path: KeyPath<SpaceRecord, Value?>) -> Bool {
			space[keyPath: path] == nil || space[keyPath: path] == self.space?[keyPath: path]
		}
		return matches(\.icon) && matches(\.appearance)
	}
}
