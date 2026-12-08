import Foundation
import WorkspaceDatabase
import _SQLiteData

// MARK: - What Arx keeps in iCloud (DEV-1484)

/// The profiles and spaces Arx keeps in iCloud, as Settings › Sync › iCloud Data lists them: which
/// Macs have each, when one last used it, whether it looks abandoned (DEV-1483), and which Macs
/// deleted it while it's still stored. Read from this Mac's copy of the organization zone, with what
/// this Mac hides included.
public struct ICloudInventory: Equatable, Sendable {
	public enum Kind: String, Equatable, Sendable {
		case profile
		case space
	}

	/// A Mac's deletion of an item that's still stored.
	public struct Deletion: Equatable, Sendable {
		public var deviceID: UUID
		public var deletedAt: Date

		/// "Remove from iCloud" rather than "Delete from This Mac Only" (DEV-1336).
		public var removesFromICloud: Bool

		public init(
			deviceID: UUID,
			deletedAt: Date,
			removesFromICloud: Bool
		) {
			self.deviceID = deviceID
			self.deletedAt = deletedAt
			self.removesFromICloud = removesFromICloud
		}
	}

	public struct Item: Equatable, Identifiable, Sendable {
		public var id: UUID
		public var kind: Kind
		public var name: String

		/// A space's profile.
		public var profileID: UUID?

		/// The Macs that sync Profiles and spaces and haven't deleted it.
		public var keptBy: [UUID]

		/// Each Mac's latest use of it or of anything in it.
		public var lastUses: [UUID: Date]
		public var deletions: [Deletion]

		/// Nothing in it is the person's own (``WorkspaceMerge/isAbandoned(_:in:)``); a space whose
		/// profile looks abandoned does too.
		public var looksAbandoned: Bool

		/// This Mac shows it: it didn't delete it, and it isn't a "this Mac only" profile's copy.
		public var isShownHere: Bool

		public init(
			id: UUID,
			kind: Kind,
			name: String,
			profileID: UUID? = nil,
			keptBy: [UUID] = [],
			lastUses: [UUID: Date] = [:],
			deletions: [Deletion] = [],
			looksAbandoned: Bool = false,
			isShownHere: Bool = true
		) {
			self.id = id
			self.kind = kind
			self.name = name
			self.profileID = profileID
			self.keptBy = keptBy
			self.lastUses = lastUses
			self.deletions = deletions
			self.looksAbandoned = looksAbandoned
			self.isShownHere = isShownHere
		}

		/// The latest use by any Mac.
		public var lastUsed: Date? { lastUses.values.max() }

		/// Some Mac deleted it, and it's still stored.
		public var isMarkedDeleted: Bool { !deletions.isEmpty }
	}

	public var items: [Item]

	public init(items: [Item] = []) {
		self.items = items
	}

	public var profiles: [Item] { items.filter { $0.kind == .profile } }

	public func spaces(of profileID: UUID) -> [Item] {
		items.filter { $0.kind == .space && $0.profileID == profileID }
	}

	/// Items some Mac deleted that are still stored.
	public var markedDeleted: [Item] { items.filter(\.isMarkedDeleted) }

	/// `ids` with what deleting them deletes too: a profile's spaces.
	public func deleting(_ ids: Set<UUID>) -> Set<UUID> {
		ids.union(items.filter { $0.kind == .space && $0.profileID.map(ids.contains) == true }.map(\.id))
	}

	/// Whether deleting `ids` leaves this Mac no space it shows: Arx always keeps one.
	public func leavesThisMacEmpty(deleting ids: Set<UUID>) -> Bool {
		let gone: Set<UUID> = deleting(ids)
		return !items.contains { $0.kind == .space && $0.isShownHere && !gone.contains($0.id) }
			&& items.contains { $0.kind == .space && $0.isShownHere }
	}

