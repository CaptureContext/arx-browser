import BrowserCore
import CloudKit
import ConcurrencyExtras
import Foundation
@testable import SQLiteData
import Testing
import WorkspaceDatabase
@testable import WorkspaceSync
import _TestSupport

/// A Mac joining iCloud sync with the empty Default its first launch made (DEV-1483): it adds no
/// profile to iCloud when iCloud has one, and doesn't bring back the empty ones other Macs deleted.
///
/// The Defaults here are as a real first launch writes them: not flagged `isStarter`, which no app
/// code sets.
@Suite(.dependency(\.uuid, .incrementing), .timeLimit(.minutes(1)))
struct AbandonedProfileTests {
	// A's workspace: a profile the person uses.
	private let personal: UUID = UUID(1)
	private let home: UUID = UUID(10)

	// An empty Default an earlier Mac uploaded.
	private let oldDefault: UUID = UUID(50)
	private let oldDefaultSpace: UUID = UUID(51)

	// B's first-launch Default, with a page open in it.
	private let bDefault: UUID = UUID(101)
	private let bDefaultSpace: UUID = UUID(110)
	private let bOpenTab: UUID = UUID(130)

	private func seedPersonal(_ mac: TestMac) throws {
		try edit(mac.organization) { db in
			try db.seed {
				ProfileRecord(id: personal, name: "Personal", position: "V")
				SpaceRecord(id: home, profileID: personal, name: "Home", position: "V")
				PinnedTabRecord(id: UUID(20), spaceID: home, title: "Mail", url: "https://mail.example", position: "V")
			}
		}
	}

	private func seedFirstLaunch(_ mac: TestMac, profile: UUID, space: UUID, openTab: UUID? = nil) throws {
		try edit(mac.organization) { db in
			try db.seed {
				ProfileRecord(id: profile, name: ProvisionalProfile.name, position: "V")
				SpaceRecord(id: space, profileID: profile, name: ProvisionalProfile.name, position: "V")
			}
			if let openTab {
				try db.seed { RegularTabRecord(id: openTab, spaceID: space, position: "V") }
			}
		}
	}

	/// The profiles iCloud has.
	private func profilesInCloud(_ cloud: TestCloud) -> Set<UUID> {
		Set(cloud.records(.organization).compactMap { record in
			guard record.recordType == ProfileRecord.tableName else { return nil }

			return record.recordID.recordName.split(separator: ":").first.flatMap { UUID(uuidString: String($0)) }
		})
	}

	/// The profiles a Mac shows: its synced rows without what it deleted.
	private func shownProfiles(_ mac: TestMac) throws -> Set<UUID> {
		try mac.organization.read { db in
			let hidden: HiddenItems = try LocalDeletion.hiddenItems(db)
			return Set(try ProfileRecord.all.fetchAll(db).map(\.id).filter { !hidden.contains($0, in: ProfileRecord.tableName) })
		}
	}

	// MARK: - The line

	@Test
	func anUntouchedFirstLaunchProfileIsAbandonedAndAnythingOfThePersonsIsNot() {
		let profile: ProfileRecord = .init(id: bDefault, name: "Default", position: "V")
		let space: SpaceRecord = .init(id: bDefaultSpace, profileID: bDefault, name: "Default", position: "V")
		let empty: WorkspaceMerge.Snapshot = .init(profiles: [profile], spaces: [space])
		#expect(WorkspaceMerge.isAbandoned(profile, in: empty))
		#expect(WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile])))

		// Renamed, set up, given a second space or something in it: the person's own.
		var renamed: ProfileRecord = profile
		renamed.name = "Work"
		#expect(!WorkspaceMerge.isAbandoned(renamed, in: .init(profiles: [renamed], spaces: [space])))
		var setUp: ProfileRecord = profile
		setUp.searchEngine = "kagi"
		#expect(!WorkspaceMerge.isAbandoned(setUp, in: .init(profiles: [setUp], spaces: [space])))
		let second: SpaceRecord = .init(id: UUID(111), profileID: bDefault, name: "Default", position: "W")
		#expect(!WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile], spaces: [space, second])))
		var named: SpaceRecord = space
		named.name = "Reading"
		#expect(!WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile], spaces: [named])))
		let pin: PinnedTabRecord = .init(id: UUID(120), spaceID: bDefaultSpace, title: "A", url: "https://a.example", position: "V")
		#expect(!WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile], spaces: [space], pinnedTabs: [pin])))
		let favorite: FavoriteRecord = .init(id: UUID(121), profileID: bDefault, title: "A", url: "https://a.example", position: "V")
		#expect(!WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile], spaces: [space], favorites: [favorite])))
		let folder: FolderRecord = .init(id: UUID(122), spaceID: bDefaultSpace, name: "Read", position: "V")
		#expect(!WorkspaceMerge.isAbandoned(profile, in: .init(profiles: [profile], spaces: [space], folders: [folder])))
	}

