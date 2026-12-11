import AgentToolsClient
import AppKit
import BrowserAutomationClient
import BrowserCore
import Foundation
import _CommandLine

/// What `arx setup` and `arx remove` are given: an agent such as `claude`, an account in an
/// fxclaude or fxcodex workspace such as `claude@work`, or `command`.
internal struct SetupArgument: ExpressibleByArgument, Sendable {
	internal var text: String

	/// Only names that could be right are accepted, so a mistake is a usage error before anything runs.
	internal init?(argument: String) {
		let parts = argument.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
		let isKnown = argument == "command" || AgentSetup.Agent.Kind(rawValue: parts[0]) != nil
		let isWorkspace = parts.count == 2
			&& AgentWorkspaces.Tool(kind: AgentSetup.Agent.Kind(rawValue: parts[0]) ?? .cursor) != nil
			&& !parts[1].isEmpty
		guard isKnown, parts.count == 1 || isWorkspace else { return nil }
		self.text = argument
	}

	/// Whether it names an fxclaude or fxcodex account, which needs their workspace lists.
	internal var isWorkspace: Bool {
		text.contains("@")
	}
}

/// What `arx setup` and `arx remove` act on: an agent, or the command itself.
internal enum SetupTarget: Hashable, Sendable {
	case agent(AgentSetup.Agent)
	case command

	internal var agent: AgentSetup.Agent? {
		guard case let .agent(agent) = self else { return nil }
		return agent
	}

	internal var title: String {
		agent?.title ?? "The arx command"
	}

	internal var name: String {
		guard let agent else { return "command" }
		guard let workspace = agent.workspace else { return agent.rawValue }
		return agent.kind.rawValue + "@" + workspace.name
	}

	/// Asks only at a terminal, so an agent running this never waits on a prompt.
	/// Choosing here isn't approval: connecting an agent is still confirmed in Arx.
	internal static func resolve(
		_ argument: SetupArgument?,
		asking message: String
	) async throws -> Self {
		// Listing workspaces runs fxclaude and fxcodex: only for a workspace's name or the menu.
		let workspaces = argument.map(\.isWorkspace) ?? true ? await FxWorkspaces.list() : []
		let targets: [Self] = AgentSetup.Agent.allCases.map(Self.agent)
			+ workspaces.map(Self.agent)
			+ [.command]
		if let argument {
			if let target = targets.first(where: { $0.name == argument.text }) { return target }
			if let agent = AgentWorkspaces.find(argument.text, in: workspaces) { return .agent(agent) }
			Terminal.fail("Unknown \(argument.text). Name one of: \(targets.map(\.name).joined(separator: ", ")).\n")
			throw ExitCode.usage
		}
		guard Terminal.isInteractive else {
			Terminal.fail("Name one of: \(targets.map(\.name).joined(separator: ", ")).\n")
			throw ExitCode.usage
		}
		do {
			return try Promptberry.select(
				message,
				options: targets.map { SelectOption(value: $0, label: $0.title) }
			)
		} catch is PromptCancelled {
			throw ExitCode.needsPerson
		}
	}
}

/// The accounts fxclaude and fxcodex manage, from their own `--json workspace list`.
/// Neither tool being installed just means no workspaces.
internal enum FxWorkspaces {
	internal static func list() async -> [AgentSetup.Agent] {
		var agents: [AgentSetup.Agent] = []
		for tool in AgentWorkspaces.Tool.allCases {
			guard let output = await run(tool.rawValue, AgentWorkspaces.listArguments) else { continue }
			agents += AgentWorkspaces.agents(from: output, tool: tool)
		}
		return agents
	}

	private static func run(
		_ name: String,
		_ arguments: [String]
	) async -> Data? {
		let candidates = [Terminal.home.appending(path: ".local/bin").appending(path: name)]
			+ (ProcessInfo.processInfo.environment["PATH"] ?? "")
			.split(separator: ":")
			.map { URL(fileURLWithPath: String($0)).appending(path: name) }
		guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
		else { return nil }

		let process = Process()
		process.executableURL = executable
		process.arguments = arguments
		process.standardInput = FileHandle.nullDevice
		process.standardError = FileHandle.nullDevice
		let pipe = Pipe()
		process.standardOutput = pipe
		do {
			try process.run()
		} catch {
			return nil
		}
		let data = await Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }.value
		process.waitUntilExit()
		return process.terminationStatus == 0 ? data : nil
	}
}

internal struct SetupCommand: AsyncParsableCommand {
	internal static let configuration: CommandConfiguration = .init(
		commandName: "setup",
		abstract: "Connect an agent, or put arx on the PATH."
	)

	private static let approvalTimeout: Duration = .seconds(180)

	@Argument(help: "What to set up: claude, claude-desktop, codex, cursor, antigravity, antigravity-cli, command, or an fxclaude or fxcodex account such as claude@work. Asks at a terminal when left out.")
	internal var target: SetupArgument?

	internal init() {}

