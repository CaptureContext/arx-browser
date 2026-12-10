import AppKit
import BrowserCore
import BrowserEngineClient
import BrowserExtensionsClient
import ComposableArchitecture
import Foundation
@testable import SettingsFeature
import SwiftUI
import Testing

/// Max on a normal build (DEV-1487): "iCloud extension toggle is missing in sign-in settings".
/// The profile page read the profile's extensions from a modifier on a row that draws nothing until
/// they're read, and SwiftUI starts no task for a view that draws nothing: the read never ran, so
/// neither the switch nor the row to get iCloud Passwords ever showed.
@MainActor
@Suite
internal struct SignInSourcesPageICloudTests {
	@Test
	internal func aProfilesPageReadsItsExtensionsAndShowsTheSwitch() async throws {
		let work: Profile = .init(id: .init(rawValue: UUID()), name: "Work")
		let reads: LockIsolated<[Profile.ID]> = .init([])
		let inventory: BrowserExtensionInventory = .init(
			id: UUID(),
			profileID: work.id,
			revision: 1,
			extensions: [
				.init(
					id: BrowserExtension.iCloudPasswordsID,
					name: "iCloud Passwords",
					version: "1",
					state: .enabled,
					canEnable: true,
					canDisable: true
				),
			]
		)
		let store: StoreOf<SettingsFeature> = withDependencies {
			$0.browserExtensions = .init(
				isAvailable: true,
				inspect: { profileID in
					reads.withValue { $0.append(profileID) }
					return inventory
				}
			)
		} operation: {
			Store(initialState: SettingsFeature.State(selectedProfileID: work.id)) { SettingsFeature() }
		}

		// Nothing has read the profile's extensions: no Extensions sheet, no earlier page.
		#expect(store.state.iCloudPasswords(work.id) == nil)

		let window: NSWindow = .init(
			contentRect: CGRect(x: 0, y: 0, width: 620, height: 900),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.contentView = NSHostingView(rootView: SettingsSignInSourcesPage(store: store, profile: work))
		window.contentView?.layoutSubtreeIfNeeded()
		defer { window.contentView = nil }

		for _ in 0..<50 where store.state.iCloudPasswords(work.id) == nil {
			try await Task.sleep(for: .milliseconds(20))
			window.contentView?.layoutSubtreeIfNeeded()
		}

		#expect(reads.value.contains(work.id))
		#expect(store.state.iCloudPasswords(work.id)?.state == .enabled)
	}
}
