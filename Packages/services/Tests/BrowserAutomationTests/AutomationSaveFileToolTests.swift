import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-1461: `browser_save_file` writes a plain-text file to a folder the person allows.
internal struct AutomationSaveFileToolTests {
	private static let operationID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000001461")!

	private static func save(_ extra: [String: Value]) throws -> AutomationSaveFileRequest {
		var arguments: [String: Value] = [
			"operationID": .string(operationID.uuidString),
			"name": .string("notes"),
		]
		arguments.merge(extra) { $1 }
		guard case let .saveFile(request) = try AutomationTools.operation(name: "browser_save_file", arguments: arguments)
		else { throw AutomationFailure.invalidRequest }
		return request
	}

	@Test
	internal func textGoesToDownloadsAsMarkdownByDefault() throws {
		let request = try Self.save(["text": .string("# Notes")])
		expectNoDifference(request, .init(operationID: Self.operationID, name: "notes", content: .text("# Notes")))
		expectNoDifference(request.fileName, "notes.md")
		expectNoDifference(request.folder, .downloads)
		expectNoDifference(request.ifExists, .rename)
	}

	@Test
	internal func theChatTheFolderAndTheRulesAreArguments() throws {
		let request = try Self.save([
			"conversation": .bool(true),
			"folder": .string("temporary"),
			"ifExists": .string("replace"),
			"reveal": .bool(true),
		])
		expectNoDifference(request.content, .conversation)
		expectNoDifference(request.folder, .temporary)
		expectNoDifference(request.ifExists, .replace)
		expectNoDifference(request.reveal, true)
		expectNoDifference(AutomationOperation.saveFile(request).riskTier, .destructive)
		expectNoDifference(AutomationOperation.saveFile(try Self.save(["text": .string("")])).riskTier, .mutate)
	}

	private static let malformed: [[String: Value]] = {
		let text: Value = .string("a")
		var calls: [[String: Value]] = [[:]]
		calls.append(["text": text, "conversation": Value.bool(true)])
		calls.append(["text": Value.int(1)])
		calls.append(["text": text, "folder": Value.string("desktop")])
		calls.append(["text": text, "ifExists": Value.string("merge")])
		calls.append(["text": text, "path": Value.string("/tmp/a.md")])
		calls.append(["text": text, "name": Value.string("../a.md")])
		calls.append(["text": text, "name": Value.string("script.sh")])
		calls.append(["text": text, "name": Value.string(".env")])
		return calls
	}()

	@Test(arguments: malformed)
	internal func malformedCallsAreRefused(arguments: [String: Value]) {
		#expect(throws: AutomationFailure.invalidRequest) { try Self.save(arguments) }
	}

	@Test
	internal func textOverOneMessageIsRefused() {
		let text = String(repeating: "a", count: AutomationSaveFileRequest.maximumTextBytes + 1)
		#expect(throws: AutomationFailure.limitExceeded) { try Self.save(["text": .string(text)]) }
	}

	/// The grant alone lists it, in the core listing too; without it the tool isn't there.
	@Test
	internal func onlyTheSaveFilesGrantListsIt() {
		let granted = AutomationGrantSummary(capabilities: [.saveFiles])
		let names = AutomationTools.definitions(for: granted, listing: .core(added: [])).map(\.name)
		#expect(names.contains("browser_save_file"))
		#expect(AutomationTools.definitions(for: granted).map(\.name) == ["browser_save_file"])

		let reading = AutomationGrantSummary(capabilities: [.read, .pageContent, .files])
		#expect(!AutomationTools.definitions(for: reading).map(\.name).contains("browser_save_file"))
	}

	@Test
	internal func theAnswerNamesThePath() throws {
		let payload = AutomationTools.savedFilePayload(.init(
			path: "/Users/me/Downloads/notes 2.md",
			folder: .downloads,
			bytes: 7,
			revealed: true
		))
		expectNoDifference(payload, .object([
			"kind": .string("savedFile"),
			"name": .string("notes 2.md"),
			"path": .string("/Users/me/Downloads/notes 2.md"),
			"folder": .string("downloads"),
			"bytes": .int(7),
			"replaced": .bool(false),
			"revealed": .bool(true),
		]))
	}

	/// Two writes that differ only in their text never share a binding, so a repeat can't collect
	/// another file's receipt.
	@Test
	internal func theBindingCoversTheText() throws {
		let first = AutomationSecurity.mutationBinding(.saveFile(try Self.save(["text": .string("one")])))
		let second = AutomationSecurity.mutationBinding(.saveFile(try Self.save(["text": .string("two")])))
		#expect(first != nil)
		#expect(first != second)
	}
}
