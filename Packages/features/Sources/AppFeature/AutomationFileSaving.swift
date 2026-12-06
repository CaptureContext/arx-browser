import AgentClient
import AppKit
import AppUI
import BrowserAutomationClient
import BrowserCore
import ChatFeature
import Foundation
import _ComposableArchitecture

// MARK: - Saving files (DEV-1461)

/// Where `browser_save_file`'s folders are on this Mac, and how a saved file is shown in Finder.
/// Tests point the folders at a temporary folder of their own.
public struct AutomationSaveFolders: Sendable {
	/// The Downloads folder.
	public var downloads: @Sendable () -> URL

	/// Arx's folder in the system's temporary folder.
	public var temporary: @Sendable () -> URL

	/// Selects the file in a Finder window.
	public var reveal: @Sendable (URL) async -> Void

	public init(
		downloads: @escaping @Sendable () -> URL,
		temporary: @escaping @Sendable () -> URL,
		reveal: @escaping @Sendable (URL) async -> Void
	) {
		self.downloads = downloads
		self.temporary = temporary
		self.reveal = reveal
	}
}

extension AutomationSaveFolders: DependencyKey {
	public static var liveValue: Self {
		.init(
			downloads: {
				FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
					?? URL.homeDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
			},
			temporary: {
				// Arx Dev and Arx Preview keep theirs apart, as they keep their data.
				FileManager.default.temporaryDirectory
					.appending(path: ArxEdition.current.name, directoryHint: .isDirectory)
			},
			reveal: { url in
				await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
			}
		)
	}

	public static var testValue: Self {
		.init(
			downloads: IssueReporting.unimplemented("AutomationSaveFolders.downloads", placeholder: URL(filePath: "/dev/null")),
			temporary: IssueReporting.unimplemented("AutomationSaveFolders.temporary", placeholder: URL(filePath: "/dev/null")),
			reveal: IssueReporting.unimplemented("AutomationSaveFolders.reveal")
		)
	}
}

extension DependencyValues {
	public var automationSaveFolders: AutomationSaveFolders {
		get { self[AutomationSaveFolders.self] }
		set { self[AutomationSaveFolders.self] = newValue }
	}
}

extension AppFeature.State {
	/// The request against the client's file-saving scope: an allowed folder, and a chat only for
	/// Arx's own assistant.
	internal func automationSaveFileValidation(
		_ request: AutomationSaveFileRequest,
		client: AutomationClient
	) -> AutomationFailure? {
		do {
			try request.validate()
		} catch {
			return error
		}
		guard client.fileSaving.allows(request.folder) else { return .folderNotAllowed }
		if request.content == .conversation, automationAssistantConversation(for: client.id) == nil {
			return .invalidRequest
		}
		return nil
	}

	/// The chat the assistant `clientID` is answering in: its profile's chat with a turn running,
	/// the latest of them when there are several. Nil for any other client.
	internal func automationAssistantConversation(for clientID: UUID) -> AgentConversation? {
		guard
			let entry = automationPreferences.assistantClients.first(where: { $0.clientID == clientID }),
			let chat = chats[id: entry.profileID]
		else { return nil }

		return chat.turns.keys
			.compactMap { chat.conversations[id: $0] }
			.max { $0.updatedAt < $1.updatedAt }
	}
}

