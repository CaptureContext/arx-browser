import Foundation

/// fxclaude and fxcodex (https://capturecontext.dev/tools): free command-line tools that run the
/// Claude and Codex apps with several accounts at once, one workspace each. Arx connects each
/// account to MCP as a client of its own (DEV-1450), and an App Links script hands a link to one
/// account's window with `open-url`. Arx offers them where they help; it never installs them itself.
public enum FxTool: String, CaseIterable, Hashable, Codable, Sendable {
	case fxclaude
	case fxcodex

	/// The app whose accounts it manages, as people know it.
	public var appName: String {
		switch self {
		case .fxclaude: "Claude"
		case .fxcodex: "Codex"
		}
	}

	/// The tool's page, with what it does and how to install it.
	public var page: URL {
		switch self {
		case .fxclaude: URL(string: "https://capturecontext.dev/tools/fxclaude")!
		case .fxcodex: URL(string: "https://capturecontext.dev/tools/fxcodex")!
		}
	}

	/// The install line the tool's page gives, to paste in Terminal.
	public var installCommand: String {
		"curl -fsSL \(page.absoluteString)/install.sh | sh"
	}

	/// The tool for an App Links handler's scheme: `claude` or `codex`.
	public init?(appLinkScheme scheme: String) {
		switch scheme.lowercased() {
		case "claude": self = .fxclaude
		case "codex": self = .fxcodex
		default: return nil
		}
	}

	/// Where the tools' installers and Homebrew put their commands.
	public static func commandFolders(home: URL) -> [URL] {
		[
			home.appending(path: ".local/bin"),
			URL(fileURLWithPath: "/opt/homebrew/bin"),
			URL(fileURLWithPath: "/usr/local/bin"),
		]
	}

	/// The tools whose command is in one of `folders`.
	public static func installed(in folders: [URL]) -> Set<Self> {
		Set(allCases.filter { tool in
			folders.contains { FileManager.default.isExecutableFile(atPath: $0.appending(path: tool.rawValue).path) }
		})
	}
}