	/// The Macs that lose `ids` and what's in them: every Mac that keeps one of them.
	public func macsLosing(_ ids: Set<UUID>) -> Set<UUID> {
		let gone: Set<UUID> = deleting(ids)
		return Set(items.filter { gone.contains($0.id) }.flatMap(\.keptBy))
	}

	/// Reads the inventory from the organization database.
	///
	/// - Parameters:
	///   - devices: the Macs that sync Profiles and spaces, from the device directory and the synced
	///     device rows; a Mac in neither isn't listed as keeping anything.
	public static func read(
		_ db: Database,
		devices: Set<UUID>
	) throws -> Self {
		// A "this Mac only" profile's synced copy is in iCloud too (DEV-981), though this Mac shows its own.
		let attachesLocal: Bool = try Bool.fetchOne(
			db,
			sql: "SELECT EXISTS (SELECT 1 FROM pragma_database_list WHERE \"name\" = 'local')"
		) ?? false
		let localProfiles: Set<UUID> = attachesLocal
		? Set(try UUID.fetchAll(db, sql: #"SELECT "id" FROM "local"."profile""#))
		: []
		let thisDevice: UUID? = try LocalDeletion.existingDeviceID(db)
		let profiles: [ProfileRecord] = try ProfileRecord.all.fetchAll(db)
		let profileIDs: Set<UUID> = Set(profiles.map(\.id))
		let spaces: [SpaceRecord] = try SpaceRecord.all.fetchAll(db).filter { profileIDs.contains($0.profileID) }
		let snapshot: WorkspaceMerge.Snapshot = .init(
			profiles: profiles,
			spaces: spaces,
			folders: try FolderRecord.all.fetchAll(db),
			pinnedTabs: try PinnedTabRecord.all.fetchAll(db),
			favorites: try FavoriteRecord.all.fetchAll(db)
		)
		let deletions: [DeletionRecord] = try DeletionRecord
			.where { $0.itemTable.in([ProfileRecord.tableName, SpaceRecord.tableName]) }
			.fetchAll(db)
		let deletionsByItem: [UUID: [DeletionRecord]] = .init(grouping: deletions, by: \.itemID)
		let uses: [UsageRecord] = try UsageRecord.all.fetchAll(db)

		// Uses of what's in a space count for the space, and of a space for its profile.
		let spaceOfFolder: [UUID: UUID] = Dictionary(snapshot.folders.map { ($0.id, $0.spaceID) }, uniquingKeysWith: { first, _ in first })
		let spaceOfPin: [UUID: UUID] = Dictionary(snapshot.pinnedTabs.map { ($0.id, $0.spaceID) }, uniquingKeysWith: { first, _ in first })
		let profileOfSpace: [UUID: UUID] = Dictionary(spaces.map { ($0.id, $0.profileID) }, uniquingKeysWith: { first, _ in first })
		let profileOfFavorite: [UUID: UUID] = Dictionary(snapshot.favorites.map { ($0.id, $0.profileID) }, uniquingKeysWith: { first, _ in first })
		var lastUses: [UUID: [UUID: Date]] = [:]
		func note(_ item: UUID?, _ use: UsageRecord) {
			guard let item else { return }

			let date: Date = .init(timeIntervalSince1970: use.lastUsed)
			if (lastUses[item]?[use.deviceID]).map({ $0 < date }) ?? true {
				lastUses[item, default: [:]][use.deviceID] = date
			}
		}
		for use in uses {
			let space: UUID? = switch use.itemTable {
			case SpaceRecord.tableName: use.itemID
			case FolderRecord.tableName: spaceOfFolder[use.itemID]
			case PinnedTabRecord.tableName: spaceOfPin[use.itemID]
			default: nil
			}
			note(space, use)
			let profile: UUID? = switch use.itemTable {
			case ProfileRecord.tableName: use.itemID
			case FavoriteRecord.tableName: profileOfFavorite[use.itemID]
			default: space.flatMap { profileOfSpace[$0] }
			}
			note(profile, use)
		}

		func item(
			_ id: UUID,
			_ kind: Kind,
			name: String,
			profileID: UUID?,
			abandoned: Bool,
			hiddenWithProfile: Bool
		) -> Item {
			let itemDeletions: [DeletionRecord] = deletionsByItem[id] ?? []
			let deleters: Set<UUID> = Set(itemDeletions.map(\.deviceID))
			return .init(
				id: id,
				kind: kind,
				name: name,
				profileID: profileID,
				keptBy: devices.subtracting(deleters).sorted { $0.uuidString < $1.uuidString },
				lastUses: lastUses[id] ?? [:],
				deletions: itemDeletions
					.map { .init(deviceID: $0.deviceID, deletedAt: Date(timeIntervalSince1970: $0.deletedAt), removesFromICloud: !$0.keepsElsewhere) }
					.sorted { ($0.deletedAt, $0.deviceID.uuidString) < ($1.deletedAt, $1.deviceID.uuidString) },
				looksAbandoned: abandoned,
				isShownHere: !hiddenWithProfile && !(thisDevice.map(deleters.contains) ?? false)
			)
		}

		var items: [Item] = []
		for profile in profiles.sorted(by: WorkspaceMerge.ordered) {
			let abandoned: Bool = WorkspaceMerge.isAbandoned(profile, in: snapshot)
			let profileItem: Item = item(
				profile.id,
				.profile,
				name: profile.name,
				profileID: nil,
				abandoned: abandoned,
				hiddenWithProfile: localProfiles.contains(profile.id)
			)
			items.append(profileItem)
			for space in spaces.filter({ $0.profileID == profile.id }).sorted(by: WorkspaceMerge.ordered) {
				items.append(
					item(
						space.id,
						.space,
						name: space.name,
						profileID: profile.id,
						abandoned: abandoned,
						hiddenWithProfile: !profileItem.isShownHere
					)
				)
			}
		}
		return .init(items: items)
	}
}

// MARK: - Delete from iCloud

extension ICloudInventory {
	/// Deletes profiles and spaces from iCloud now, from every Mac, without waiting for "sync
	/// deletions after" (DEV-1484). Each item gets a deletion row for every Mac in `devices`, this one
	/// included, as if each had removed it from iCloud, and then goes for good with what's in it. The
	/// deletion rows stay: a Mac that rejoins later with the item in its kept rows finds its own
	/// deletion of it, so its rejoin doesn't bring it back (DEV-1148), and its repair hides it if its
	/// record returns.
	///
	/// - Returns: the items deleted, found among `ids`.
	@discardableResult
	public static func deleteFromICloud(
		_ ids: Set<UUID>,
		devices: Set<UUID>,
		now: Date,
		_ db: Database
	) throws -> [UUID] {
		guard !ids.isEmpty else { return [] }

		let thisDevice: UUID = try LocalDeletion.deviceID(db)
		let everyMac: [UUID] = devices.union([thisDevice]).sorted { $0.uuidString < $1.uuidString }
		var deleted: [UUID] = []
		for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
			let table: String
			if try ProfileRecord.find(id).fetchOne(db) != nil {
				table = ProfileRecord.tableName
			} else if try SpaceRecord.find(id).fetchOne(db) != nil {
				table = SpaceRecord.tableName
			} else {
				continue
			}

			for device in everyMac {
				try DeletionRecord.upsert {
					DeletionRecord(
						id: LocalDeletion.rowID(item: id, table: table, device: device),
						itemID: id,
						itemTable: table,
						deviceID: device,
						deletedAt: now.timeIntervalSince1970,
						keepsElsewhere: false
					)
				}
				.execute(db)
			}
			try db.execute(sql: "DELETE FROM \"\(table)\" WHERE \"id\" = ?", arguments: [id.uuidString.lowercased()])
			try UsageRecord.where { $0.itemID.eq(id) }.delete().execute(db)
			deleted.append(id)
		}
		return deleted
	}
}