	internal func run() async throws {
		let target = try await SetupTarget.resolve(target, asking: "What should Arx set up?")
		let home = Terminal.home
		do {
			let launcher = try Launcher.install(home: home)
			guard let agent = target.agent else {
				Terminal.write("arx is at \(launcher.path)\n")
				if !Launcher.isOnPath(launcher) {
					Terminal.write("Add \(launcher.deletingLastPathComponent().path) to your PATH to run it from anywhere.\n")
				}
				return
			}
			guard await requestApproval(for: agent, home: home) else {
				Terminal.fail("Not connected: nobody approved it in Arx.\n")
				throw ExitCode.needsPerson
			}
			try await AgentConfiguration.add(agent, launcher: launcher, home: home)
			if let skill = AgentConfiguration.addSkill(agent, home: home) {
				Terminal.write(
					"Installed the \(AgentSkill.name) skill at \(skill.path), with \(AgentSiteSkill.all.count) site skills beside it.\n"
				)
			}
			Terminal.write("Connected \(agent.title). Grant it access in Arx under Settings > MCP > Clients, then restart it.\n")
		} catch let exit as ExitCode {
			throw exit
		} catch {
			Terminal.fail("Setup failed: \(error)\n")
			throw ExitCode.failure
		}
	}

	/// Waits for the running app's answer, opening Arx first if it isn't running.
	private func requestApproval(
		for agent: AgentSetup.Agent,
		home: URL
	) async -> Bool {
		let request = AgentSetup.Request(id: UUID(), agent: agent)
		if !ArxApplication.isRunning {
			await ArxApplication.open()
			try? await Task.sleep(for: .seconds(3))
		}
		Terminal.write("Confirm connecting \(agent.title) in Arx…\n")
		DistributedNotificationCenter.default().postNotificationName(
			AgentSetup.requestNotification,
			object: nil,
			userInfo: request.userInfo,
			deliverImmediately: true
		)
		let deadline = ContinuousClock.now + Self.approvalTimeout
		while ContinuousClock.now < deadline {
			if let reply = AgentSetup.read(agent, home: home), reply.requestID == request.id {
				if reply.credential == nil {
					try? FileManager.default.removeItem(at: AgentSetup.file(for: agent, home: home))
				}
				return reply.credential != nil
			}
			try? await Task.sleep(for: .milliseconds(250))
		}
		return false
	}
}

internal struct RemoveCommand: AsyncParsableCommand {
	internal static let configuration: CommandConfiguration = .init(
		commandName: "remove",
		abstract: "Take an agent or the arx command out again."
	)

	@Argument(help: "What to remove, named as for setup. Asks at a terminal when left out.")
	internal var target: SetupArgument?

	internal init() {}

	internal func run() async throws {
		let target = try await SetupTarget.resolve(target, asking: "What should Arx remove?")
		let home = Terminal.home
		do {
			guard let agent = target.agent else {
				try Launcher.remove(home: home)
				Terminal.write("Removed \(Launcher.url(home: home).path)\n")
				return
			}
			try await AgentConfiguration.remove(agent, home: home)
			if let clientID = AgentSetup.read(agent, home: home)?.credential?.clientID {
				DistributedNotificationCenter.default().postNotificationName(
					AgentSetup.revokeNotification,
					object: nil,
					userInfo: ["clientID": clientID.uuidString],
					deliverImmediately: true
				)
			}
			try? FileManager.default.removeItem(at: AgentSetup.file(for: agent, home: home))
			Terminal.write("Removed \(agent.title).\n")
		} catch {
			Terminal.fail("Remove failed: \(error)\n")
			throw ExitCode.failure
		}
	}
}

internal struct StatusCommand: ParsableCommand {
	internal static let configuration: CommandConfiguration = .init(
		commandName: "status",
		abstract: "Whether Arx and its MCP server are running, and who's connected."
	)

	@Flag(help: "Print JSON.")
	internal var json: Bool = false

	internal init() {}

	internal func run() throws {
		let home = Terminal.home
		let isRunning = ArxApplication.isRunning
		let connected = AgentSetup.connected(home: home)
		let socket = connected.lazy.compactMap { AgentSetup.read($0, home: home)?.credential?.socket }.first
		let isServing = isRunning && socket.map(FileManager.default.fileExists(atPath:)) == true
		guard json else {
			Terminal.write("Arx: \(isRunning ? "running" : "not running")\n")
			Terminal.write("MCP server: \(isServing ? "running" : "not confirmed running")\n")
			Terminal.write("Agents: \(connected.isEmpty ? "none" : connected.map(\.rawValue).joined(separator: ", "))\n")
			return
		}
		let object: [String: Any] = [
			"running": isRunning,
			"serving": isServing,
			"agents": connected.map(\.rawValue),
		]
		let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
		Terminal.write(String(decoding: data, as: UTF8.self) + "\n")
	}
}

internal enum ArxApplication {
	/// The app around this command, or the installed Arx for a copy in `~/.local/bin`.
	private static let bundleID: String = ArxEdition.current.bundleIdentifier

	internal static var isRunning: Bool {
		!NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
	}

	internal static func open() async {
		_ = try? await Subprocess.run(
			.path("/usr/bin/open"),
			arguments: ["-b", bundleID],
			output: .discarded,
			error: .discarded
		)
	}
}
