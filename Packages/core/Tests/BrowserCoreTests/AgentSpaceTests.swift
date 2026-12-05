import BrowserCore
import Foundation
import Testing

/// DEV-867: a client's background spaces stand in the organization its checks read, and nowhere
/// else; DEV-868: commands name where they act.
internal struct AgentSpaceTests {
	private static let profile: Profile.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
	private static let space: Space.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
	private static let background: Space.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)
	private static let url: URL = URL(string: "https://capturecontext.dev/")!

	private static func tab(_ number: Int) -> Tab {
		.init(
			id: .init(rawValue: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!),
			profileID: profile,
			restoration: .init(title: "Page", url: url)
		)
	}

	private static var organization: BrowserOrganization {
		let mine = tab(10)
		return .init(
			profiles: [.init(id: profile, name: "Work", favorites: [])],
			spaces: [.init(id: space, profileID: profile, name: "Work", unpinnedTabs: [mine.id])],
			tabs: [mine]
		)
	}

	@Test
	internal func backgroundSpacesJoinAfterThePersonsAndTheirTabsAreOpenTabs() throws {
		let agentTabs = [Self.tab(20), Self.tab(21)]
		let agentSpace = AgentSpace(id: Self.background, clientID: UUID(), profileID: Self.profile, name: "Agent", tabs: agentTabs)
		let seen = Self.organization.addingAgentSpaces([agentSpace])

		#expect(seen.spaces.map(\.id) == [Self.space, Self.background])
		#expect(seen.spaces[id: Self.background]?.unpinnedTabs == agentTabs.map(\.id))
		#expect(seen.spaces[id: Self.background]?.name == "Agent")
		#expect(seen.location(of: agentTabs[0].id) == .unpinned(Self.background))
		#expect(seen.tabs.count == 3)
		#expect(Self.organization.addingAgentSpaces([AgentSpace]()) == Self.organization)
	}

	@Test
	internal func aBackgroundOnlyViewKeepsTheProfilesAndTheBackgroundSpaces() {
		let agentSpace = AgentSpace(id: Self.background, clientID: UUID(), profileID: Self.profile, name: "Agent", tabs: [Self.tab(20)])
		let seen = Self.organization.addingAgentSpaces([agentSpace], onlyBackground: true)
		#expect(seen.profiles.map(\.id) == [Self.profile])
		#expect(seen.spaces.map(\.id) == [Self.background])
		#expect(seen.tabs.map(\.id) == [Self.tab(20).id])
	}

	@Test
	internal func aBackgroundOpenTabNeverShowsRoutesOrNamesAWindow() throws {
		func command(
			_ action: AutomationCommand.Action,
			focus: Bool = false,
			route: Bool = false,
			windowID: UUID? = nil,
			target: AutomationTarget?
		) -> AutomationCommand {
			.init(
				operationID: UUID(),
				action: action,
				targetID: UUID(),
				expectedRevision: String(repeating: "a", count: 64),
				url: action == .openTab ? Self.url : nil,
				focus: focus,
				route: route,
				windowID: windowID,
				target: target
			)
		}
		try command(.openTab, target: .background).validate()
		try command(.openTab, focus: true, target: .user).validate()
		try command(.moveToUser, focus: true, target: nil).validate()
		try command(.sendToBackground, target: nil).validate()
		#expect(throws: AutomationFailure.invalidRequest) { try command(.openTab, focus: true, target: .background).validate() }
		#expect(throws: AutomationFailure.invalidRequest) { try command(.openTab, route: true, target: .background).validate() }
		#expect(throws: AutomationFailure.invalidRequest) {
			try command(.openTab, windowID: UUID(), target: .background).validate()
		}
		#expect(throws: AutomationFailure.invalidRequest) { try command(.sendToBackground, focus: true, target: nil).validate() }
		#expect(throws: AutomationFailure.invalidRequest) { try command(.keepBackground, focus: true, target: nil).validate() }
	}
}
