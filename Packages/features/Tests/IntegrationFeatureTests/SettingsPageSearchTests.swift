import BrowserCore
import CustomDump
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture

/// DEV-1557: the search in a list page's bar (Feature Flags, WebKit sites, Sites kept loaded), and
/// the sidebar's search finding each feature flag.
@MainActor
@Suite(.dependencies)
internal struct SettingsPageSearchTests {
	/// Every flag has its own entry under Advanced › Feature Flags, found first by its `ARX_*`
	/// variable and by its name.
	@Test
	internal func theSidebarFindsEveryFlag() throws {
		let index = SettingsCategory.searchIndex
		for flag in FeatureFlag.allCases {
			let entry = try #require(index.first { $0.destination == .featureFlag(flag) }, "\(flag)")
			expectNoDifference(entry.path, "Advanced › Feature Flags › \(flag.title)")
			expectNoDifference(index.matching(flag.name).first?.destination, .featureFlag(flag))
			#expect(index.matching(flag.title).contains { $0.destination == .featureFlag(flag) }, "\(flag)")
		}
	}

	/// A flag comes after every setting the same words find.
	@Test
	internal func settingsComeBeforeFlags() {
		let results = SettingsCategory.searchIndex.matching("blur")
		let firstFlag = results.firstIndex { $0.destination.featureFlag != nil }
		#expect(firstFlag != nil)
		if let firstFlag {
			#expect(results[firstFlag...].allSatisfy { $0.destination.featureFlag != nil })
		}
		#expect(results.first?.destination.featureFlag == nil)
		#expect(results.contains { $0.destination == .row(.appearance, .windowMaterial) })
		#expect(results.contains { $0.destination == .row(.appearance, .transparentPageBlur) })
	}

	@Test
	internal func aFlagsIDReadsBack() {
		expectNoDifference(SettingsDestination.featureFlag(.readingMode).id, "flag/ARX_READING_MODE")
		expectNoDifference(SettingsDestination(id: "flag/ARX_READING_MODE"), .featureFlag(.readingMode))
		expectNoDifference(SettingsDestination(id: "flag/ARX_NOT_A_FLAG"), nil)
	}

	/// A found flag opens Feature Flags with the whole list, scrolls to the flag and highlights it
	/// for a moment.
	@Test
	internal func choosingAFlagOpensFeatureFlagsAndHighlightsIt() async {
		let clock = TestClock()
		var state = SettingsFeature.State()
		state.category = .advanced
		state.page = .featureFlags
		state.pageQuery = "webkit"
		let store = TestStore(initialState: state) {
			SettingsFeature()
		} withDependencies: {
			$0.continuousClock = clock
		}
		await store.send(.ui(.searchResultChosen(.featureFlag(.readingMode)))) {
			$0.pageQuery = ""
			$0.highlightedFeatureFlag = .readingMode
		}
		await clock.advance(by: SettingsFeature.highlightDuration)
		await store.receive(\.event.featureFlagHighlightEnded) {
			$0.highlightedFeatureFlag = nil
		}
		await store.send(.ui(.searchResultChosen(.featureFlag(.darkPages)))) {
			$0.highlightedFeatureFlag = .darkPages
		}
		await store.send(.ui(.categorySelected(.general))) {
			$0.category = .general
			$0.page = nil
			$0.highlightedFeatureFlag = nil
		}
	}

	/// The query belongs to the page in front: another page, Back or another pane empties it.
	@Test
	internal func thePageQueryEndsWithItsPage() async {
		let store = TestStore(initialState: SettingsFeature.State()) {
			SettingsFeature()
		}
		await store.send(.ui(.searchResultChosen(.page(.webKitSites)))) {
			$0.category = .advanced
			$0.page = .webKitSites
		}
		await store.send(.ui(.pageQueryChanged("netflix"))) {
			$0.pageQuery = "netflix"
		}
		await store.send(.ui(.pagePresented(.webKitSites)))
		await store.send(.ui(.pagePresented(.featureFlags))) {
			$0.page = .featureFlags
			$0.pageQuery = ""
		}
		await store.send(.ui(.pageQueryChanged("peek"))) {
			$0.pageQuery = "peek"
		}
		await store.send(.ui(.pagePresented(nil))) {
			$0.page = nil
			$0.pageQuery = ""
		}
		await store.send(.ui(.pagePresented(.keptLoadedSites))) {
			$0.page = .keptLoadedSites
		}
		await store.send(.ui(.pageQueryChanged("mail"))) {
			$0.pageQuery = "mail"
		}
		await store.send(.ui(.categorySelected(.links))) {
			$0.category = .links
			$0.page = nil
			$0.pageQuery = ""
		}
	}

	/// Feature Flags' search: every word in the flag's name, description or variable, ignoring
	/// case and accents.
	@Test
	internal func featureFlagsFilterByNameDescriptionAndVariable() {
		expectNoDifference(FeatureFlag.matching(""), FeatureFlag.allCases)
		expectNoDifference(FeatureFlag.matching("   "), FeatureFlag.allCases)
		#expect(FeatureFlag.matching("ARX_READING_MODE") == [.readingMode])
		#expect(FeatureFlag.matching("arx_reading_mode") == [.readingMode])
		#expect(FeatureFlag.matching(FeatureFlag.darkPages.title.uppercased()).contains(.darkPages))
		#expect(FeatureFlag.matching("DÁRK " + FeatureFlag.darkPages.title.split(separator: " ").last!).contains(.darkPages))
		let word = String(FeatureFlag.widevine.detail.split(separator: " ").max { $0.count < $1.count }!)
		#expect(FeatureFlag.matching(word).contains(.widevine))
		expectNoDifference(FeatureFlag.matching("zzqx no such flag"), [])
	}

	/// The site lists' search: every word in the address, or for a kept-loaded site in its
	/// profile's name.
	@Test
	internal func siteListsFilterByAddressAndProfile() {
		let sites = ["netflix.com", "music.apple.com", "tv.apple.com"]
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: ""), sites)
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: "APPLE"), ["music.apple.com", "tv.apple.com"])
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: "apple tv"), ["tv.apple.com"])
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: "hulu"), [])
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: "work", owner: "Work"), sites)
		expectNoDifference(SettingsSiteSearch.sites(sites, matching: "work netflix", owner: "Work"), ["netflix.com"])
		#expect(SettingsSiteSearch.isEmpty(" \n"))
	}

	/// The pages whose list the bar's search filters; the others have none or their own.
	@Test
	internal func onlyTheListPagesHaveTheSearch() {
		let searched = Set(SettingsPage.allCases.filter { $0.searchPlaceholder != nil })
		expectNoDifference(searched, [.featureFlags, .webKitSites, .keptLoadedSites])
	}
}
