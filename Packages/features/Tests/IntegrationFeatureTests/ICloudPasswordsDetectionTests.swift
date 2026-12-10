import BrowserCore
import BrowserExtensionsClient
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture

/// Settings offers to get Apple's iCloud Passwords only for a profile it has read and found
/// without it (DEV-1489). Before, a profile whose extensions it hadn't read (every profile but the
/// one the Extensions sheet last showed) read as missing, so the row offered it although the
/// extension was installed and working.
@MainActor
@Suite
internal struct ICloudPasswordsDetectionTests {
	private static let work: Profile = .init(id: .init(rawValue: UUID(1)), name: "Work")

	private static func extensions(_ installed: [String]) -> BrowserExtensionsClient {
		.init(
			isAvailable: true,
			inspect: { profileID in
				.init(
					id: UUID(7),
					profileID: profileID,
					revision: 1,
					extensions: installed.map { .init(id: $0, name: $0, version: "1", state: .enabled) }
				)
			}
		)
	}

	@Test
	internal func aProfileNotReadIsntOfferedIt() {
		// The Extensions sheet never opened for the profile: nothing says it's missing.
		let state = SettingsFeature.State(selectedProfileID: Self.work.id)
		#expect(state.hasICloudPasswords(Self.work.id) == nil)
		#expect(!state.offersICloudPasswords(Self.work.id))
	}

	@Test
	internal func aProfileWithItIsntOfferedIt() async {
		let store = TestStore(initialState: SettingsFeature.State(selectedProfileID: Self.work.id)) {
			SettingsFeature()
		} withDependencies: {
			$0.browserExtensions = Self.extensions([BrowserExtension.iCloudPasswordsID])
		}
		store.exhaustivity = .off

		await store.send(.ui(.iCloudPasswordsShown(Self.work.id)))
		await store.receive(\.event.iCloudPasswordsRead) {
			$0.iCloudPasswordsInstalled[Self.work.id] = true
		}
		#expect(store.state.hasICloudPasswords(Self.work.id) == true)
		#expect(!store.state.offersICloudPasswords(Self.work.id))
	}

	@Test
	internal func aProfileWithoutItIsOfferedIt() async {
		let store = TestStore(initialState: SettingsFeature.State(selectedProfileID: Self.work.id)) {
			SettingsFeature()
		} withDependencies: {
			$0.browserExtensions = Self.extensions(["cjpalhdlnbpafiamejdnhcphjbkeiagm"])
		}
		store.exhaustivity = .off

		await store.send(.ui(.iCloudPasswordsShown(Self.work.id)))
		await store.receive(\.event.iCloudPasswordsRead) {
			$0.iCloudPasswordsInstalled[Self.work.id] = false
		}
		#expect(store.state.offersICloudPasswords(Self.work.id))
	}

	@Test
	internal func extensionsThatCantBeReadOfferNothing() async {
		let store = TestStore(initialState: SettingsFeature.State(selectedProfileID: Self.work.id)) {
			SettingsFeature()
		} withDependencies: {
			$0.browserExtensions = .init(isAvailable: false)
		}
		store.exhaustivity = .off

		await store.send(.ui(.iCloudPasswordsShown(Self.work.id)))
		await store.receive(\.event.iCloudPasswordsRead)
		#expect(!store.state.offersICloudPasswords(Self.work.id))
	}

	/// DEV-1487: the Passwords and Passkeys page's switch turns iCloud Passwords off and on in the
	/// profile, as the Extensions sheet does, and shows what the profile has after.
	@Test
	internal func thePagesSwitchTurnsItOffAndOn() async {
		let id = BrowserExtension.iCloudPasswordsID
		let requests = LockIsolated<[BrowserExtensionAction]>([])
		let inventory: @Sendable (Profile.ID, UInt64, BrowserExtension.State) -> BrowserExtensionInventory = { profileID, revision, state in
			.init(id: UUID(7), profileID: profileID, revision: revision, extensions: [
				.init(
					id: id, name: "iCloud Passwords", version: "1", state: state,
					disableReasons: state == .disabled ? [.userAction] : [],
					canEnable: true, canDisable: true
				),
			])
		}
		let store = TestStore(initialState: SettingsFeature.State(selectedProfileID: Self.work.id)) {
			SettingsFeature()
		} withDependencies: {
			$0.browserExtensions = .init(
				isAvailable: true,
				inspect: { inventory($0, 1, .enabled) },
				manage: { request in
					requests.withValue { $0.append(request.action) }
					return inventory(request.profileID, request.revision + 1, request.action == .enable ? .enabled : .disabled)
				}
			)
		}
		store.exhaustivity = .off

		await store.send(.ui(.iCloudPasswordsShown(Self.work.id)))
		await store.receive(\.event.iCloudPasswordsInventory)
		#expect(store.state.iCloudPasswords(Self.work.id)?.state == .enabled)

		// Turning it on again does nothing: it's on.
		await store.send(.ui(.iCloudPasswordsEnabled(Self.work.id, true)))
		await store.send(.ui(.iCloudPasswordsEnabled(Self.work.id, false)))
		await store.receive(\.event.iCloudPasswordsInventory)
		#expect(store.state.iCloudPasswords(Self.work.id)?.state == .disabled)
		// Still installed: the Get row stays away.
		#expect(!store.state.offersICloudPasswords(Self.work.id))

		await store.send(.ui(.iCloudPasswordsEnabled(Self.work.id, true)))
		await store.receive(\.event.iCloudPasswordsInventory)
		#expect(store.state.iCloudPasswords(Self.work.id)?.state == .enabled)
		#expect(requests.value == [.disable, .enable])
	}
}
