import BrowserAutomationClient
import BrowserCore
import Foundation
import _Dependencies

/// Finds the agent apps on this Mac and adds Arx to the ones that have a documented way.
///
/// Every app's entry runs the installed `arx` command as `arx mcp --client <agent>`, so a
/// configuration holds no secret: the app writes the agent's credential to its own private
/// file when the agent is connected (``AgentSetup``).
public struct AgentAppsClient: Sendable {
	/// Every supported app, installed or not, with how Arx would be added to it.
	public var detect: @Sendable () async -> [AgentApp]

	/// Adds Arx to the app the way ``AgentApp/change`` describes. Callers only invoke this
	/// after the person has seen that change and confirmed it.
	public var add: @Sendable (AgentSetup.Agent) async throws -> Void

	/// Whether fxclaude and fxcodex are on this Mac, so Settings can offer them for several
	/// accounts. Defaults to both, which offers nothing.
	public var installedFxTools: @Sendable () async -> Set<FxTool>

	public init(
		detect: @escaping @Sendable () async -> [AgentApp],
		add: @escaping @Sendable (AgentSetup.Agent) async throws -> Void,
		installedFxTools: @escaping @Sendable () async -> Set<FxTool> = { Set(FxTool.allCases) }
	) {
		self.detect = detect
		self.add = add
		self.installedFxTools = installedFxTools
	}
}

// MARK: - Types

public struct AgentApp: Equatable, Identifiable, Sendable {
	public var agent: AgentSetup.Agent

	/// Whether the app or its command was found on this Mac.
	public var isInstalled: Bool

	/// Whether its configuration already lists Arx.
	public var isConfigured: Bool

	/// What Add would change, or `nil` when the app has no supported way and only the snippet is offered.
	public var change: Change?

	/// What a person can paste to set it up by hand.
	public var snippet: String

	public init(
		agent: AgentSetup.Agent,
		isInstalled: Bool,
		isConfigured: Bool,
		change: Change?,
		snippet: String
	) {
		self.agent = agent
		self.isInstalled = isInstalled
		self.isConfigured = isConfigured
		self.change = change
		self.snippet = snippet
	}

	public var id: AgentSetup.Agent { agent }

	public enum Change: Equatable, Sendable {
		/// Runs the app's own command, which edits `file`.
		case command(line: String, file: String)

		/// Adds `entry` to `file` and keeps every other entry.
		case file(path: String, entry: String)

		/// The file that changes, written with `~` for the home folder.
		public var file: String {
			switch self {
			case let .command(_, file): file
			case let .file(path, _): path
			}
		}
	}
}

public enum AgentAppsFailure: Error, Equatable, Sendable {
	/// This run may not change other apps' configuration.
	case unavailable

	/// The app has no supported way to add Arx automatically.
	case unsupported

	/// The app's own command didn't succeed.
	case commandFailed
}

extension AgentAppsClient {
	/// A client that finds nothing and changes nothing, for automated runs.
	public static var unavailable: Self {
		.init(
			detect: { [] },
			add: { _ in throw AgentAppsFailure.unavailable }
		)
	}

	/// Works on `home` only, so tests can point it at a temporary folder.
	///
	/// - Parameters:
	///   - applicationFolders: Where app bundles are looked for, such as `/Applications`.
	///   - commandFolders: Where command-line tools such as `claude` are looked for.
	///   - run: Runs a command with extra environment variables and returns its exit status.
	///   - workspaces: The accounts fxclaude and fxcodex manage, listed after the apps in their default places.
	public static func files(
		home: URL,
		applicationFolders: [URL],
		commandFolders: [URL],
		run: @escaping @Sendable (URL, [String], [String: String]) async -> Int32?,
		workspaces: @escaping @Sendable () async -> [AgentSetup.Agent] = { [] }
	) -> Self {
		let search: AgentAppsSearch = .init(
			home: home,
			applicationFolders: applicationFolders,
			commandFolders: commandFolders
		)
		return .init(
			detect: {
				(AgentSetup.Agent.allCases + (await workspaces())).map(search.app)
			},
			add: { agent in
				switch agent.kind {
				case .claude:
					guard let claude = search.command("claude")
					else { throw AgentAppsFailure.unsupported }

					// `claude` edits its own ~/.claude.json whatever `home` is, so a test may only
					// run a stand-in from outside the real home folder. In a workspace,
					// `CLAUDE_CONFIG_DIR` points it at the workspace's own file.
					guard let configuration = AgentConfigFiles.claudeUserConfiguration(for: agent, home: home)
					else { throw AgentAppsFailure.unsupported }

					try RealHomeGuard.check(configuration)
					try RealHomeGuard.check(claude)

					let environment: [String: String] = AgentSetup.claudeEnvironment(for: agent)
					// Clears an earlier registration; failing because there is none is expected.
					_ = await run(claude, AgentSetup.claudeRemoveArguments, environment)
					let status: Int32? = await run(
						claude,
						AgentSetup.claudeAddArguments(command: search.launcher.path, agent: agent),
						environment
					)
					guard status == 0
					else { throw AgentAppsFailure.commandFailed }

				case .claudeDesktop, .codex, .cursor, .antigravity, .antigravityCLI:
					try AgentConfigFiles.add(agent, launcher: search.launcher, home: home)
				}

				// The connection stands without the skill; the server's instructions cover the basics.
				_ = try? AgentSkill.install(for: agent, home: home)
			},
			installedFxTools: {
				FxTool.installed(in: commandFolders)
			}
		)
	}
}

