import Foundation
import SettingsFeature
import Testing
import WorkspaceDatabase
import WorkspaceSync
import _ComposableArchitecture

/// Settings › Sync › iCloud Data (DEV-1484): the inventory, Delete from iCloud that asks first and
/// never takes this Mac's last space, and removing a Mac that's gone.
@Suite(.dependencies)
@MainActor
internal struct ICloudDataSettingsTests {
	private let thisMac: UUID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
	private let otherMac: UUID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
	private let personal: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
	private let home: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
	private let emptyDefault: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
	private let emptyDefaultSpace: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

	private var inventory: ICloudInventory {
		.init(items: [
			.init(id: personal, kind: .profile, name: "Personal", keptBy: [thisMac, otherMac]),
			.init(id: home, kind: .space, name: "Home", profileID: personal, keptBy: [thisMac, otherMac]),
			.init(id: emptyDefault, kind: .profile, name: "Default", keptBy: [otherMac], looksAbandoned: true),
			.init(id: emptyDefaultSpace, kind: .space, name: "Default", profileID: emptyDefault, keptBy: [otherMac], looksAbandoned: true),
		])
	}

	@Test
	internal func deleteFromICloudAsksNamingTheMacsThenDeletes() async {
		let deleted: LockIsolated<[Set<UUID>]> = .init([])
		let inventory: ICloudInventory = inventory
		let emptyDefault: UUID = emptyDefault
		let after: ICloudInventory = .init(items: inventory.items.filter { $0.profileID != emptyDefault && $0.id != emptyDefault })
		let store = TestStore(initialState: ICloudSyncSettingsFeature.State(isAvailable: true)) {
			ICloudSyncSettingsFeature()
		} withDependencies: {
			$0.workspaceSync.iCloudInventory = { deleted.value.isEmpty ? inventory : after }
			$0.workspaceSync.deleteFromICloud = { ids in
				deleted.withValue { $0.append(ids) }
				return Array(ids)
			}
		}

		await store.send(.ui(.iCloudDataAppeared))
		await store.receive(\.event.inventoryLoaded) {
			$0.inventory = inventory
		}
		#expect(inventory.macsLosing([emptyDefault]) == [otherMac])

		await store.send(.ui(.setSelected(emptyDefault, true))) {
			$0.selection = [emptyDefault]
		}
		await store.send(.ui(.deleteFromICloud([emptyDefault]))) {
			$0.confirmingDeletion = [emptyDefault]
		}
		await store.send(.ui(.cancelDeleteFromICloud)) {
			$0.confirmingDeletion = nil
		}
		#expect(deleted.value.isEmpty)

		await store.send(.ui(.deleteFromICloud([emptyDefault]))) {
			$0.confirmingDeletion = [emptyDefault]
		}
		await store.send(.ui(.confirmDeleteFromICloud)) {
			$0.confirmingDeletion = nil
			$0.isDeleting = true
		}
		await store.receive(\.event.deletedFromICloud) {
			$0.isDeleting = false
			$0.selection = []
		}
		await store.receive(\.event.inventoryLoaded) {
			$0.inventory = after
		}
		#expect(deleted.value == [[emptyDefault]])
	}

	@Test
	internal func thisMacsLastSpaceIsNeverOffered() async {
		var state: ICloudSyncSettingsFeature.State = .init(isAvailable: true)
		state.inventory = inventory
		let store = TestStore(initialState: state) {
			ICloudSyncSettingsFeature()
		}

		#expect(inventory.leavesThisMacEmpty(deleting: [personal, emptyDefault]))
		await store.send(.ui(.deleteFromICloud([personal, emptyDefault])))
		await store.send(.ui(.deleteFromICloud([home, emptyDefaultSpace])))
	}

	@Test
	internal func removingAMacAsksFirstAndNeverThisOne() async {
		let removed: LockIsolated<[UUID]> = .init([])
		let thisMac: UUID = thisMac
		let otherMac: UUID = otherMac
		let store = TestStore(
			initialState: ICloudSyncSettingsFeature.State(
				isAvailable: true,
				status: .init(devices: [
					SyncDevice(id: thisMac, name: "Mac A", lastSeen: .distantPast, categories: [.organization], isThisMac: true),
					SyncDevice(id: otherMac, name: "Mac B", lastSeen: .distantPast, categories: [.organization]),
				])
			)
		) {
			ICloudSyncSettingsFeature()
		} withDependencies: {
			$0.workspaceSync.removeDevice = { id in removed.withValue { $0.append(id) } }
		}

		await store.send(.ui(.removeDevice(thisMac)))
		await store.send(.ui(.removeDevice(otherMac))) {
			$0.confirmingDeviceRemoval = otherMac
		}
		await store.send(.ui(.confirmRemoveDevice)) {
			$0.confirmingDeviceRemoval = nil
		}
		await store.receive(\.event.inventoryLoaded)
		#expect(removed.value == [otherMac])
	}
}
