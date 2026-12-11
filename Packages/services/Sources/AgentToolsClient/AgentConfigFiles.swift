import BrowserAutomationClient
import Files
import Foundation

/// Each agent app's documented MCP configuration file, and adding Arx to it without
/// touching anything else in the file.
///
/// Writes go through Files, so a linked file stays linked and keeps its permissions,
/// and a file that can't be read is never replaced.
public enum AgentConfigFiles {
	/// The user-level file, relative to the home folder, for an app in its default place. `nil`
	/// for Claude Code, whose own `claude mcp add` is the documented way to add a server.
	///
	/// - Claude Desktop: https://modelcontextprotocol.io/docs/develop/connect-local-servers
	/// - Codex: https://learn.chatgpt.com/docs/extend/mcp (the CLI, IDE extension and app share it)
	/// - Cursor: https://cursor.com/docs/context/mcp
	/// - Antigravity: the "MCP Servers" guide bundled with `agy` and the app's language server. The
	///   app and the `agy` command read the same global file, so adding Arx for one adds it for both.
	public static func relativePath(for kind: AgentSetup.Agent.Kind) -> String? {
		switch kind {
		case .claude: nil
		case .claudeDesktop: "Library/Application Support/Claude/claude_desktop_config.json"
		case .codex: ".codex/config.toml"
		case .cursor: ".cursor/mcp.json"
		case .antigravity, .antigravityCLI: antigravityConfiguration
		}
	}

	/// The global file Antigravity and `agy` share.
	public static let antigravityConfiguration: String = ".gemini/config/mcp_config.json"

	/// The file Arx is written to. In an fxclaude or fxcodex workspace it's the same file in the
	/// workspace's own folder: Claude Desktop's user data folder, or Codex's `CODEX_HOME`.
	public static func url(
		for agent: AgentSetup.Agent,
		home: URL
	) -> URL? {
		guard let workspace = agent.workspace else {
			return relativePath(for: agent.kind).map { home.appending(path: $0) }
		}

		guard let folder = workspace.folder else { return nil }
		switch agent.kind {
		case .claude, .cursor, .antigravity, .antigravityCLI: return nil
		case .claudeDesktop: return folder.appending(path: "claude_desktop_config.json")
		case .codex: return folder.appending(path: "config.toml")
		}
	}

	/// Where Claude Code keeps user-level servers: `~/.claude.json`, or `.claude.json` in a
	/// workspace's `CLAUDE_CONFIG_DIR`. Only read here, never written.
	public static func claudeUserConfiguration(
		for agent: AgentSetup.Agent,
		home: URL
	) -> URL? {
		guard let workspace = agent.workspace else { return home.appending(path: ".claude.json") }
		return workspace.folder?.appending(path: ".claude.json")
	}

	/// A file's path with `~` for the home folder, as people see it in a review.
	public static func displayPath(
		_ url: URL,
		home: URL
	) -> String {
		let homePath = home.standardizedFileURL.path
		let path = url.standardizedFileURL.path
		guard path.hasPrefix(homePath + "/") else { return path }
		return "~" + path.dropFirst(homePath.count)
	}

	/// Arx's own entry, exactly as ``add(_:launcher:home:)`` writes it.
	public static func entry(
		for agent: AgentSetup.Agent,
		launcher: URL
	) -> String {
		switch agent.kind {
		case .codex:
			AgentSetup.codexServer(command: launcher.path, agent: agent)

		case .claude, .claudeDesktop, .cursor, .antigravity, .antigravityCLI:
			AgentSetup.jsonServerEntry(command: launcher.path, agent: agent)
		}
	}

	/// Adds or replaces Arx in the agent's file, creating the file and its folder if needed.
	public static func add(
		_ agent: AgentSetup.Agent,
		launcher: URL,
		home: URL
	) throws {
		guard let url = url(for: agent, home: home)
		else { return }

		try RealHomeGuard.check(url)
		let file = try createFile(at: url)
		switch agent.kind {
		case .codex:
			try file.write(AgentSetup.addingCodexServer(command: launcher.path, agent: agent, to: file.readAsString()))

		case .claude, .claudeDesktop, .cursor, .antigravity, .antigravityCLI:
			try file.write(AgentSetup.addingJSONServer(command: launcher.path, agent: agent, to: file.read()))
		}
	}

	/// Removes Arx from the agent's file, if the file exists.
	public static func remove(
		_ agent: AgentSetup.Agent,
		home: URL
	) throws {
		guard
			let url = url(for: agent, home: home),
			let file = try? File(path: url.path)
		else { return }

		try RealHomeGuard.check(url)
		switch agent.kind {
		case .codex:
			try file.write(AgentSetup.removingCodexServer(from: file.readAsString()))

		case .claude, .claudeDesktop, .cursor, .antigravity, .antigravityCLI:
			try file.write(AgentSetup.removingJSONServer(from: file.read()))
		}
	}

	/// Whether the agent's configuration already lists Arx.
	public static func isConfigured(
		_ agent: AgentSetup.Agent,
		home: URL
	) -> Bool {
		switch agent.kind {
		case .claude:
			return AgentSetup.containsJSONServer(
				claudeUserConfiguration(for: agent, home: home).flatMap { try? Data(contentsOf: $0) }
			)

		case .codex:
			guard
				let url = url(for: agent, home: home),
				let text = try? String(contentsOf: url, encoding: .utf8)
			else { return false }

			return AgentSetup.containsCodexServer(text)

		case .claudeDesktop, .cursor, .antigravity, .antigravityCLI:
			return AgentSetup.containsJSONServer(url(for: agent, home: home).flatMap { try? Data(contentsOf: $0) })
		}
	}

	/// Creates the file and the folders above it that are missing, keeping the ones that exist.
	private static func createFile(at url: URL) throws -> File {
		let components: [String] = url.standardizedFileURL.path.split(separator: "/").map(String.init)
		let folder: Folder = try components.dropLast().reduce(Folder(path: "/")) { folder, name in
			try folder.createSubfolderIfNeeded(withName: name)
		}
		return try folder.createFileIfNeeded(withName: components.last ?? url.lastPathComponent)
	}
}