/// Where each app and command is looked for under one home folder.
internal struct AgentAppsSearch: Sendable {
	internal var home: URL
	internal var applicationFolders: [URL]
	internal var commandFolders: [URL]

	internal init(
		home: URL,
		applicationFolders: [URL],
		commandFolders: [URL]
	) {
		self.home = home
		self.applicationFolders = applicationFolders
		self.commandFolders = commandFolders
	}

	/// The installed `arx` command every entry runs.
	internal var launcher: URL {
		CommandLineTool.url(home: home)
	}

	internal func app(_ agent: AgentSetup.Agent) -> AgentApp {
		if agent.workspace != nil { return workspaceApp(agent) }

		let launcher: String = launcher.path
		let isConfigured: Bool = AgentConfigFiles.isConfigured(agent, home: home)
		switch agent.kind {
		case .claude:
			let line: String = Self.commandLine(["claude"] + AgentSetup.claudeAddArguments(command: launcher))
			let claude: URL? = command("claude")
			return .init(
				agent: agent,
				isInstalled: claude != nil || exists(".claude"),
				isConfigured: isConfigured,
				change: claude == nil ? nil : .command(line: line, file: "~/.claude.json"),
				snippet: line
			)

		case .claudeDesktop:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: self.launcher)
			return .init(
				agent: agent,
				isInstalled: application("Claude") || exists("Library/Application Support/Claude"),
				isConfigured: isConfigured,
				change: .file(path: displayPath(for: agent), entry: entry),
				snippet: entry
			)

		case .codex:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: self.launcher)
			return .init(
				agent: agent,
				isInstalled: application("Codex") || command("codex") != nil || exists(".codex"),
				isConfigured: isConfigured,
				change: .file(path: displayPath(for: agent), entry: entry),
				snippet: entry
			)

		case .cursor:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: self.launcher)
			return .init(
				agent: agent,
				isInstalled: application("Cursor") || command("cursor") != nil || exists(".cursor"),
				isConfigured: isConfigured,
				change: .file(path: displayPath(for: agent), entry: entry),
				snippet: entry
			)

		// The app and `agy` share one configuration file, so each is installed only when its own
		// program is there; their shared `~/.gemini` folder says nothing about which one is.
		case .antigravity:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: self.launcher)
			return .init(
				agent: agent,
				isInstalled: application("Antigravity"),
				isConfigured: isConfigured,
				change: .file(path: displayPath(for: agent), entry: entry),
				snippet: entry
			)

		case .antigravityCLI:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: self.launcher)
			return .init(
				agent: agent,
				isInstalled: command("agy") != nil,
				isConfigured: isConfigured,
				change: .file(path: displayPath(for: agent), entry: entry),
				snippet: entry
			)
		}
	}

	/// The first executable named `name` in `commandFolders`.
	internal func command(_ name: String) -> URL? {
		commandFolders
			.map { $0.appending(path: name) }
			.first { FileManager.default.isExecutableFile(atPath: $0.path) }
	}

	private func application(_ name: String) -> Bool {
		applicationFolders.contains { folder in
			FileManager.default.fileExists(atPath: folder.appending(path: name + ".app").path)
		}
	}

	private func exists(_ relativePath: String) -> Bool {
		FileManager.default.fileExists(atPath: home.appending(path: relativePath).path)
	}

	/// An account in an fxclaude or fxcodex workspace. It's there because the tool listed it, so
	/// it counts as installed; Claude Code still needs the `claude` command to be added.
	private func workspaceApp(_ agent: AgentSetup.Agent) -> AgentApp {
		let isConfigured: Bool = AgentConfigFiles.isConfigured(agent, home: home)
		switch agent.kind {
		case .claude:
			// An assignment keeps its name outside the quotes, so the shell still reads it as one.
			let environment: [String] = AgentSetup.claudeEnvironment(for: agent)
				.sorted { $0.key < $1.key }
				.map { $0.key + "=" + Self.quoted($0.value) }
			let line: String = (
				environment + [Self.commandLine(["claude"] + AgentSetup.claudeAddArguments(command: launcher.path, agent: agent))]
			)
			.joined(separator: " ")
			let file: String = AgentConfigFiles.claudeUserConfiguration(for: agent, home: home)
				.map { AgentConfigFiles.displayPath($0, home: home) } ?? ""
			return .init(
				agent: agent,
				isInstalled: true,
				isConfigured: isConfigured,
				change: command("claude") == nil ? nil : .command(line: line, file: file),
				snippet: line
			)

		case .claudeDesktop, .codex, .cursor, .antigravity, .antigravityCLI:
			let entry: String = AgentConfigFiles.entry(for: agent, launcher: launcher)
			return .init(
				agent: agent,
				isInstalled: true,
				isConfigured: isConfigured,
				change: AgentConfigFiles.url(for: agent, home: home).map { .file(path: AgentConfigFiles.displayPath($0, home: home), entry: entry) },
				snippet: entry
			)
		}
	}

	private func displayPath(for agent: AgentSetup.Agent) -> String {
		AgentConfigFiles.url(for: agent, home: home).map { AgentConfigFiles.displayPath($0, home: home) } ?? ""
	}

	/// A shell command line, quoting arguments with spaces or shell characters.
	private static func commandLine(_ arguments: [String]) -> String {
		arguments.map(quoted).joined(separator: " ")
	}

	private static func quoted(_ argument: String) -> String {
		let isPlain: Bool = argument.allSatisfy { character in
			character.isLetter || character.isNumber || "-_./:=@".contains(character)
		}
		return isPlain ? argument : "'" + argument.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
	}
}

