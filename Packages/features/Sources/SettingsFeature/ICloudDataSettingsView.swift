import AppUI
import SwiftUI
import WorkspaceSync
import _ComposableArchitecture

/// Settings › Sync › iCloud Data (DEV-1484): the profiles and spaces Arx keeps in iCloud, with the
/// Macs that keep each, its last use and whether it looks abandoned (DEV-1483); what's deleted but
/// still stored; Delete from iCloud for one item or a selection, which goes from every Mac now; and
/// the Macs that sync, with Remove for one that's gone.
internal struct ICloudDataSettingsView: View {
	internal let store: StoreOf<ICloudSyncSettingsFeature>

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			if let inventory = store.inventory {
				itemsSection(inventory)
				deletedSection(inventory)
			} else {
				ProgressView()
					.controlSize(.small)
					.frame(maxWidth: .infinity)
			}
			macsSection
		}
		.task { store.send(.ui(.iCloudDataAppeared)) }
		.confirmationDialog(
			confirmationTitle,
			isPresented: Binding(
				get: { store.confirmingDeletion != nil },
				set: { if !$0 { store.send(.ui(.cancelDeleteFromICloud)) } }
			),
			titleVisibility: .visible
		) {
			Button(String.localized(.appUI.settings.iCloudSync.data.confirm), role: .destructive) {
				store.send(.ui(.confirmDeleteFromICloud))
			}
		} message: {
			Text(confirmationMessage)
		}
		.confirmationDialog(
			String.localized(.appUI.settings.iCloudSync.data.removeMacTitle(removingName)),
			isPresented: Binding(
				get: { store.confirmingDeviceRemoval != nil },
				set: { if !$0 { store.send(.ui(.cancelRemoveDevice)) } }
			),
			titleVisibility: .visible
		) {
			Button(String.localized(.appUI.settings.iCloudSync.data.removeMacConfirm), role: .destructive) {
				store.send(.ui(.confirmRemoveDevice))
			}
		} message: {
			Text(localized: .appUI.settings.iCloudSync.data.removeMacMessage)
		}
	}

	// MARK: - Profiles and spaces

	@ViewBuilder
	private func itemsSection(_ inventory: ICloudInventory) -> some View {
		SettingsSection(
			String.localized(.appUI.settings.iCloudSync.data.itemsSection),
			caption: String.localized(.appUI.settings.iCloudSync.data.caption),
			footer: String.localized(.appUI.settings.iCloudSync.data.itemsFooter)
		) {
			if inventory.profiles.isEmpty {
				Text(localized: .appUI.settings.iCloudSync.data.empty)
					.foregroundStyle(.secondary)
					.settingsRow()
			}
			ForEach(inventory.profiles) { profile in
				itemRow(profile, in: inventory)
				ForEach(inventory.spaces(of: profile.id)) { space in
					itemRow(space, in: inventory)
						.padding(.leading, 16)
				}
			}
			if !store.selection.isEmpty {
				HStack {
					Spacer()
					if store.isDeleting {
						ProgressView()
							.controlSize(.small)
					}
					Button(String.localized(.appUI.settings.iCloudSync.data.deleteSelected(store.selection.count))) {
						store.send(.ui(.deleteFromICloud(store.selection)))
					}
					.disabled(store.isDeleting || inventory.leavesThisMacEmpty(deleting: store.selection))
					.help(
						inventory.leavesThisMacEmpty(deleting: store.selection)
						? String.localized(.appUI.settings.iCloudSync.data.lastSpace)
						: ""
					)
				}
				.settingsRow()
			}
		}
	}

	@ViewBuilder
	private func deletedSection(_ inventory: ICloudInventory) -> some View {
		SettingsSection(
			String.localized(.appUI.settings.iCloudSync.data.deletedSection),
			caption: String.localized(.appUI.settings.iCloudSync.data.deletedCaption)
		) {
			if inventory.markedDeleted.isEmpty {
				Text(localized: .appUI.settings.iCloudSync.data.deletedEmpty)
					.foregroundStyle(.secondary)
					.settingsRow()
			}
			ForEach(inventory.markedDeleted) { item in
				itemRow(item, in: inventory)
			}
		}
	}

	/// A profile or space: a checkbox for the selection, what's known of it, and its own Delete from
	/// iCloud.
	private func itemRow(
		_ item: ICloudInventory.Item,
		in inventory: ICloudInventory
	) -> some View {
		let isLast: Bool = inventory.leavesThisMacEmpty(deleting: [item.id])
		return HStack(alignment: .top, spacing: 10) {
			Toggle(
				String.localized(.appUI.settings.iCloudSync.data.select(item.name)),
				isOn: Binding(
					get: { store.selection.contains(item.id) },
					set: { store.send(.ui(.setSelected(item.id, $0))) }
				)
			)
			.toggleStyle(.checkbox)
			.labelsHidden()
			VStack(alignment: .leading, spacing: 2) {
				Label(item.name, systemImage: item.kind == .profile ? "person.crop.circle" : "square.stack")
				ForEach(details(item), id: \.self) { line in
					Text(line)
						.font(SettingsTypography.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				if item.looksAbandoned {
					Text(localized: .appUI.settings.iCloudSync.data.looksAbandoned)
						.font(SettingsTypography.caption)
						.foregroundStyle(.orange)
				}
			}
			Spacer(minLength: 12)
			Button(String.localized(.appUI.settings.iCloudSync.data.deleteButton)) {
				store.send(.ui(.deleteFromICloud([item.id])))
			}
			.disabled(store.isDeleting || isLast)
			.help(isLast ? String.localized(.appUI.settings.iCloudSync.data.lastSpace) : "")
		}
		.settingsRow()
	}

	/// Which Macs keep it, its last use, whether this Mac shows it, and each Mac's deletion.
	private func details(_ item: ICloudInventory.Item) -> [String] {
		var lines: [String] = []
		let keptBy: [String] = item.keptBy.map(macName)
		lines.append(
			keptBy.isEmpty
			? String.localized(.appUI.settings.iCloudSync.data.keptByNone)
			: String.localized(.appUI.settings.iCloudSync.data.keptBy(keptBy.formatted(.list(type: .and))))
		)
		if let (device, date) = item.lastUses.max(by: { $0.value < $1.value }) {
			lines.append(String.localized(.appUI.settings.iCloudSync.data.lastUsed(relative(date), macName(device))))
		} else {
			lines.append(String.localized(.appUI.settings.iCloudSync.data.neverUsed))
		}
		if !item.isShownHere {
			lines.append(String.localized(.appUI.settings.iCloudSync.data.notShownHere))
		}
		for deletion in item.deletions {
			lines.append(
				deletion.removesFromICloud
				? String.localized(.appUI.settings.iCloudSync.data.removedOn(macName(deletion.deviceID), relative(deletion.deletedAt)))
				: String.localized(.appUI.settings.iCloudSync.data.deletedOn(macName(deletion.deviceID), relative(deletion.deletedAt)))
			)
		}
		return lines
	}

	// MARK: - Macs

	private var macsSection: some View {
		SettingsSection(
			String.localized(.appUI.settings.iCloudSync.data.macsSection),
			caption: String.localized(.appUI.settings.iCloudSync.data.macsCaption)
		) {
			ForEach(store.status.devices) { device in
				HStack {
					Text(macLine(device))
					Spacer(minLength: 12)
					if !device.isThisMac, device.stoppedAt == nil {
						Button(String.localized(.appUI.settings.iCloudSync.data.removeMac)) {
							store.send(.ui(.removeDevice(device.id)))
						}
					}
				}
				.settingsRow()
			}
		}
	}

	private func macLine(_ device: SyncDevice) -> String {
		if device.isThisMac {
			return String.localized(.appUI.settings.iCloudSync.device.thisMac)
		}
		if let stoppedAt = device.stoppedAt {
			return String.localized(.appUI.settings.iCloudSync.data.macStopped(device.name, relative(stoppedAt)))
		}
		return String.localized(.appUI.settings.iCloudSync.device.seen(device.name, relative(device.lastSeen)))
	}

	// MARK: - Confirmation

	private var confirmationTitle: String {
		let ids: Set<UUID> = store.confirmingDeletion ?? []
		if ids.count == 1, let id = ids.first, let item = store.inventory?.items.first(where: { $0.id == id }) {
			return String.localized(.appUI.settings.iCloudSync.data.confirmTitle(item.name))
		}
		return String.localized(.appUI.settings.iCloudSync.data.confirmTitleCount(ids.count))
	}

	/// Names the Macs that lose it.
	private var confirmationMessage: String {
		let macs: [String] = (store.inventory?.macsLosing(store.confirmingDeletion ?? []) ?? [])
			.map(macName)
			.sorted()
		return macs.isEmpty
		? String.localized(.appUI.settings.iCloudSync.data.confirmMessageNoMacs)
		: String.localized(.appUI.settings.iCloudSync.data.confirmMessage(macs.formatted(.list(type: .and))))
	}

	private var removingName: String {
		store.confirmingDeviceRemoval.flatMap(store.status.deviceName) ?? ""
	}

	// MARK: - Names

	private func macName(_ id: UUID) -> String {
		if let device = store.status.devices.first(where: { $0.id == id }) {
			return device.isThisMac ? String.localized(.appUI.settings.iCloudSync.device.thisMac) : device.name
		}
		return String.localized(.appUI.settings.iCloudSync.data.unknownMac)
	}

	private func relative(_ date: Date) -> String {
		date.formatted(.relative(presentation: .named))
	}
}
