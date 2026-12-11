import Foundation

/// What the `arx` command and the running app share to connect an agent.
///
/// The app writes each agent's credential to a private file, so an agent's own configuration
/// only names the file's owner and never holds the secret.
public enum AgentSetup {
	/// An agent Arx connects to: one of the apps in its default place, or one account of it in a
	/// workspace that fxclaude or fxcodex manages (DEV-1450).
	///
	/// ``rawValue`` names it in `arx mcp --client` and its credential file: the kind alone, such as
	/// `claude`, or the kind and the workspace's id, such as `claude@c3fbf10a-…`.
	public struct Agent: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
		public enum Kind: String, CaseIterable, Codable, Sendable {
			case claude
			case claudeDesktop = "claude-desktop"
			case codex
			case cursor
			case antigravity
			case antigravityCLI = "antigravity-cli"

			public var title: String {
				switch self {
				case .claude: "Claude Code"
				case .claudeDesktop: "Claude Desktop"
				case .codex: "Codex"
				case .cursor: "Cursor"
				case .antigravity: "Antigravity"
				case .antigravityCLI: "Antigravity CLI"
				}
			}
		}

		public var kind: Kind

		/// The fxclaude or fxcodex workspace, or `nil` for the app's default configuration.
		public var workspace: Workspace?

		public init(
			_ kind: Kind,
			workspace: Workspace? = nil
		) {
			self.kind = kind
			self.workspace = workspace
		}

		public static let claude: Self = .init(.claude)
		public static let claudeDesktop: Self = .init(.claudeDesktop)
		public static let codex: Self = .init(.codex)
		public static let cursor: Self = .init(.cursor)
		public static let antigravity: Self = .init(.antigravity)
		public static let antigravityCLI: Self = .init(.antigravityCLI)

		/// The apps in their default places.
		public static let allCases: [Self] = Kind.allCases.map { Self($0) }

		public var rawValue: String {
			workspace.map { kind.rawValue + "@" + $0.id } ?? kind.rawValue
		}

		/// A workspace named this way carries only its id; ``AgentWorkspaces`` finds its name and folder.
		public init?(rawValue: String) {
			let parts = rawValue.split(separator: "@", maxSplits: 1).map(String.init)
			guard let kind = parts.first.flatMap(Kind.init(rawValue:)) else { return nil }
			guard parts.count == 2 else {
				self.init(kind)
				return
			}

			let id = parts[1]
			guard Workspace.isValidID(id) else { return nil }
			self.init(kind, workspace: .init(id: id, name: id, folder: nil))
		}

		public var title: String {
			guard let workspace else { return kind.title }
			return "\(kind.title) (\(workspace.name))"
		}

		public var description: String { rawValue }

		public static func == (lhs: Self, rhs: Self) -> Bool {
			lhs.rawValue == rhs.rawValue
		}

		public func hash(into hasher: inout Hasher) {
			hasher.combine(rawValue)
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.singleValueContainer()
			let rawValue = try container.decode(String.self)
			guard let agent = Self(rawValue: rawValue) else {
				throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown agent \(rawValue)")
			}
			self = agent
		}

