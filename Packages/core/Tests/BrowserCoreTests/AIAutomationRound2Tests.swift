@testable import BrowserCore
import CustomDump
import Foundation
import Testing

/// DEV-1518: the new triggers and actions, each with its capabilities and tier, the places a tab
/// may move to, and Ask Before Applying as the "always ask" policy.
internal struct AIAutomationRound2Tests {
	private let profileID: Profile.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
	private let otherProfileID: Profile.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000009")!)
	private let spaceID: Space.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
	private let readingID: Space.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!)
	private let otherSpaceID: Space.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000008")!)
	private let folderID: Folder.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!)
	private let nestedID: Folder.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000007")!)
	private let tabID: Tab.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)

	@Test
	internal func eachActionDeclaresItsCapabilitiesAndTier() {
		expectNoDifference(AIAutomation.Action.moveTab.capabilities, [.read, .organize])
		#expect(AIAutomation.Action.moveTab.riskTier == .mutate)
		expectNoDifference(AIAutomation.Action.notify.capabilities, [.read])
		#expect(AIAutomation.Action.notify.riskTier == .read)
		#expect(!AIAutomation.Action.notify.canAskFirst)

		let download = AIAutomation(id: UUID(), name: "d", trigger: .downloadFinished, action: .notify)
		let scope = AIAutomationScope(automation: download, tabID: nil, profileID: profileID)
		expectNoDifference(scope.capabilities, [.read, .downloads])
		#expect(!scope.capabilities.contains(.organize))
	}

	@Test
	internal func aTriggerOffersOnlyItsActions() {
		#expect(throws: AIAutomation.Failure.unsupportedAction) {
			try AIAutomation(id: UUID(), name: "d", trigger: .downloadFinished, action: .renameTab).validate()
		}
		#expect(throws: AIAutomation.Failure.unsupportedAction) {
			try AIAutomation(id: UUID(), name: "f", trigger: .tabFavorited, action: .moveTab).validate()
		}
		#expect(throws: AIAutomation.Failure.invalidSite) {
			try AIAutomation(id: UUID(), name: "p", trigger: .pageLoaded).validate()
		}
		#expect(throws: Never.self) {
			try AIAutomation(id: UUID(), name: "p", trigger: .pageLoaded, site: "github.com").validate()
		}
	}

	@Test
	internal func aSiteIsAHost() {
		#expect(AIAutomation.site(from: "https://www.GitHub.com/pulls?q=1") == "github.com")
		#expect(AIAutomation.site(from: " docs.example.org:8080 ") == "docs.example.org")
		#expect(AIAutomation.site(from: "localhost") == "localhost")
		#expect(AIAutomation.site(from: "github") == nil)
		#expect(AIAutomation.site(from: "a b.com") == nil)
		#expect(AIAutomation.site(from: "") == nil)

		let automation = AIAutomation(id: UUID(), name: "p", trigger: .pageLoaded, site: "github.com")
		#expect(automation.matchesSite(URL(string: "https://github.com/pulls")))
		#expect(automation.matchesSite(URL(string: "https://gist.github.com/x")))
		#expect(!automation.matchesSite(URL(string: "https://notgithub.com/")))
		#expect(!automation.matchesSite(URL(string: "file:///github.com")))
	}

	@Test
	internal func oldAutomationsDecodeWithoutASiteOrAsking() throws {
		let json = #"{"id":"6B6E1D2A-1513-4E5B-9A51-0000000000A1","name":"x","trigger":"tabPinned","action":"renameTab"}"#
		let automation = try JSONDecoder().decode(AIAutomation.self, from: Data(json.utf8))
		#expect(automation.site.isEmpty)
		#expect(!automation.asksFirst)
	}

	@Test
	internal func placesAreTheProfilesOwnByUniqueNames() {
		let places = AIAutomationPlaces.places(for: profileID, in: organization())
		expectNoDifference(places.map(\.name), ["Work", "Work › Code", "Work › Code › Reviews", "Reading"])
		#expect(AIAutomationPlaces.place(from: "- work › code", among: places) == .init(spaceID: spaceID, folderID: folderID))
		#expect(AIAutomationPlaces.place(from: "None", among: places) == nil)
		#expect(AIAutomationPlaces.place(from: "Elsewhere", among: places) == nil)

		// Two places with one name are both left out.
		var twice = organization()
		twice.spaces[id: readingID]?.name = "Work"
		expectNoDifference(AIAutomationPlaces.places(for: profileID, in: twice).map(\.name), ["Work › Code", "Work › Code › Reviews"])
	}

	@Test
	internal func aMoveStaysInTheTabsProfileAndGoesSomewhereNew() {
		let automation = AIAutomation(id: UUID(), name: "m", trigger: .tabMenu, action: .moveTab)
		let scope = AIAutomationScope(automation: automation, tabID: tabID, profileID: profileID)
		let organization = organization()

		#expect(scope.permits(.moveTab(tabID, .init(spaceID: spaceID, folderID: folderID)), in: organization))
		#expect(scope.permits(.moveTab(tabID, .init(spaceID: readingID)), in: organization))

		// Where it is already, another profile's space, a folder of another space.
		#expect(!scope.permits(.moveTab(tabID, .init(spaceID: spaceID)), in: organization))
		#expect(!scope.permits(.moveTab(tabID, .init(spaceID: otherSpaceID)), in: organization))
		#expect(!scope.permits(.moveTab(tabID, .init(spaceID: readingID, folderID: folderID)), in: organization))

		// A Favorite is never moved.
		var favorite = organization
		favorite.spaces[id: spaceID]?.unpinnedTabs = []
		favorite.profiles[id: profileID]?.favorites = [tabID]
		#expect(!scope.permits(.moveTab(tabID, .init(spaceID: readingID)), in: favorite))
	}

	@Test
	internal func askingFirstIsTheAlwaysAskPolicy() {
		let automation = AIAutomation(id: UUID(), name: "r", trigger: .tabMenu, asksFirst: true)
		let scope = AIAutomationScope(automation: automation, tabID: tabID, profileID: profileID)
		#expect(scope.approvalPolicy == .alwaysAsk)

		let change: AIAutomationScope.Change = .renameTab(tabID, "Docs")
		#expect(!scope.permits(change, in: organization()))
		#expect(scope.asks(change, in: organization()))
		#expect(scope.covers(change, in: organization()))

		// It never asks about a change outside its scope.
		#expect(!scope.asks(.renameTab(.init(rawValue: UUID()), "Docs"), in: organization()))

		// A note only reads, so it never asks.
		let note = AIAutomation(id: UUID(), name: "n", trigger: .tabMenu, action: .notify, asksFirst: true)
		let noteScope = AIAutomationScope(automation: note, tabID: tabID, profileID: profileID)
		#expect(noteScope.permits(.notify("A page about docs"), in: organization()))
	}

	@Test
	internal func aNoteIsOneShortLine() {
		#expect(AIAutomationAnswer.note(from: "**Note:** The quarterly report.\nmore") == "The quarterly report")
		let long = AIAutomationAnswer.note(from: String(repeating: "word ", count: 80))
		#expect((long?.count ?? 0) <= AIAutomationAnswer.noteLimit)
	}

	@Test
	internal func becomingAFavoriteTriggersOnce() {
		let before = organization()
		var after = before
		after.spaces[id: spaceID]?.unpinnedTabs = []
		after.profiles[id: profileID]?.favorites = [tabID]
		expectNoDifference(after.tabsFavorited(since: before), [tabID])
		#expect(after.tabsFavorited(since: after).isEmpty)
		#expect(before.tabsFavorited(since: after).isEmpty)
	}

	private func organization() -> BrowserOrganization {
		.init(
			profiles: [.init(id: profileID, name: "Default"), .init(id: otherProfileID, name: "Other")],
			spaces: [
				.init(id: spaceID, profileID: profileID, name: "Work", savedItems: [.folder(folderID)], unpinnedTabs: [tabID]),
				.init(id: readingID, profileID: profileID, name: "Reading"),
				.init(id: otherSpaceID, profileID: otherProfileID, name: "Elsewhere"),
			],
			folders: [
				.init(id: folderID, spaceID: spaceID, name: "Code", children: [.folder(nestedID)]),
				.init(id: nestedID, spaceID: spaceID, name: "Reviews"),
			],
			tabs: [.init(id: tabID, profileID: profileID, restoration: .init(title: "Page", url: URL(string: "https://a.example/")!))]
		)
	}
}
