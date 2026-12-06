import BrowserCore
import Foundation
import _MCP

// MARK: - Saving files (DEV-1461)

extension AutomationTools {
	internal static let saveFileToolName: String = "browser_save_file"

	internal static var saveFileDefinition: Tool {
		.init(
			name: saveFileToolName,
			title: "Save a text file",
			description: """
			Saves one plain-text file to a folder the user allows and returns its path. Pass text (UTF-8), or \
			conversation: true to save the chat you're answering in as Markdown, exactly as Arx exports it (Arx's \
			built-in assistant only; other clients get invalidRequest). name is a file name, never a path: it ends \
			in .md, .markdown, .txt, .text, .json, .csv, .tsv, .xml, .yaml, .yml or .log, and gets .md without one. \
			folder is downloads (the Downloads folder), temporary (Arx's folder in the system's temporary folder, \
			emptied by macOS in time) or chosen (the folder the user picked for you); folderNotAllowed means the user \
			hasn't allowed that one. ifExists: rename (default) keeps the old file and saves "name 2.md"; fail \
			returns fileExists; replace overwrites it only when the user allows replacing, and asks like a \
			destructive action. text is at most 48 KB per call; a file over the user's size limit (100 KB, 1 MB or \
			10 MB) fails with limitExceeded. \
			reveal: true shows the file in Finder. operationID is a unique UUID; calling again with the same one \
			returns the same file. Needs the saveFiles grant, which the user turns on and scopes in Settings › MCP › \
			Clients. Never put passwords, tokens or other secrets in a file.
			""",
			inputSchema: schema(
				properties: [
					"operationID": string(maximum: 36),
					"name": string(maximum: AutomationSaveFileRequest.maximumNameBytes),
					"folder": .object([
						"type": .string("string"),
						"enum": .array(AutomationSaveFolder.allCases.map { .string($0.rawValue) }),
						"default": .string(AutomationSaveFolder.downloads.rawValue),
					]),
					"text": .object([
						"type": .string("string"),
						"maxLength": .int(AutomationSaveFileRequest.maximumTextBytes),
					]),
					"conversation": .object(["type": .string("boolean"), "default": .bool(false)]),
					"ifExists": .object([
						"type": .string("string"),
						"enum": .array(AutomationSaveFileRequest.IfExists.allCases.map { .string($0.rawValue) }),
						"default": .string(AutomationSaveFileRequest.IfExists.rename.rawValue),
					]),
					"reveal": .object(["type": .string("boolean"), "default": .bool(false)]),
				],
				required: ["operationID", "name"]
			),
			annotations: .init(
				readOnlyHint: false,
				destructiveHint: false,
				idempotentHint: false,
				openWorldHint: false
			)
		)
	}

	/// Exactly one of `text` and `conversation: true`.
	internal static func saveFileOperation(_ arguments: [String: Value]) throws -> AutomationOperation {
		guard
			Set(arguments.keys).isSubset(of: ["operationID", "name", "folder", "text", "conversation", "ifExists", "reveal"]),
			let operationID = try optionalString("operationID", in: arguments, maximum: 36).flatMap(UUID.init(uuidString:)),
			let name = try optionalString("name", in: arguments, maximum: AutomationSaveFileRequest.maximumNameBytes)
		else { throw AutomationFailure.invalidRequest }

		func parsed<Parsed: RawRepresentable<String>>(_ key: String, default value: Parsed) throws -> Parsed {
			guard let raw = arguments[key] else { return value }
			guard let parsed = raw.stringValue.flatMap(Parsed.init(rawValue:))
			else { throw AutomationFailure.invalidRequest }
			return parsed
		}

		let content: AutomationSaveFileRequest.Content
		switch (arguments["text"], try boolean("conversation", in: arguments)) {
		case let (text?, false):
			// Empty text is a valid empty file; only its size is limited.
			guard let text = text.stringValue else { throw AutomationFailure.invalidRequest }
			guard text.utf8.count <= AutomationSaveFileRequest.maximumTextBytes
			else { throw AutomationFailure.limitExceeded }
			content = .text(text)

		case (nil, true):
			content = .conversation

		default:
			throw AutomationFailure.invalidRequest
		}

		let request = AutomationSaveFileRequest(
			operationID: operationID,
			name: name,
			folder: try parsed("folder", default: AutomationSaveFolder.downloads),
			content: content,
			ifExists: try parsed("ifExists", default: AutomationSaveFileRequest.IfExists.rename),
			reveal: try boolean("reveal", in: arguments)
		)
		try request.validate()
		return .saveFile(request)
	}

	internal static func savedFilePayload(_ file: AutomationSavedFile) -> Value {
		.object([
			"kind": .string("savedFile"),
			"name": .string(file.name),
			"path": .string(file.path),
			"folder": .string(file.folder.rawValue),
			"bytes": .int(file.bytes),
			"replaced": .bool(file.replaced),
			"revealed": .bool(file.revealed),
		])
	}
}