	// MARK: - Joining

	@Test(arguments: [false, true])
	func aFreshMacJoiningAnAccountWithProfilesAddsNoEmptyDefault(mergesWhenJoining: Bool) async throws {
		let cloud: TestCloud = .init()
		let a: TestMac = try .init(cloud: cloud, mergesWhenJoining: mergesWhenJoining)
		let b: TestMac = try .init(cloud: cloud, mergesWhenJoining: mergesWhenJoining)
		defer {
			a.remove()
			b.remove()
		}
		try seedPersonal(a)
		try seedFirstLaunch(b, profile: bDefault, space: bDefaultSpace, openTab: bOpenTab)
		await a.sync.setEnabled(true)
		try await a.send()

		await b.sync.setEnabled(true)

		// B's Default gives way to Personal without asking, and its open page moves along.
		#expect(await b.sync.status.mergePreview == nil)
		#expect(try shownProfiles(b) == [personal])
		let tab: RegularTabRecord? = try await b.organization.read { db in try RegularTabRecord.find(bOpenTab).fetchOne(db) }
		#expect(tab?.spaceID == home)

		try await converge(a, b)
		#expect(profilesInCloud(cloud) == [personal])
		#expect(try shownProfiles(a) == [personal])
		#expect(try OrganizationRows(a.organization) == OrganizationRows(b.organization))
	}

	@Test
	func aFreshMacJoiningAnEmptyAccountUploadsItsDefault() async throws {
		let cloud: TestCloud = .init()
		let b: TestMac = try .init(cloud: cloud)
		defer { b.remove() }
		try seedFirstLaunch(b, profile: bDefault, space: bDefaultSpace)

		await b.sync.setEnabled(true)
		try await b.send()

		// iCloud needs a workspace: the first Mac's Default is it.
		#expect(profilesInCloud(cloud) == [bDefault])
		#expect(try shownProfiles(b) == [bDefault])
	}

	@Test
	func anEmptyDefaultDeletedOnMacAStaysGoneWhileMacBJoins() async throws {
		let cloud: TestCloud = .init()
		let a: TestMac = try .init(cloud: cloud)
		let b: TestMac = try .init(cloud: cloud)
		defer {
			a.remove()
			b.remove()
		}

		// A uses Personal; an earlier Mac's empty Default is in iCloud too, and A deleted it.
		try seedPersonal(a)
		try seedFirstLaunch(a, profile: oldDefault, space: oldDefaultSpace)
		await a.sync.setEnabled(true)
		try await a.send()
		let aDevice: UUID = try await a.organization.write { db in try LocalDeletion.deviceID(db) }
		try edit(a.organization) { db in
			_ = try LocalDeletion.hide(
				[(ProfileRecord.tableName, [oldDefault])],
				deviceID: aDevice,
				now: Date(),
				keepsElsewhere: true,
				db
			)
		}
		try await a.send()
		#expect(try shownProfiles(a) == [personal])

		try seedFirstLaunch(b, profile: bDefault, space: bDefaultSpace)
		await b.sync.setEnabled(true)

		// B doesn't take the Default A deleted: it deletes it too, from this Mac only, so nothing is
		// asked of any other Mac.
		let bDevice: UUID = try await b.organization.write { db in try LocalDeletion.deviceID(db) }
		let bDeletion: DeletionRecord? = try await b.organization.read { db in
			try DeletionRecord.where { $0.itemID.eq(oldDefault) && $0.deviceID.eq(bDevice) }.fetchOne(db)
		}
		#expect(bDeletion?.keepsElsewhere == true)

		// Nor does it upload its own Default, or show the one A deleted.
		try await b.send()
		#expect(!profilesInCloud(cloud).contains(bDefault))
		try await b.fetch()
		#expect(try shownProfiles(b) == [personal])

		// Every Mac deleted it now, so it goes from iCloud for good.
		try await converge(a, b)
		#expect(profilesInCloud(cloud) == [personal])
		#expect(try shownProfiles(a) == [personal])
		#expect(try shownProfiles(b) == [personal])
	}

