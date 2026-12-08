import CloudKit
import ConcurrencyExtras
import Foundation
@testable import SQLiteData
import Testing
import WorkspaceDatabase
@testable import WorkspaceSync
import _TestSupport

/// Settings › Sync › iCloud Data (DEV-1484): what Arx keeps in iCloud, a forced Delete from iCloud
/// that a rejoining Mac doesn't undo, and removing a Mac that's gone. Two Macs over the test cloud.
@Suite(.dependency(\.uuid, .incrementing), .timeLimit(.minutes(1)))
struct ICloudInventoryTests {
	private let personal: UUID = UUID(1)
	private let home: UUID = UUID(2)
	private let work: UUID = UUID(3)
	private let emptyDefault: UUID = UUID(4)
	private let emptyDefaultSpace: UUID = UUID(5)

	private func seed(_ mac: TestMac) throws {
		try edit(mac.organization) { db in
			try db.seed {
				ProfileRecord(id: personal, name: "Personal", position: "V")
				SpaceRecord(id: home, profileID: personal, name: "Home", position: "V")
				SpaceRecord(id: work, profileID: personal, name: "Work", position: "W")
				PinnedTabRecord(id: UUID(20), spaceID: home, title: "Mail", url: "https://mail.example", position: "V")
				ProfileRecord(id: emptyDefault, name: "Default", position: "W")
				SpaceRecord(id: emptyDefaultSpace, profileID: emptyDefault, name: "Default", position: "V")
			}
		}
	}

	private func twoMacs(_ cloud: TestCloud) async throws -> (TestMac, TestMac) {
		let a: TestMac = try .init(cloud: cloud, name: "Mac A")
		let b: TestMac = try .init(cloud: cloud, name: "Mac B")
		try seed(a)
		for mac in [a, b] {
			await mac.sync.setEnabled(true)
		}
		try await converge(a, b)
		return (a, b)
	}

	private func deviceID(_ mac: TestMac) throws -> UUID {
		try mac.organization.write { db in try LocalDeletion.deviceID(db) }
	}

	private func spaces(_ mac: TestMac) throws -> Set<UUID> {
		try mac.organization.read { db in Set(try SpaceRecord.all.fetchAll(db).map(\.id)) }
	}

	private func inCloud(_ cloud: TestCloud, _ id: UUID) -> Bool {
		cloud.records(.organization).contains { record in
			record.recordID.recordName.split(separator: ":").first.flatMap { UUID(uuidString: String($0)) } == id
		}
	}

	@Test
	func theInventoryListsWhoKeepsEachItemItsUseAndWhatLooksAbandoned() async throws {
		let cloud: TestCloud = .init()
		let (a, b): (TestMac, TestMac) = try await twoMacs(cloud)
		defer {
			a.remove()
			b.remove()
		}
		let aID: UUID = try deviceID(a)
		let bID: UUID = try deviceID(b)

		// A used Home; B deleted Work from this Mac only.
		let used: Date = .init(timeIntervalSince1970: 1_800_000_000)
		try edit(a.organization) { db in
			try UsageRecord.insert {
				UsageRecord(
					id: LocalDeletion.rowID(item: home, table: nil, device: aID),
					itemID: home,
					itemTable: SpaceRecord.tableName,
					deviceID: aID,
					lastUsed: used.timeIntervalSince1970
				)
			}
			.execute(db)
		}
		try edit(b.organization) { db in
			_ = try LocalDeletion.hide([(SpaceRecord.tableName, [work])], deviceID: bID, now: used, keepsElsewhere: true, db)
		}
		try await converge(a, b)

		let inventory: ICloudInventory = try #require(await b.sync.iCloudInventory())
		#expect(inventory.profiles.map(\.id) == [personal, emptyDefault])
		let homeItem: ICloudInventory.Item = try #require(inventory.items.first { $0.id == home })
		#expect(Set(homeItem.keptBy) == [aID, bID])
		#expect(homeItem.lastUses == [aID: used])
		#expect(!homeItem.looksAbandoned)

		// The profile counts its spaces' use.
		#expect(inventory.items.first { $0.id == personal }?.lastUsed == used)

		let workItem: ICloudInventory.Item = try #require(inventory.items.first { $0.id == work })
		#expect(workItem.keptBy == [aID])
		#expect(workItem.deletions.map(\.deviceID) == [bID])
		#expect(workItem.deletions.first?.removesFromICloud == false)
		#expect(!workItem.isShownHere)
		#expect(inventory.markedDeleted.map(\.id) == [work])

		#expect(inventory.items.first { $0.id == emptyDefault }?.looksAbandoned == true)
		#expect(inventory.items.first { $0.id == emptyDefaultSpace }?.looksAbandoned == true)
		#expect(inventory.macsLosing([personal]) == [aID, bID])
	}

