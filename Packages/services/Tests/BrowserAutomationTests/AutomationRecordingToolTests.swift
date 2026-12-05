import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-870: `browser_record` records a tab to an MP4 and returns a contact sheet.
internal struct AutomationRecordingToolTests {
	private static let revision: String = String(repeating: "a", count: 64)
	private static let target: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000870")!

	private static func record(_ extra: [String: Value] = [:]) throws -> AutomationRecordingRequest {
		var arguments: [String: Value] = [
			"targetID": .string(target.uuidString),
			"expectedRevision": .string(revision),
			"duration": .int(2),
		]
		arguments.merge(extra) { $1 }
		guard case let .record(request) = try AutomationTools.operation(name: "browser_record", arguments: arguments)
		else { throw AutomationFailure.invalidRequest }
		return request
	}

	/// A finished two-second deterministic recording at 60 fps, with a tiny JPEG for its sheet.
	internal static func result(request: AutomationRecordingRequest? = nil) -> AutomationRecordingResult {
		let request = request ?? .init(
			targetID: target,
			expectedRevision: revision,
			framesPerSecond: 60,
			duration: 2,
			timing: .deterministic
		)
		return .init(
			request: request,
			profileID: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
			documentRevision: 4,
			recordingID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
			file: .init(name: "Fixture 2026-12-05 at 18.00.00.mp4", path: "/tmp/Fixture.mp4", bytes: 4_096),
			width: 1280,
			height: 200,
			frameCount: 120,
			distinctFrameCount: 120,
			duration: 2,
			viewportWidth: 1280,
			viewportHeight: 200,
			deviceScale: 1,
			ending: .completed,
			keyFrameTimes: [0, 0.28, 0.57, 0.85, 1.13, 1.42, 1.7, 1.98],
			contactSheet: .init(data: Data([0xFF, 0xD8, 0xFF, 0xD9]), format: .jpeg, width: 1954, height: 290)
		)
	}

	@Test
	internal func defaultsAreThirtyFramesARealTimeViewportIntoDownloads() throws {
		let request = try Self.record()
		expectNoDifference(request.mode, .viewport)
		expectNoDifference(request.framesPerSecond, 30)
		expectNoDifference(request.timing, .realTime)
		expectNoDifference(request.destination, .downloads)
		expectNoDifference(request.scale, 1)
		#expect(!request.markers && !request.audio)
		expectNoDifference(request.viewport, nil)
	}

	@Test
	internal func aDeterministicRecordingOfAnElementInAViewport() throws {
		let request = try Self.record([
			"timing": .string("deterministic"),
			"framesPerSecond": .int(60),
			"mode": .string("element"),
			"snapshotID": .string("snapshot"),
			"reference": .string("e4"),
			"viewport": .object(["width": .int(1280), "height": .int(200)]),
			"markers": .bool(true),
			"destination": .string("ask"),
			"scale": .double(0.5),
		])
		expectNoDifference(request.timing, .deterministic)
		expectNoDifference(request.frameCount, 120)
		expectNoDifference(request.element, .init(snapshotID: "snapshot", reference: "e4"))
		expectNoDifference(request.viewport, PageViewport(width: 1280, height: 200))
		expectNoDifference(request.destination, .ask)
		#expect(request.markers)
	}

	@Test
	internal func audioIsRefusedAsUnsupported() {
		#expect(throws: AutomationFailure.unsupported) { try Self.record(["audio": .bool(true)]) }
	}

	@Test
	internal func outOfRangeArgumentsAreRefused() {
		let invalid: [[String: Value]] = [
			["framesPerSecond": .int(24)],
			["duration": .int(61)],
			["timing": .string("deterministic"), "duration": .int(30), "framesPerSecond": .int(60)],
			["timing": .string("virtual")],
			["destination": .string("/tmp")],
			["path": .string("/tmp/a.mp4")],
			["mode": .string("region")],
			["snapshotID": .string("snapshot")],
			["scale": .int(2)],
		]
		for arguments in invalid {
			#expect(throws: AutomationFailure.invalidRequest, "\(arguments)") { try Self.record(arguments) }
		}
	}

	@Test
	internal func theRecordingGrantAloneListsIt() {
		#expect(AutomationTools.requiredCapabilities(forTool: "browser_record") == [.read, .recording])
		let screenshots = AutomationTools.definitions(for: .init(capabilities: [.read, .screenshots]))
		#expect(!screenshots.map(\.name).contains("browser_record"))
		let recording = AutomationTools.definitions(for: .init(capabilities: [.read, .recording]))
		#expect(recording.map(\.name).contains("browser_record"))
		#expect(!recording.map(\.name).contains("browser_capture"))
		#expect(AutomationTools.focusedTabTools.contains("browser_record"))
	}

	@Test
	internal func theResultCarriesTheFileAndTheContactSheetInline() throws {
		let result = try BrowserMCPServer.toolResult(.recording(Self.result()))
		#expect(result.isError == false)
		guard
			result.content.count == 2,
			case let .image(encoded, mimeType, _, _) = result.content[1],
			case let .object(root) = result.structuredContent,
			case let .object(payload) = root["result"],
			case let .object(file) = payload["file"]
		else {
			Issue.record("Expected text, a contact sheet and a file: \(result)")
			return
		}
		expectNoDifference(mimeType, "image/jpeg")
		expectNoDifference(Data(base64Encoded: encoded), Data([0xFF, 0xD8, 0xFF, 0xD9]))
		expectNoDifference(payload["kind"], .string("recording"))
		expectNoDifference(payload["frameCount"], .int(120))
		expectNoDifference(payload["distinctFrameCount"], .int(120))
		expectNoDifference(payload["ending"], .string("completed"))
		expectNoDifference(file["path"], .string("/tmp/Fixture.mp4"))
		#expect(try JSONEncoder().encode(AutomationIPC.Reply.result(.recording(Self.result()))).count
			<= AutomationIPC.maximumResponseBytes(for: .recording(Self.result())))
	}
}