	@Test
	func aJoiningMacTakesNoEmptyDefaultsWhenICloudHasAProfileInUse() {
		let cloud: WorkspaceMerge.Snapshot = .init(
			profiles: [
				.init(id: personal, name: "Personal", position: "V"),
				.init(id: oldDefault, name: "Default", position: "W"),
			],
			spaces: [
				.init(id: home, profileID: personal, name: "Home", position: "V"),
				.init(id: oldDefaultSpace, profileID: oldDefault, name: "Default", position: "V"),
			]
		)
		let local: WorkspaceMerge.Snapshot = .init(
			profiles: [.init(id: bDefault, name: "Default", position: "V")],
			spaces: [.init(id: bDefaultSpace, profileID: bDefault, name: "Default", position: "V")]
		)
		let matching: WorkspaceMerge.Matching = WorkspaceMerge.match(local: local, cloud: cloud, macName: "B")
		#expect(matching.hiddenProfiles == [oldDefault])
		#expect(matching.profiles == [bDefault: personal])
		#expect(matching.spaces == [bDefaultSpace: home])
		#expect(!matching.plan.needsReview)
	}

	@Test
	func withOnlyEmptyDefaultsInICloudTheFirstStaysAndTheDeletedOnesDoNot() {
		let other: UUID = UUID(60)
		let cloud: WorkspaceMerge.Snapshot = .init(
			profiles: [
				.init(id: oldDefault, name: "Default", position: "V"),
				.init(id: other, name: "Default", position: "W"),
				.init(id: UUID(70), name: "Default", position: "X"),
			],
			deletions: [
				.init(id: UUID(80), itemID: oldDefault, itemTable: ProfileRecord.tableName, deviceID: UUID(90), deletedAt: 0, keepsElsewhere: true),
			]
		)
		let local: WorkspaceMerge.Snapshot = .init(profiles: [.init(id: bDefault, name: "Default", position: "V")])
		let matching: WorkspaceMerge.Matching = WorkspaceMerge.match(local: local, cloud: cloud, macName: "B")
		#expect(matching.hiddenProfiles == [oldDefault, UUID(70)])
		#expect(matching.profiles == [bDefault: other])
	}

	@Test
	func aProfileRemovedFromICloudIsNoMergeTarget() {
		let cloud: WorkspaceMerge.Snapshot = .init(
			profiles: [.init(id: personal, name: "Work", position: "V")],
			spaces: [.init(id: home, profileID: personal, name: "Home", position: "V")],
			pinnedTabs: [.init(id: UUID(20), spaceID: home, title: "Mail", url: "https://mail.example", position: "V")],
			deletions: [
				.init(id: UUID(80), itemID: personal, itemTable: ProfileRecord.tableName, deviceID: UUID(90), deletedAt: 0),
			]
		)
		let local: WorkspaceMerge.Snapshot = .init(
			profiles: [.init(id: UUID(200), name: "Work", position: "V")],
			spaces: [.init(id: UUID(201), profileID: UUID(200), name: "Desk", position: "V")]
		)
		let matching: WorkspaceMerge.Matching = WorkspaceMerge.match(local: local, cloud: cloud, macName: "B")
		#expect(matching.profiles.isEmpty)
		#expect(matching.plan.addedProfiles.map(\.id) == [UUID(200)])
	}
}