extension BrowserAutomation {
	/// `browser_save_file`, once approved: writes the text, or the assistant's chat as Markdown,
	/// to the folder the request names, within the client's limit and replacing rule.
	internal func saveFile(
		_ id: UUID,
		client: AutomationClient,
		state: inout State
	) -> Effect<Action> {
		guard
			let pending = state.automation.pending[id],
			case let .saveFile(request) = pending.request.operation
		else { return .none }

		let saving = client.fileSaving
		if let failure = state.automationSaveFileValidation(request, client: client) {
			return finish(id, result: .failure(failure), state: &state)
		}

		let text: String
		switch request.content {
		case let .text(value):
			text = value

		case .conversation:
			guard let conversation = state.automationAssistantConversation(for: client.id)
			else { return finish(id, result: .failure(.invalidRequest), state: &state) }

			text = conversation.markdown(
				you: String.localized(.appUI.chat.export.you),
				assistant: String.localized(.appUI.chat.avatar)
			)
		}
		let data = Data(text.utf8)
		guard data.count <= saving.maximumBytes
		else { return finish(id, result: .failure(.limitExceeded), state: &state) }

		@Dependency(\.automationSaveFolders)
		var foldersDependency
		let folders = foldersDependency

		let folder: URL
		let createsFolder: Bool
		switch request.folder {
		case .downloads:
			folder = folders.downloads()
			createsFolder = true

		case .temporary:
			folder = folders.temporary()
			createsFolder = true

		case .chosen:
			guard let path = saving.chosenFolder
			else { return finish(id, result: .failure(.folderNotAllowed), state: &state) }

			// The person's own folder: never made again after they removed it.
			folder = URL(filePath: path, directoryHint: .isDirectory)
			createsFolder = false
		}

		state.automation.pending[id]?.executing = true
		state.beginAgentPresence(id, now: now)

		return .run { [control] send in
			do {
				try Task.checkCancellation()
				guard await control.authorize(id) else { throw AutomationFailure.denied }

				let written = try Self.write(
					data,
					named: request.fileName,
					in: folder,
					createsFolder: createsFolder,
					ifExists: request.ifExists,
					allowsReplacing: saving.allowsReplacing
				)
				if request.reveal {
					await folders.reveal(written.url)
				}
				let saved = AutomationSavedFile(
					path: written.url.path(percentEncoded: false),
					folder: request.folder,
					bytes: data.count,
					replaced: written.replaced,
					revealed: request.reveal
				)
				await send(.automation(.event(.finished(id, .savedFile(saved)))))

			} catch is CancellationError {
				await send(.automation(.event(.finished(id, .failure(.cancelled)))))

			} catch {
				let failure = error as? AutomationFailure ?? .fileUnavailable
				await send(.automation(.event(.finished(id, .failure(failure)))))
			}
		}
		.cancellable(id: id)
	}

	/// Writes `data` as `name` in `folder`.
	///
	/// A file that's already there is kept and the new one saved as "name 2.md" (`rename`), or the
	/// write fails with `fileExists` (`fail`, and `replace` without the person's leave). New files
	/// are created without overwriting, so a file that appears meanwhile is never replaced by
	/// accident. Only a regular file is ever replaced: a folder or a link of that name fails.
	internal static func write(
		_ data: Data,
		named name: String,
		in folder: URL,
		createsFolder: Bool,
		ifExists: AutomationSaveFileRequest.IfExists,
		allowsReplacing: Bool
	) throws -> (url: URL, replaced: Bool) {
		let manager: FileManager = .default
		if createsFolder {
			try manager.createDirectory(at: folder, withIntermediateDirectories: true)
		}
		var isDirectory: ObjCBool = false
		guard manager.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory), isDirectory.boolValue
		else { throw AutomationFailure.fileUnavailable }

		let target = folder.appending(path: name, directoryHint: .notDirectory)
		if ifExists == .replace, allowsReplacing, let type = Self.itemType(at: target) {
			guard type == .typeRegular else { throw AutomationFailure.fileExists }
			try data.write(to: target, options: .atomic)
			return (target, true)
		}

		let stem = (name as NSString).deletingPathExtension
		let pathExtension = (name as NSString).pathExtension
		for number in 1...999 {
			let candidate = number == 1
				? target
				: folder.appending(path: "\(stem) \(number).\(pathExtension)", directoryHint: .notDirectory)
			do {
				try data.write(to: candidate, options: .withoutOverwriting)
				return (candidate, false)
			} catch CocoaError.fileWriteFileExists {
				guard ifExists == .rename else { throw AutomationFailure.fileExists }
			}
		}
		throw AutomationFailure.fileExists
	}

	/// What's at `url` without following a link: nil when nothing is.
	private static func itemType(at url: URL) -> FileAttributeType? {
		let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
		return attributes?[.type].map { FileAttributeType(rawValue: ($0 as? String) ?? "") }
	}
}
