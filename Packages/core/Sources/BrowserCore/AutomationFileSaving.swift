import Foundation

// MARK: - Saving files (DEV-1461)

/// A folder an agent may save a file to. An agent names one of these, never a path.
public enum AutomationSaveFolder: String, Codable, CaseIterable, Comparable, Hashable, Sendable {
	/// The Downloads folder.
	case downloads

	/// A folder of Arx's own in the system's temporary folder, which macOS empties in time.
	case temporary

	/// The folder the person picked for this client in Settings.
	case chosen

	public static func < (lhs: Self, rhs: Self) -> Bool {
		let order: [Self] = allCases
		return (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
	}
}

/// Where and how a client may save files, set by the person beside the `saveFiles` grant. The
/// grant itself is the switch: this only scopes it.
public struct AutomationFileSaving: Codable, Equatable, Hashable, Sendable {
	/// The folders the person allows. `chosen` counts only while `chosenFolder` is set.
	public var folders: Set<AutomationSaveFolder>

	/// The absolute path of the folder the person picked, for `chosen`.
	public var chosenFolder: String?

	/// Whether the client may replace a file that's already there. Without it, a file with the
	/// same name is kept and the new one gets a free name, or the call fails when it asked to replace.
	public var allowsReplacing: Bool

	/// The largest file the client may write, in bytes: one of `sizeLimits`.
	public var maximumBytes: Int

	public init(
		folders: Set<AutomationSaveFolder> = [.downloads, .temporary],
		chosenFolder: String? = nil,
		allowsReplacing: Bool = false,
		maximumBytes: Int = 1_000_000
	) {
		self.folders = folders
		self.chosenFolder = chosenFolder
		self.allowsReplacing = allowsReplacing
		self.maximumBytes = maximumBytes
	}

	/// What a client gets when the person turns saving on: Downloads and the temporary folder,
	/// files up to 1 MB, and nothing replaced.
	public static let `default`: Self = .init()

	/// The limits Settings offers: 100 KB, 1 MB and 10 MB.
	public static let sizeLimits: [Int] = [100_000, 1_000_000, 10_000_000]

	/// Whether a file may go to `folder`.
	public func allows(_ folder: AutomationSaveFolder) -> Bool {
		guard folders.contains(folder) else { return false }
		return folder != .chosen || chosenFolder?.isEmpty == false
	}

	public func validate() throws(AutomationFailure) {
		guard Self.sizeLimits.contains(maximumBytes) else { throw .invalidRequest }
		if let chosenFolder {
			guard chosenFolder.hasPrefix("/"), chosenFolder.utf8.count <= 1_024 else { throw .invalidRequest }
		}
	}
}

/// `browser_save_file`: one text file written to a folder the person allows.
public struct AutomationSaveFileRequest: Codable, Equatable, Hashable, Sendable {
	/// Names the write, so a call repeated while Arx asks the person collects its result and
	/// nothing is written twice.
	public var operationID: UUID

	/// The file's name, with one of `allowedExtensions`. Without an extension it gets `.md`.
	public var name: String
	public var folder: AutomationSaveFolder
	public var content: Content
	public var ifExists: IfExists

	/// Shows the file in Finder once it's written.
	public var reveal: Bool

	public init(
		operationID: UUID,
		name: String,
		folder: AutomationSaveFolder = .downloads,
		content: Content,
		ifExists: IfExists = .rename,
		reveal: Bool = false
	) {
		self.operationID = operationID
		self.name = name
		self.folder = folder
		self.content = content
		self.ifExists = ifExists
		self.reveal = reveal
	}

	public enum Content: Codable, Equatable, Hashable, Sendable {
		/// Text the agent wrote, saved as UTF-8.
		case text(String)

		/// The chat the agent is answering in, as Arx's own Markdown export writes it. Only Arx's
		/// built-in assistant has one.
		case conversation
	}

	/// What happens when the folder already has a file with that name.
	public enum IfExists: String, Codable, CaseIterable, Hashable, Sendable {
		/// Keeps the old file and saves the new one as "name 2.md", "name 3.md" and so on.
		case rename

		/// Replaces the old file, when the person allows replacing.
		case replace

		/// Fails with `fileExists`.
		case fail
	}

	/// Plain text only: nothing a double-click would run or a browser would open as a page.
	public static let allowedExtensions: Set<String> = [
		"md", "markdown", "txt", "text", "json", "csv", "tsv", "xml", "yaml", "yml", "log",
	]

	/// The most any client may write, whatever the person's limit: the largest limit Settings offers.
	public static let maximumBytes: Int = AutomationFileSaving.sizeLimits.max() ?? 10_000_000

	/// The most text an agent may send in one call. A request travels in one MCP message and one
	/// socket frame, both at most 64 KiB, so its text must leave room for escaping and the rest.
	/// Arx's own export of a chat isn't sent, so only the person's limit bounds it.
	public static let maximumTextBytes: Int = 48_000

	public static let maximumNameBytes: Int = 200

	/// The name the file is saved under: trimmed, with `.md` when it had no extension.
	public var fileName: String {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		return (trimmed as NSString).pathExtension.isEmpty ? trimmed + ".md" : trimmed
	}

	public func validate() throws(AutomationFailure) {
		let fileName = fileName
		let stem = (fileName as NSString).deletingPathExtension
		guard
			!stem.trimmingCharacters(in: .whitespaces).isEmpty,
			fileName.utf8.count <= Self.maximumNameBytes,
			!fileName.hasPrefix("."),
			!fileName.contains("/"),
			!fileName.contains(":"),
			!fileName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
			Self.allowedExtensions.contains((fileName as NSString).pathExtension.lowercased())
		else { throw .invalidRequest }

		if case let .text(text) = content, text.utf8.count > Self.maximumTextBytes {
			throw .limitExceeded
		}
	}
}

/// Where `browser_save_file` put the file.
public struct AutomationSavedFile: Codable, Equatable, Hashable, Sendable {
	/// The file's absolute path.
	public var path: String
	public var folder: AutomationSaveFolder
	public var bytes: Int

	/// The file replaced one of the same name.
	public var replaced: Bool

	/// Finder shows the file.
	public var revealed: Bool

	public init(
		path: String,
		folder: AutomationSaveFolder,
		bytes: Int,
		replaced: Bool = false,
		revealed: Bool = false
	) {
		self.path = path
		self.folder = folder
		self.bytes = bytes
		self.replaced = replaced
		self.revealed = revealed
	}

	public var name: String {
		(path as NSString).lastPathComponent
	}

	public func validate() throws(AutomationFailure) {
		guard
			path.hasPrefix("/"),
			path.utf8.count <= 2_048,
			bytes >= 0,
			bytes <= AutomationSaveFileRequest.maximumBytes
		else { throw .invalidRequest }
	}
}
