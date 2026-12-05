import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-868: each request says where it acts, `user` or `background`, and the inventory and results
/// say which target each item belongs to (DEV-867's background spaces).
internal struct AutomationTargetTests {
	private static let revision: String = String(repeating: "a", count: 64)
	private static let target: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000868")!
	private static let operation: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

	private static func tabs(
		_ action: AutomationCommand.Action,
		_ extra: [String: Value] = [:]
	) -> [String: Value] {
		var arguments: [String: Value] = [
			"operationID": .string(operation.uuidString),
			"action": .string(action.rawValue),
			"targetID": .string(target.uuidString),
			"expectedRevision": .string(revision),
		]
		if action == .openTab { arguments["url"] = .string("https://capturecontext.dev/") }
		arguments.merge(extra) { $1 }
		return arguments
	}

	private static func command(_ arguments: [String: Value]) throws -> AutomationCommand {
		guard case let .command(command) = try AutomationTools.operation(name: "browser_tabs", arguments: arguments)
		else { throw AutomationFailure.invalidRequest }
		return command
	}

	@Test(arguments: AutomationTarget.allCases)
	internal func openTabTakesEachTarget(_ target: AutomationTarget) throws {
		let command = try Self.command(Self.tabs(.openTab, ["target": .string(target.rawValue)]))
		expectNoDifference(command.target, target)
		expectNoDifference(try Self.command(Self.tabs(.openTab)).target, nil)
	}

	@Test(arguments: AutomationTarget.allCases)
	internal func anyCommandMayNameItsTarget(_ target: AutomationTarget) throws {
		let command = try Self.command(Self.tabs(.reload, ["target": .string(target.rawValue)]))
		expectNoDifference(command.target, target)
	}

	@Test
	internal func aBackgroundTabNeverShowsOrRoutes() {
		let invalid: [[String: Value]] = [
			Self.tabs(.openTab, ["target": .string("headless")]),
			Self.tabs(.openTab, ["target": .bool(true)]),
			Self.tabs(.openTab, ["target": .string("background"), "focus": .bool(true)]),
			Self.tabs(.openTab, ["target": .string("background"), "route": .bool(true)]),
			Self.tabs(.openTab, ["target": .string("background"), "windowID": .string(Self.operation.uuidString)]),
			Self.tabs(.sendToBackground, ["focus": .bool(true)]),
			Self.tabs(.sendToBackground, ["url": .string("https://capturecontext.dev/")]),
			Self.tabs(.keepBackground, ["name": .string("Keep")]),
			Self.tabs(.moveToUser, ["url": .string("https://capturecontext.dev/")]),
			Self.tabs(.moveToUser, ["viewport": .object(["width": .int(390), "height": .int(844)])]),
		]
		for arguments in invalid {
			#expect(throws: AutomationFailure.self, "\(arguments)") { try Self.command(arguments) }
		}
	}

	@Test
	internal func theBackgroundActionsAreTabActions() throws {
		let tabs = AutomationTools.CommandTool.tabs.actions
		for action in [AutomationCommand.Action.moveToUser, .sendToBackground, .keepBackground] {
			#expect(tabs.contains(action))
			expectNoDifference(action.riskTier, .mutate)
			expectNoDifference(action.capability, .organize)
		}
		expectNoDifference(AutomationCommand.Action.moveToUser.targetKind, .tab)
		expectNoDifference(AutomationCommand.Action.sendToBackground.targetKind, .tab)
		expectNoDifference(AutomationCommand.Action.keepBackground.targetKind, .space)

		// Taking the user's tab away, or keeping the agent's after it leaves, asks every time.
		let send = try Self.command(Self.tabs(.sendToBackground))
		let keep = try Self.command(Self.tabs(.keepBackground))
		let move = try Self.command(Self.tabs(.moveToUser, ["focus": .bool(true)]))
		#expect(AutomationOperation.command(send).alwaysAsks)
		#expect(AutomationOperation.command(keep).alwaysAsks)
		#expect(!AutomationOperation.command(move).alwaysAsks)
		#expect(move.focus)
	}

	@Test
	internal func browserTabsListsTheTargetAndTheNewActions() throws {
		let definitions = Dictionary(uniqueKeysWithValues: AutomationTools.definitions.map { ($0.name, $0) })
		let schema = String(decoding: try JSONEncoder().encode(definitions["browser_tabs"]?.inputSchema), as: UTF8.self)
		#expect(schema.contains("\"target\""))
		for name in ["user", "background", "moveToUser", "sendToBackground", "keepBackground"] {
			#expect(schema.contains("\"\(name)\""), "\(name)")
		}
		let description = definitions["browser_tabs"]?.description ?? ""
		#expect(description.contains("target background"))
		#expect(AutomationTools.instructions.contains("target:background"))
	}

