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
}
