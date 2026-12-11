import BrowserAutomationClient
import Foundation
import Testing
import _TestSupport

@testable import AgentToolsClient

/// Accounts that fxclaude and fxcodex keep in workspaces of their own (DEV-1450). Every
/// workspace folder is in a temporary home folder, never the person's own.
internal struct AgentWorkspacesTests {
	// MARK: - Reading the tools' lists

	@Test
	internal func managedFxclaudeWorkspacesBecomeClaudeCodeAndClaudeDesktop() throws {
		let agents = AgentWorkspaces.agents(from: Data(Self.fxclaudeList.utf8), tool: .fxclaude)

		#expect(agents.map(\.rawValue) == ["claude@c3fbf10a-43c4", "claude-desktop@c3fbf10a-43c4"])
		#expect(agents.map(\.title) == ["Claude Code (work)", "Claude Desktop (work)"])
		#expect(agents[0].workspace?.folder?.path == "/Users/someone/Library/Application Support/fxclaude/workspaces/c3fbf10a-43c4/claude-config")
		#expect(agents[1].workspace?.folder?.path == "/Users/someone/Library/Application Support/fxclaude/workspaces/c3fbf10a-43c4/user-data")
	}

	@Test
	internal func managedFxcodexWorkspacesBecomeCodex() throws {
		let agents = AgentWorkspaces.agents(from: Data(Self.fxcodexList.utf8), tool: .fxcodex)

		#expect(agents.map(\.rawValue) == ["codex@32f055a2-94c9"])
		#expect(agents.first?.workspace?.folder?.path == "/Users/someone/Library/Application Support/fxcodex/workspaces/32f055a2-94c9/codex-home")
	}

	@Test
	internal func unreadableOutputGivesNoWorkspaces() {
		#expect(AgentWorkspaces.agents(from: Data("not json".utf8), tool: .fxclaude).isEmpty)
		#expect(AgentWorkspaces.agents(from: Data(#"{"ok":false,"data":[]}"#.utf8), tool: .fxcodex).isEmpty)
	}

	@Test
	internal func anIDThatCantBeAFileNameIsSkipped() {
		let list: String = Self.fxcodexList.replacingOccurrences(of: "\"id\" : \"32f055a2-94c9\"", with: "\"id\" : \"../evil\"")
		#expect(AgentWorkspaces.agents(from: Data(list.utf8), tool: .fxcodex).isEmpty)
	}

	@Test
	internal func aWorkspaceIsFoundByItsIDOrItsName() {
		let agents = AgentWorkspaces.agents(from: Data(Self.fxclaudeList.utf8), tool: .fxclaude)

		#expect(AgentWorkspaces.find("claude@work", in: agents)?.rawValue == "claude@c3fbf10a-43c4")
		#expect(AgentWorkspaces.find("claude-desktop@c3fbf10a-43c4", in: agents)?.kind == .claudeDesktop)
		#expect(AgentWorkspaces.find("codex@work", in: agents) == nil)
	}

	// MARK: - Naming the agent

	@Test
	internal func anAgentsNameRoundTrips() throws {
		#expect(AgentSetup.Agent(rawValue: "claude") == .claude)
		#expect(AgentSetup.Agent(rawValue: "claude@abc-1")?.workspace?.id == "abc-1")
		#expect(AgentSetup.Agent(rawValue: "claude@../x") == nil)
		#expect(AgentSetup.Agent(rawValue: "safari") == nil)

		let agent = AgentSetup.Agent(.codex, workspace: .init(id: "abc-1", name: "work", folder: URL(fileURLWithPath: "/tmp/codex-home")))
		let request = AgentSetup.Request(id: UUID(), agent: agent)
		let received = try #require(AgentSetup.Request(userInfo: request.userInfo))
		#expect(received.agent == agent)
		#expect(received.agent.title == "Codex (work)")
		#expect(received.agent.workspace?.folder?.path == "/tmp/codex-home")
	}

	@Test
	internal func connectedListsWorkspaceCredentials() throws {
		let world: AppsWorld = try .init()
		defer { world.remove() }
		let agent = world.workspace(.codex)
		let credential = AgentSetup.Credential(socket: "/tmp/arx.sock", clientID: UUID(), token: "t")
		try AgentSetup.write(.init(requestID: UUID(), credential: credential), for: .claude, home: world.home)
		try AgentSetup.write(.init(requestID: UUID(), credential: credential), for: agent, home: world.home)
		try AgentSetup.write(.init(requestID: UUID(), credential: nil), for: .cursor, home: world.home)

		#expect(AgentSetup.connected(home: world.home).map(\.rawValue) == ["claude", agent.rawValue])
		#expect(AgentSetup.read(AgentSetup.Agent(rawValue: agent.rawValue)!, home: world.home)?.credential == credential)
	}

	// MARK: - Adding Arx to a workspace