	@Test
	func deleteFromICloudTakesTheItemFromEveryMacNow() async throws {
		let cloud: TestCloud = .init()
		let (a, b): (TestMac, TestMac) = try await twoMacs(cloud)
		defer {
			a.remove()
			b.remove()
		}

		let deleted: [UUID] = await b.sync.deleteFromICloud(items: [emptyDefault])
		#expect(deleted == [emptyDefault])
		#expect(try !spaces(b).contains(emptyDefaultSpace))
		try await converge(a, b)
		#expect(!inCloud(cloud, emptyDefault))
		#expect(!inCloud(cloud, emptyDefaultSpace))
		#expect(try !spaces(a).contains(emptyDefaultSpace))
		#expect(try OrganizationRows(a.organization) == OrganizationRows(b.organization))
	}

	@Test
	func aForcedDeletionStaysGoneWhenAMacThatLeftRejoins() async throws {
		let cloud: TestCloud = .init()
		let (a, b): (TestMac, TestMac) = try await twoMacs(cloud)
		defer {
			a.remove()
			b.remove()
		}

		// A leaves Profiles and spaces, keeping Work; B deletes Work from iCloud meanwhile.
		await a.sync.setCategory(.organization, isEnabled: false)
		try await b.fetch()
		_ = await b.sync.deleteFromICloud(items: [work])
		try await b.send()
		#expect(try spaces(a).contains(work))

		// A's rejoin brings back what a purge took without it, but not this.
		await a.sync.setCategory(.organization, isEnabled: true)
		#expect(await a.sync.currentSettings.pendingMerges.isEmpty)
		#expect(try !spaces(a).contains(work))
		try await converge(a, b)
		#expect(!inCloud(cloud, work))
		#expect(try !spaces(b).contains(work))
		#expect(try spaces(a).contains(home))
	}

	@Test
	func deleteFromICloudKeepsASpaceToShow() async throws {
		let cloud: TestCloud = .init()
		let (a, b): (TestMac, TestMac) = try await twoMacs(cloud)
		defer {
			a.remove()
			b.remove()
		}

		let inventory: ICloudInventory = try #require(await b.sync.iCloudInventory())
		#expect(inventory.leavesThisMacEmpty(deleting: [personal, emptyDefault]))
		#expect(!inventory.leavesThisMacEmpty(deleting: [emptyDefault]))
		#expect(await b.sync.deleteFromICloud(items: [personal, emptyDefault]).isEmpty)
		#expect(try spaces(b).count == 3)
	}

	@Test
	func aRemovedMacStopsCountingUntilItSyncsAgain() async throws {
		let cloud: TestCloud = .init()
		let (a, b): (TestMac, TestMac) = try await twoMacs(cloud)
		defer {
			a.remove()
			b.remove()
		}
		let aID: UUID = try deviceID(a)
		try await b.fetch()
		await b.sync.refreshStatus()
		#expect(await b.sync.status.devices(syncing: .organization).map(\.name) == ["Mac B", "Mac A"])

		// This Mac can't be removed.
		await b.sync.removeDevice(try deviceID(b))
		await b.sync.removeDevice(aID)
		#expect(await b.sync.status.devices(syncing: .organization).map(\.name) == ["Mac B"])
		let departed: Set<UUID> = try await b.devices.read { db in try DeviceDirectory.departedDevices(db, from: .organization) }
		#expect(departed == [aID])
	}
}
