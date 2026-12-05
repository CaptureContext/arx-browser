import BrowserCore
import CustomDump
import Foundation
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-866: `browser_tabs` gives a page a viewport with no window, and `browser_capture` takes a
/// region of the document.
internal struct AutomationViewportTests {
	private static let revision: String = String(repeating: "a", count: 64)
	private static let target: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000866")!
	private static let operation: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

	private static func tabs(
		_ action: AutomationCommand.Action,
		_ extra: [String: Value] = [:]
	) -> [String: Value] {
		var arguments: [String: Value] = [
			"operationID": .string(operation.uuidString),
			"action": .string(action.rawValue),
			"targetID": .string(target.uuidString),
			"expectedRevision": .string(revision),
		]
		if action == .openTab { arguments["url"] = .string("https://capturecontext.dev/") }
		arguments.merge(extra) { $1 }
		return arguments
	}

	private static func command(_ arguments: [String: Value]) throws -> AutomationCommand {
		guard case let .command(command) = try AutomationTools.operation(name: "browser_tabs", arguments: arguments)
		else { throw AutomationFailure.invalidRequest }
		return command
	}

	private static let phone: Value = .object([
		"width": .int(390),
		"height": .int(844),
		"scale": .int(3),
		"mobile": .bool(true),
	])

	@Test
	internal func openTabTakesAViewportWithDefaults() throws {
		let command = try Self.command(Self.tabs(.openTab, ["viewport": Self.phone]))
		expectNoDifference(
			command.viewport,
			PageViewport(width: 390, height: 844, scale: 3, mobile: true, visibility: .hidden)
		)

		let plain = try Self.command(Self.tabs(.openTab, [
			"viewport": .object(["width": .int(1280), "height": .int(800), "visibility": .string("visible")]),
		]))
		expectNoDifference(plain.viewport, PageViewport(width: 1280, height: 800, visibility: .visible))
		expectNoDifference(try Self.command(Self.tabs(.openTab)).viewport, nil)
	}

	@Test
	internal func setViewportTakesAViewportOrNullAndNeedsOne() throws {
		let set = try Self.command(Self.tabs(.setViewport, ["viewport": Self.phone]))
		expectNoDifference(set.action, .setViewport)
		expectNoDifference(set.viewport?.physicalWidth, 1_170)
		expectNoDifference(set.viewport?.physicalHeight, 2_532)

		let end = try Self.command(Self.tabs(.setViewport, ["viewport": .null]))
		expectNoDifference(end.viewport, nil)

		#expect(throws: AutomationFailure.invalidRequest) { try Self.command(Self.tabs(.setViewport)) }
	}

	/// The headless smoke's `openTab` result came back without the viewport the engine applied.
	@Test
	internal func theCommandResultCarriesTheAppliedViewport() throws {
		let applied = PageViewportState(
			viewport: .init(width: 390, height: 844, scale: 3, mobile: true),
			input: .native
		)
		let payload = try BrowserMCPServer.payload(.command(.init(
			operationID: Self.operation,
			status: .acceptedLoading,
			targetID: Self.target,
			viewport: applied
		)))
		guard
			case let .object(fields) = payload,
			case let .object(viewport) = fields["viewport"],
			case let .object(size) = viewport["viewport"]
		else {
			Issue.record("No viewport in \(payload)")
			return
		}
		expectNoDifference(viewport["input"], .string("native"))
		expectNoDifference(size["width"], .int(390))
		expectNoDifference(size["height"], .int(844))

		let plain = try BrowserMCPServer.payload(.command(.init(operationID: Self.operation, status: .committed)))
		guard case let .object(plainFields) = plain else {
			Issue.record("Missing command payload")
			return
		}
		#expect(plainFields["viewport"] == nil)
	}

	@Test
	internal func viewportsOutOfRangeOrInTheWrongPlaceAreRefused() {
		let invalid: [[String: Value]] = [
			Self.tabs(.openTab, ["viewport": .object(["width": .int(99), "height": .int(844)])]),
			Self.tabs(.openTab, ["viewport": .object(["width": .int(390), "height": .int(3_841)])]),
			Self.tabs(.openTab, ["viewport": .object(["width": .int(390), "height": .int(844), "scale": .double(4.5)])]),
			Self.tabs(.openTab, ["viewport": .object(["width": .int(390), "height": .int(844), "scale": .double(0.25)])]),
			Self.tabs(.openTab, ["viewport": .object(["width": .int(390)])]),
			Self.tabs(.openTab, ["viewport": .object(["width": .int(390), "height": .int(844), "zoom": .int(2)])]),
			Self.tabs(.openTab, [
				"viewport": .object(["width": .int(390), "height": .int(844), "visibility": .string("shown")]),
			]),
			Self.tabs(.openTab, ["viewport": .object(["width": .string("390"), "height": .int(844)])]),
			Self.tabs(.openTab, ["viewport": .null]),
			Self.tabs(.openTab, ["viewport": Self.phone, "focus": .bool(true)]),
			Self.tabs(.openTab, ["viewport": Self.phone, "route": .bool(true)]),
			Self.tabs(.navigate, ["viewport": Self.phone, "url": .string("https://capturecontext.dev/")]),
			Self.tabs(.setViewport, ["viewport": Self.phone, "focus": .bool(true)]),
			Self.tabs(.setViewport, ["viewport": Self.phone, "url": .string("https://capturecontext.dev/")]),
		]
		for arguments in invalid {
			#expect(throws: AutomationFailure.self, "\(arguments)") { try Self.command(arguments) }
		}
	}