// MARK: - Dependency

extension AgentAppsClient: DependencyKey {
	/// The person's own home folder and apps. Automated runs get ``unavailable``,
	/// so they never read or write another app's configuration.
	public static var liveValue: Self {
		guard !isTesting else {
			reportIssue("AgentAppsClient.liveValue was used in a test. Supply AgentAppsClient.files(home:…) over a temporary folder.")
			return .unavailable
		}

		guard
			AgentToolsRun.isAllowed(
				environment: ProcessInfo.processInfo.environment,
				arguments: CommandLine.arguments,
				bundlePath: Bundle.main.bundlePath
			)
		else { return .unavailable }

		let home: URL = FileManager.default.homeDirectoryForCurrentUser
		// Claude Code's native installer puts `claude` in ~/.local/bin, as fxclaude's and fxcodex's
		// installers put theirs; Homebrew and npm use the others.
		let commandFolders: [URL] = [
			home.appending(path: ".local/bin"),
			URL(fileURLWithPath: "/opt/homebrew/bin"),
			URL(fileURLWithPath: "/usr/local/bin"),
			home.appending(path: ".claude/local"),
		]
		return .files(
			home: home,
			applicationFolders: [
				URL(fileURLWithPath: "/Applications"),
				home.appending(path: "Applications"),
			],
			commandFolders: commandFolders,
			run: { executable, arguments, environment in
				await AgentToolsRun.run(executable, arguments: arguments, environment: environment, timeout: .seconds(30))?.status
			},
			workspaces: {
				let search: AgentAppsSearch = .init(home: home, applicationFolders: [], commandFolders: commandFolders)
				var agents: [AgentSetup.Agent] = []
				for tool in AgentWorkspaces.Tool.allCases {
					guard
						let command = search.command(tool.rawValue),
						let result = await AgentToolsRun.run(command, arguments: AgentWorkspaces.listArguments, timeout: .seconds(10)),
						result.status == 0
					else { continue }

					agents += AgentWorkspaces.agents(from: Data(result.output.utf8), tool: tool)
				}
				return agents
			}
		)
	}

	/// Tests must supply their own client, so an unexpected call fails the test.
	public static var testValue: Self {
		.init(
			detect: unimplemented("AgentAppsClient.detect", placeholder: []),
			add: unimplemented("AgentAppsClient.add")
		)
	}

	/// Previews show every app installed and change nothing.
	public static var previewValue: Self {
		let search: AgentAppsSearch = .init(
			home: URL(fileURLWithPath: "/Users/preview", isDirectory: true),
			applicationFolders: [],
			commandFolders: []
		)
		return .init(
			detect: {
				AgentSetup.Agent.allCases.map { agent in
					var app: AgentApp = search.app(agent)
					app.isInstalled = true
					return app
				}
			},
			add: { _ in },
			installedFxTools: { [] }
		)
	}
}

extension DependencyValues {
	public var agentApps: AgentAppsClient {
		get { self[AgentAppsClient.self] }
		set { self[AgentAppsClient.self] = newValue }
	}
}
