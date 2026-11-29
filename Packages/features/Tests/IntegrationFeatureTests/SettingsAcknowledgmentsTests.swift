import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture

@testable import AppFeature

/// Settings › Arx › Acknowledgments: its entries, its search words, and its links, which open in a
/// new tab.
@Suite(.dependencies)
@MainActor
internal struct SettingsAcknowledgmentsTests {
	@Test
	internal func eachEntryIsListedOnceWithAnHTTPSSite() {
		let entries = SettingsAcknowledgment.Group.allCases.flatMap(\.entries)
		expectNoDifference(
			entries.map(\.id),
			[
				"arc", "craft", "raycast", "radian",
				"yab",
				"composableArchitecture", "pointFree",
				"chromium", "helium",
				"ardia", "orbit",
			]
		)
		for entry in entries {
			#expect(entry.url.scheme == "https", "\(entry.id)")
			#expect(entry.url.absoluteString == entry.url.absoluteString.lowercased(), "\(entry.id)")
			#expect(!entry.name.isEmpty && !entry.reason.isEmpty, "\(entry.id)")
		}
		expectNoDifference(SettingsAcknowledgment.pointFree.site, "pointfree.co")
		expectNoDifference(SettingsAcknowledgment.radian.site, "radian.to")

		// Orbit Browser, the Chromium browser by emilnator, not another project of the same name.
		expectNoDifference(SettingsAcknowledgment.orbit.url.absoluteString, "https://browsewithorbit.com")
	}

	/// Every entry has a bundled logo; the first-letter tile stays for an entry without one.
	@Test
	internal func theBundledLogosBelongToTheirRows() {
		let logos = SettingsAcknowledgment.Group.allCases.flatMap(\.entries).map { "\($0.id): \($0.logo.map { "\($0)" } ?? "letter")" }
		expectNoDifference(
			logos,
			[
				"arc: arc", "craft: craft", "raycast: raycast", "radian: radian",
				"yab: yab",
				"composableArchitecture: pointFree", "pointFree: pointFree",
				"chromium: chromium", "helium: helium",
				"ardia: ardia", "orbit: orbit",
			]
		)
		#expect(SettingsAcknowledgment.Logo.pointFree.fillsTile)
		#expect(SettingsAcknowledgment.Logo.chromium.fillsTile)
		#expect(SettingsAcknowledgment.Logo.radian.fillsTile)
		#expect(!SettingsAcknowledgment.Logo.helium.fillsTile)
		#expect(SettingsAcknowledgment.Logo.orbit.interpolation == .none)
	}

	@Test(arguments: ["acknowledgments", "Acknowledgments", "credits", "thanks", "inspiration", "Radian"])
	internal func searchFindsThePage(_ query: String) {
		let results = SettingsCategory.searchIndex.matching(query)
		expectNoDifference(results.first?.destination, .page(.acknowledgments))
	}

	@Test
	internal func thePageSetsNothing() {
		expectNoDifference(SettingsDestination.page(.acknowledgments).access, .ui)
		expectNoDifference(SettingsPage.acknowledgments.category, .arx)
	}

	@Test
	internal func anEntryAsksForItsSite() async {
		let store = TestStore(initialState: SettingsArx.State()) { SettingsArx() }
		let url = SettingsAcknowledgment.helium.url

		await store.send(.ui(.openAcknowledgment(url)))
		await store.receive(\.delegate.openAcknowledgment, url)
	}

	@Test
	internal func anEntryOpensItsSiteInANewTab() async {
		let organization = IntegrationFeatureTests().fixture()
		let initial: AppFeature.State = .init(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		let store = TestStore(initialState: initial) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		let url = SettingsAcknowledgment.chromium.url

		await store.send(.settings(.arx(.ui(.openAcknowledgment(url)))))
		await store.receive(\.settings.arx.delegate.openAcknowledgment)
		await store.receive(\.main.ui.openInNewTab, url)
		await store.skipReceivedActions()
		#expect(store.state.main.sidebar.selectedTab?.restoration.url == url)
	}
}