	@Test
	internal func setViewportIsATabMutation() {
		expectNoDifference(AutomationCommand.Action.setViewport.riskTier, .mutate)
		expectNoDifference(AutomationCommand.Action.setViewport.capability, .organize)
		expectNoDifference(AutomationCommand.Action.setViewport.targetKind, .tab)
		#expect(AutomationTools.CommandTool.tabs.actions.contains(.setViewport))
	}

	@Test
	internal func browserTabsListsTheViewportAndCaptureThePageRegion() throws {
		let definitions = Dictionary(uniqueKeysWithValues: AutomationTools.definitions.map { ($0.name, $0) })
		let tabs = String(decoding: try JSONEncoder().encode(definitions["browser_tabs"]?.inputSchema), as: UTF8.self)
		#expect(tabs.contains("\"viewport\""))
		#expect(tabs.contains("setViewport"))
		let capture = String(
			decoding: try JSONEncoder().encode(definitions["browser_capture"]?.inputSchema),
			as: UTF8.self
		)
		#expect(capture.contains("\"pageRegion\""))
	}

	private static func capture(_ extra: [String: Value]) -> [String: Value] {
		var arguments: [String: Value] = [
			"targetID": .string(target.uuidString),
			"expectedRevision": .string(revision),
			"mode": .string("region"),
		]
		arguments.merge(extra) { $1 }
		return arguments
	}

	@Test
	internal func captureTakesARegionOfTheDocumentBelowTheFold() throws {
		let below: Value = .object(["x": .int(0), "y": .int(1_600), "width": .int(390), "height": .int(400)])
		expectNoDifference(
			try AutomationTools.operation(name: "browser_capture", arguments: Self.capture(["pageRegion": below])),
			.capture(.init(
				targetID: Self.target,
				expectedRevision: Self.revision,
				mode: .region,
				pageRegion: .init(x: 0, y: 1_600, width: 390, height: 400)
			))
		)

		let region: Value = .object(["x": .int(0), "y": .int(0), "width": .int(10), "height": .int(10)])
		let invalid: [[String: Value]] = [
			Self.capture(["pageRegion": below, "region": region]),
			Self.capture(["pageRegion": below, "mode": .string("viewport")]),
			Self.capture(["pageRegion": .object(["x": .int(0), "y": .int(0), "width": .int(8_193), "height": .int(10)])]),
			Self.capture(["pageRegion": .object(["x": .int(0), "y": .int(999_999), "width": .int(10), "height": .int(10)])]),
			Self.capture(["pageRegion": .object(["x": .int(-1), "y": .int(0), "width": .int(10), "height": .int(10)])]),
			Self.capture(["pageRegion": .object(["x": .int(0), "y": .int(0), "width": .int(0), "height": .int(10)])]),
			Self.capture(["pageRegion": .object(["x": .int(0), "y": .int(0), "width": .int(10)])]),
		]
		for arguments in invalid {
			#expect(throws: AutomationFailure.invalidRequest, "\(arguments)") {
				try AutomationTools.operation(name: "browser_capture", arguments: arguments)
			}
		}
	}

	@Test
	internal func theViewportTravelsInResultsAndInventory() throws {
		let state = PageViewportState(viewport: .init(width: 390, height: 844, scale: 3), input: .script)
		let result = AutomationCommandResult(operationID: Self.operation, status: .committed, viewport: state)
		expectNoDifference(
			try JSONDecoder().decode(AutomationCommandResult.self, from: JSONEncoder().encode(result)),
			result
		)

		var item = AutomationInventoryItem(
			id: Self.target,
			kind: .tab,
			title: "Phone",
			profileID: Self.operation,
			revision: Self.revision
		)
		item.viewport = state
		let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
		#expect(json.contains("\"input\":\"script\""))
		expectNoDifference(try JSONDecoder().decode(AutomationInventoryItem.self, from: Data(json.utf8)), item)
	}

	@Test
	internal func refusedViewportsMapToAgentFailures() {
		expectNoDifference(PageViewportFailure.invalidViewport.automationFailure, .invalidRequest)
		expectNoDifference(PageViewportFailure.pageIsShown.automationFailure, .notInteractable)
		expectNoDifference(PageViewportFailure.limitReached.automationFailure, .limitExceeded)
		expectNoDifference(PageViewportFailure.devToolsOpen.automationFailure, .busy)
		expectNoDifference(PageViewportFailure.notLoaded.automationFailure, .notLoaded)
		expectNoDifference(PageViewportFailure.unavailable.automationFailure, .unsupported)
	}
}