	@Test(arguments: AutomationTarget.allCases)
	internal func inventoryItemsCarryTheirTarget(_ target: AutomationTarget) throws {
		var item = AutomationInventoryItem(
			id: Self.target,
			kind: .tab,
			title: "Page",
			profileID: Self.operation,
			revision: Self.revision
		)
		item.target = target
		let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
		#expect(json.contains("\"target\":\"\(target.rawValue)\""))
		expectNoDifference(try JSONDecoder().decode(AutomationInventoryItem.self, from: Data(json.utf8)), item)

		// Older payloads have none.
		item.target = nil
		let older = try JSONEncoder().encode(item)
		expectNoDifference(try JSONDecoder().decode(AutomationInventoryItem.self, from: older).target, nil)
	}

	@Test
	internal func theBuilderMarksBackgroundSpacesAndTheirTabs() {
		let profile = Profile.ID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!)
		let space = Space.ID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!)
		let background = Space.ID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000012")!)
		let userTab = BrowserCore.Tab(
			id: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000013")!),
			profileID: profile,
			restoration: .init(title: "Mine", url: URL(string: "https://capturecontext.dev/")!)
		)
		let agentTab = BrowserCore.Tab(
			id: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000014")!),
			profileID: profile,
			restoration: .init(title: "Agent's", url: URL(string: "https://capturecontext.dev/agent")!)
		)
		let organization = BrowserOrganization(
			profiles: [.init(id: profile, name: "Work")],
			spaces: [.init(id: space, profileID: profile, name: "Work", unpinnedTabs: [userTab.id])],
			tabs: [userTab]
		)
		let agentSpace = AgentSpace(id: background, clientID: Self.operation, profileID: profile, name: "Agent", tabs: [agentTab])
		let client = AutomationClient(
			id: Self.operation,
			name: "Agent",
			credentialDigest: String(repeating: "0", count: 64),
			scopes: [.profile(profile)],
			capabilities: [.read, .organize],
			grantRevision: Self.target
		)

		let items = AutomationInventoryBuilder.items(
			client: client,
			organization: organization.addingAgentSpaces([agentSpace]),
			snapshots: [:],
			backgroundSpaces: [background]
		)
		let targets = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.target) })
		expectNoDifference(targets[space.rawValue], .user)
		expectNoDifference(targets[userTab.id.rawValue], .user)
		expectNoDifference(targets[background.rawValue], .background)
		expectNoDifference(targets[agentTab.id.rawValue], .background)
		expectNoDifference(targets[profile.rawValue], .some(nil))
		expectNoDifference(items.first { $0.id == agentTab.id.rawValue }?.spaceID, background.rawValue)

		// A grant limited to the background sees the profile and its own space only.
		let limited = AutomationInventoryBuilder.items(
			client: client,
			organization: organization.addingAgentSpaces([agentSpace], onlyBackground: true),
			snapshots: [:],
			backgroundSpaces: [background]
		)
		expectNoDifference(Set(limited.map(\.id)), [profile.rawValue, background.rawValue, agentTab.id.rawValue])
	}

	@Test
	internal func wrongTargetAndTypingExplainThemselves() {
		#expect(AutomationFailure.wrongTarget.message?.contains("moveToUser") == true)
		#expect(AutomationFailure.userTyping.message?.contains("focus") == true)
		expectNoDifference(AutomationFailure(rawValue: "wrongTarget"), .wrongTarget)
		expectNoDifference(AutomationFailure(rawValue: "userTyping"), .userTyping)
	}

	@Test
	internal func aBackgroundOnlyGrantRoundTripsAndOthersStayAsSaved() throws {
		var client = AutomationClient(
			id: Self.operation,
			name: "Agent",
			credentialDigest: String(repeating: "0", count: 64),
			capabilities: [.read],
			grantRevision: Self.target
		)
		let plain = String(decoding: try JSONEncoder().encode(client), as: UTF8.self)
		#expect(!plain.contains("backgroundOnly"))
		client.backgroundOnly = true
		let limited = try JSONEncoder().encode(client)
		expectNoDifference(try JSONDecoder().decode(AutomationClient.self, from: limited), client)
	}
}
