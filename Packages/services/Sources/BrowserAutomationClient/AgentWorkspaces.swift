import BrowserCore
import Foundation

/// The accounts fxclaude and fxcodex keep in workspaces of their own (DEV-1450), read from
/// `fxclaude --json workspace list` and `fxcodex --json workspace list`.
///
/// Only managed workspaces become agents. The primary workspace is the app's default
/// configuration, which ``AgentSetup/Agent/allCases`` already covers.
public enum AgentWorkspaces {
	/// fxclaude or fxcodex.
	public typealias Tool = FxTool

	/// The arguments that list a tool's workspaces as JSON.
	public static let listArguments: [String] = ["--json", "workspace", "list"]

	/// Each managed workspace in `output` as one agent per kind the tool holds, in the tool's order.
	/// Output that can't be read gives no agents.
	public static func agents(
		from output: Data,
		tool: Tool
	) -> [AgentSetup.Agent] {
		guard let envelope = try? JSONDecoder().decode(Envelope.self, from: output), envelope.ok != false
		else { return [] }

		return envelope.data.flatMap { entry -> [AgentSetup.Agent] in
			let workspace = entry.workspace
			guard
				workspace.kind == "managed",
				AgentSetup.Workspace.isValidID(workspace.id)
			else { return [] }

			let name = String(workspace.name.prefix(80))
			return tool.kinds.compactMap { kind in
				guard let folder = workspace.folder(for: kind) else { return nil }
				return AgentSetup.Agent(kind, workspace: .init(id: workspace.id, name: name, folder: folder))
			}
		}
	}

	/// The agent named `reference` among `agents`: by its ``AgentSetup/Agent/rawValue`` or as
	/// `<kind>@<workspace name>`.
	public static func find(
		_ reference: String,
		in agents: [AgentSetup.Agent]
	) -> AgentSetup.Agent? {
		if let agent = agents.first(where: { $0.rawValue == reference }) { return agent }
		let parts = reference.split(separator: "@", maxSplits: 1).map(String.init)
		guard parts.count == 2 else { return nil }
		return agents.first { $0.kind.rawValue == parts[0] && $0.workspace?.name == parts[1] }
	}

	private struct Envelope: Decodable {
		var ok: Bool?
		var data: [Entry]
	}

	private struct Entry: Decodable {
		var workspace: Workspace
	}

	private struct Workspace: Decodable {
		var id: String
		var name: String
		var kind: String
		var claudeConfigURL: URL?
		var userDataURL: URL?
		var codexHomeURL: URL?

		enum CodingKeys: String, CodingKey {
			case id
			case name
			case kind
			case claudeConfigURL = "claude_config_url"
			case userDataURL = "user_data_url"
			case codexHomeURL = "codex_home_url"
		}

		func folder(for kind: AgentSetup.Agent.Kind) -> URL? {
			let url: URL? = switch kind {
			case .claude: claudeConfigURL
			case .claudeDesktop: userDataURL
			case .codex: codexHomeURL
			case .cursor, .antigravity, .antigravityCLI: nil
			}
			return url.flatMap { $0.isFileURL ? $0 : nil }
		}
	}
}

extension FxTool {
	/// The kinds of agent a workspace of this tool holds.
	public var kinds: [AgentSetup.Agent.Kind] {
		switch self {
		case .fxclaude: [.claude, .claudeDesktop]
		case .fxcodex: [.codex]
		}
	}

	/// The tool that manages workspaces of this kind, if any.
	public init?(kind: AgentSetup.Agent.Kind) {
		switch kind {
		case .claude, .claudeDesktop: self = .fxclaude
		case .codex: self = .fxcodex
		case .cursor, .antigravity, .antigravityCLI: return nil
		}
	}
}