	@Test
	internal func codexInAWorkspaceIsWrittenToItsOwnHome() async throws {
		let world: AppsWorld = try .init()
		defer { world.remove() }
		let agent = world.workspace(.codex)
		let client = world.client(workspaces: [agent])

		let app = try #require(await client.detect().first { $0.agent == agent })
		#expect(app.isInstalled)
		#expect(!app.isConfigured)
		#expect(app.change?.file == "~/Library/Application Support/fxcodex/workspaces/ws-1/codex-home/config.toml")

		try await client.add(agent)

		let folder = try #require(agent.workspace?.folder)
		let configuration = try String(contentsOf: folder.appending(path: "config.toml"), encoding: .utf8)
		#expect(configuration.contains(#"args = ["mcp", "--client", "codex@ws-1"]"#))
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "skills/arx-browser/SKILL.md").path))
		#expect(!FileManager.default.fileExists(atPath: world.home.appending(path: ".codex/config.toml").path))
		#expect(try #require(await client.detect().first { $0.agent == agent }).isConfigured)
	}

	@Test
	internal func claudeDesktopInAWorkspaceIsWrittenToItsUserData() async throws {
		let world: AppsWorld = try .init()
		defer { world.remove() }
		let agent = world.workspace(.claudeDesktop)

		try await world.client(workspaces: [agent]).add(agent)

		let folder = try #require(agent.workspace?.folder)
		let data = try Data(contentsOf: folder.appending(path: "claude_desktop_config.json"))
		let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		let arx = try #require((root["mcpServers"] as? [String: Any])?["arx"] as? [String: Any])
		#expect(arx["args"] as? [String] == ["mcp", "--client", "claude-desktop@ws-1"])
	}

	@Test
	internal func claudeCodeInAWorkspaceRunsClaudeWithItsConfigFolder() async throws {
		let world: AppsWorld = try .init()
		defer { world.remove() }
		_ = try world.makeCommand("claude")
		let agent = world.workspace(.claude)
		let folder = try #require(agent.workspace?.folder)
		let calls: LockIsolated<[([String], [String: String])]> = .init([])
		let client = world.client(workspaces: [agent]) { _, arguments, environment in
			calls.withValue { $0.append((arguments, environment)) }
			return 0
		}

		let app = try #require(await client.detect().first { $0.agent == agent })
		#expect(app.snippet.hasPrefix("CLAUDE_CONFIG_DIR='\(folder.path)' claude mcp add"))
		#expect(app.change?.file == "~/Library/Application Support/fxclaude/workspaces/ws-1/claude-config/.claude.json")

		try await client.add(agent)

		#expect(calls.value.map(\.0) == [
			["mcp", "remove", "--scope", "user", "arx"],
			["mcp", "add", "--scope", "user", "--transport", "stdio", "arx", "--", world.launcher.path, "mcp", "--client", "claude@ws-1"],
		])
		#expect(calls.value.allSatisfy { $0.1 == ["CLAUDE_CONFIG_DIR": folder.path] })
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "skills/arx-browser/SKILL.md").path))
	}

	// MARK: - Fixtures

	private static let fxclaudeList: String = """
	{
	  "api_version" : 1,
	  "data" : [
	    {
	      "is_current" : true,
	      "workspace" : {
	        "claude_config_url" : "file:///Users/someone/.claude/",
	        "id" : "fa4facab-fede",
	        "kind" : "primary",
	        "name" : "primary",
	        "user_data_url" : "file:///Users/someone/Library/Application%20Support/Claude/"
	      }
	    },
	    {
	      "is_current" : false,
	      "workspace" : {
	        "claude_config_url" : "file:///Users/someone/Library/Application%20Support/fxclaude/workspaces/c3fbf10a-43c4/claude-config/",
	        "id" : "c3fbf10a-43c4",
	        "kind" : "managed",
	        "name" : "work",
	        "user_data_url" : "file:///Users/someone/Library/Application%20Support/fxclaude/workspaces/c3fbf10a-43c4/user-data/"
	      }
	    }
	  ],
	  "ok" : true
	}
	"""

	private static let fxcodexList: String = """
	{
	  "api_version" : 1,
	  "data" : [
	    {
	      "workspace" : {
	        "codex_home_url" : "file:///Users/someone/.codex/",
	        "id" : "34f24033-fe45",
	        "kind" : "primary",
	        "name" : "primary"
	      }
	    },
	    {
	      "workspace" : {
	        "codex_home_url" : "file:///Users/someone/Library/Application%20Support/fxcodex/workspaces/32f055a2-94c9/codex-home/",
	        "id" : "32f055a2-94c9",
	        "kind" : "managed",
	        "name" : "work"
	      }
	    }
	  ],
	  "ok" : true
	}
	"""
}

extension AppsWorld {
	/// An account named `work`, with its folder where fxclaude or fxcodex keeps it.
	internal func workspace(_ kind: AgentSetup.Agent.Kind) -> AgentSetup.Agent {
		let folder: String = switch kind {
		case .claude: "Library/Application Support/fxclaude/workspaces/ws-1/claude-config"
		case .claudeDesktop: "Library/Application Support/fxclaude/workspaces/ws-1/user-data"
		case .codex, .cursor, .antigravity, .antigravityCLI: "Library/Application Support/fxcodex/workspaces/ws-1/codex-home"
		}
		return .init(kind, workspace: .init(id: "ws-1", name: "work", folder: home.appending(path: folder, directoryHint: .isDirectory)))
	}
}