		public func encode(to encoder: any Encoder) throws {
			var container = encoder.singleValueContainer()
			try container.encode(rawValue)
		}
	}

	/// One account's workspace in fxclaude (https://capturecontext.dev/tools/fxclaude) or
	/// fxcodex (https://capturecontext.dev/tools/fxcodex).
	public struct Workspace: Hashable, Codable, Sendable {
		/// The id fxclaude or fxcodex gave it, which stays when the workspace is renamed.
		public var id: String

		/// The name a person gave it, such as `work`.
		public var name: String

		/// The agent's own folder in it: Claude Code's `CLAUDE_CONFIG_DIR`, Claude Desktop's
		/// user data folder, or Codex's `CODEX_HOME`. `nil` when only the id is known.
		public var folder: URL?

		public init(
			id: String,
			name: String,
			folder: URL?
		) {
			self.id = id
			self.name = name
			self.folder = folder
		}

		/// Ids go into file names, so only letters, digits, `-` and `_` are accepted.
		public static func isValidID(_ id: String) -> Bool {
			!id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
		}
	}

	/// A command's request for a person to connect an agent in the running app.
	public struct Request: Equatable, Sendable {
		public var id: UUID
		public var agent: Agent

		public init(
			id: UUID,
			agent: Agent
		) {
			self.id = id
			self.agent = agent
		}

		public var userInfo: [String: String] {
			var info: [String: String] = ["id": id.uuidString, "agent": agent.rawValue]
			info["workspaceName"] = agent.workspace?.name
			info["workspaceFolder"] = agent.workspace?.folder?.path
			return info
		}

		public init?(userInfo: [AnyHashable: Any]?) {
			guard
				let id = (userInfo?["id"] as? String).flatMap(UUID.init(uuidString:)),
				var agent = (userInfo?["agent"] as? String).flatMap(Agent.init(rawValue:))
			else { return nil }
			if agent.workspace != nil {
				if let name = userInfo?["workspaceName"] as? String, !name.isEmpty {
					agent.workspace?.name = String(name.prefix(80))
				}
				agent.workspace?.folder = (userInfo?["workspaceFolder"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
			}
			self.init(id: id, agent: agent)
		}
	}

	public struct Credential: Codable, Equatable, Sendable {
		public var socket: String
		public var clientID: UUID
		public var token: String

		public init(
			socket: String,
			clientID: UUID,
			token: String
		) {
			self.socket = socket
			self.clientID = clientID
			self.token = token
		}

		public var environment: [String: String] {
			[
				"ARX_MCP_SOCKET": socket,
				"ARX_MCP_CLIENT_ID": clientID.uuidString,
				"ARX_MCP_CREDENTIAL": token,
			]
		}
	}

	/// The answer to a request. No credential means the person declined.
	public struct Reply: Codable, Equatable, Sendable {
		public var requestID: UUID
		public var credential: Credential?

		public init(
			requestID: UUID,
			credential: Credential?
		) {
			self.requestID = requestID
			self.credential = credential
		}
	}

	public static let requestNotification: Notification.Name = .init("dev.capturecontext.arx.agentSetup.request")
	public static let revokeNotification: Notification.Name = .init("dev.capturecontext.arx.agentSetup.revoke")

	public static func directory(home: URL) -> URL {
		home.appending(path: "Library/Application Support/Arx/AgentClients", directoryHint: .isDirectory)
	}

	public static func file(
		for agent: Agent,
		home: URL
	) -> URL {
		directory(home: home).appending(path: agent.rawValue + ".json")
	}

	public static func read(
		_ agent: Agent,
		home: URL
	) -> Reply? {
		guard let data = try? Data(contentsOf: file(for: agent, home: home)) else { return nil }
		return try? JSONDecoder().decode(Reply.self, from: data)
	}

	/// Every agent with a credential file, the apps in their default places first.
	public static func connected(home: URL) -> [Agent] {
		let names = (try? FileManager.default.contentsOfDirectory(atPath: directory(home: home).path)) ?? []
		let agents = names
			.filter { $0.hasSuffix(".json") }
			.compactMap { Agent(rawValue: String($0.dropLast(5))) }
			.filter { read($0, home: home)?.credential != nil }
		return agents.sorted { ($0.workspace != nil ? 1 : 0, $0.rawValue) < ($1.workspace != nil ? 1 : 0, $1.rawValue) }
	}

	/// Only this user can read the credential, including while it is being written.
	public static func write(
		_ reply: Reply,
		for agent: Agent,
		home: URL
	) throws {
		try RealHomeGuard.check(file(for: agent, home: home))
		let manager = FileManager.default
		let directory = directory(home: home)
		try manager.createDirectory(
			at: directory,
			withIntermediateDirectories: true,
			attributes: [.posixPermissions: 0o700]
		)
		try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

		let temporary = directory.appending(path: UUID().uuidString)
		let data = try JSONEncoder().encode(reply)
		let isCreated = manager.createFile(
			atPath: temporary.path,
			contents: data,
			attributes: [.posixPermissions: 0o600]
		)
		guard isCreated else { throw CocoaError(.fileWriteUnknown) }

		let destination = file(for: agent, home: home)
		do {
			_ = try manager.replaceItemAt(destination, withItemAt: temporary)
		} catch {
			try? manager.removeItem(at: temporary)
			throw error
		}
	}

	public static func arguments(for agent: Agent) -> [String] {
		["mcp", "--client", agent.rawValue]
	}

	/// Adds or replaces Arx in a Codex `config.toml`, leaving everything else as it was.
	public static func addingCodexServer(
		command: String,
		agent: Agent = .codex,
		to configuration: String
	) -> String {
		let kept = removingCodexServer(from: configuration)
		let block = codexServer(command: command, agent: agent)
		return kept.isEmpty ? block : kept.trimmingCharacters(in: .newlines) + "\n\n" + block
	}

	/// Removes Arx and its subtables from a Codex `config.toml`.
	public static func removingCodexServer(from configuration: String) -> String {
		var kept: [Substring] = []
		var isInArx = false
		for line in configuration.split(separator: "\n", omittingEmptySubsequences: false) {
			let trimmed = line.trimmingCharacters(in: .whitespaces)
			if trimmed.hasPrefix("[") {
				isInArx = trimmed == "[mcp_servers.arx]" || trimmed.hasPrefix("[mcp_servers.arx.")
			}
			if !isInArx { kept.append(line) }
		}
		let result = kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
		return result.isEmpty ? "" : result + "\n"
	}

	/// The arguments `claude mcp add` takes to register Arx for every project of this user.
	public static func claudeAddArguments(
		command: String,
		agent: Agent = .claude
	) -> [String] {
		["mcp", "add", "--scope", "user", "--transport", "stdio", "arx", "--", command] + arguments(for: agent)
	}

	/// What `claude` needs to edit a workspace's configuration instead of the default one.
	public static func claudeEnvironment(for agent: Agent) -> [String: String] {
		guard let folder = agent.workspace?.folder else { return [:] }
		return ["CLAUDE_CONFIG_DIR": folder.path]
	}

	/// The arguments `claude mcp remove` takes to unregister Arx for this user.
	public static let claudeRemoveArguments: [String] = ["mcp", "remove", "--scope", "user", "arx"]

	/// Arx's own block in a Codex `config.toml`, exactly as ``addingCodexServer(command:to:)`` writes it.
	public static func codexServer(
		command: String,
		agent: Agent = .codex
	) -> String {
		let arguments = arguments(for: agent).map { "\"\($0)\"" }.joined(separator: ", ")
		return """
		[mcp_servers.arx]
		command = "\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))"
		args = [\(arguments)]
		tool_timeout_sec = 900

		"""
	}

	/// Arx's entry under `mcpServers`, as JSON text exactly as ``addingJSONServer(command:agent:to:)`` writes it.
	public static func jsonServerEntry(
		command: String,
		agent: Agent
	) -> String {
		let root: [String: Any] = ["mcpServers": ["arx": jsonServer(command: command, agent: agent)]]
		let data = try? JSONSerialization.data(withJSONObject: root, options: jsonOptions)
		return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
	}

	/// Adds or replaces Arx in a JSON `mcpServers` file, leaving everything else as it was.
	public static func addingJSONServer(
		command: String,
		agent: Agent,
		to configuration: Data?
	) throws -> Data {
		var root = try object(from: configuration)
		var servers = root["mcpServers"] as? [String: Any] ?? [:]
		servers["arx"] = jsonServer(command: command, agent: agent)
		root["mcpServers"] = servers
		return try JSONSerialization.data(withJSONObject: root, options: jsonOptions)
	}

	/// Whether a JSON `mcpServers` file already lists Arx.
	public static func containsJSONServer(_ configuration: Data?) -> Bool {
		guard let root = try? object(from: configuration)
		else { return false }

		return (root["mcpServers"] as? [String: Any])?["arx"] != nil
	}

	/// Whether a Codex `config.toml` already has Arx's table.
	public static func containsCodexServer(_ configuration: String) -> Bool {
		configuration
			.split(separator: "\n")
			.contains { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.arx]" }
	}

	/// Cursor's documentation marks `type` as required for stdio servers; Claude Desktop's examples leave it out.
	private static func jsonServer(
		command: String,
		agent: Agent
	) -> [String: Any] {
		var server: [String: Any] = ["command": command, "args": arguments(for: agent)]
		if agent.kind == .cursor {
			server["type"] = "stdio"
		}
		return server
	}

	private static let jsonOptions: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

	public static func removingJSONServer(from configuration: Data?) throws -> Data {
		var root = try object(from: configuration)
		var servers = root["mcpServers"] as? [String: Any] ?? [:]
		servers["arx"] = nil
		root["mcpServers"] = servers
		return try JSONSerialization.data(withJSONObject: root, options: jsonOptions)
	}

	private static func object(from configuration: Data?) throws -> [String: Any] {
		guard let configuration, !configuration.isEmpty else { return [:] }
		guard let object = try JSONSerialization.jsonObject(with: configuration) as? [String: Any]
		else { throw CocoaError(.fileReadCorruptFile) }
		return object
	}
}
