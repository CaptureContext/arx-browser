import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Synchronization
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-1561: a large page read with the largest window, as GitHub's pull request pages are.
/// The renderer fails a whole window that runs over a budget, so reads shrink the window
/// and page on instead of failing.
internal struct AutomationPageWindowTests {
	/// A page of `rows` rows: a focusable row with a link and its words and a field with its value.
	private static func large(rows: Int = 1_500) -> AutomationInspectionResult {
		var result = AutomationInspectionTests.result()
		var nodes: [PageInspectionNode] = [.init(index: 0, role: "rootWebArea")]
		func add(_ node: PageInspectionNode) -> Int {
			var node = node
			node.index = nodes.count
			nodes.append(node)
			return node.index
		}
		let list = add(.init(index: 0, parent: 0, role: "list"))
		for row in 0..<rows {
			let item = add(.init(index: 0, parent: list, role: "listItem", reference: "item-\(row)"))
			let link = add(.init(index: 0, parent: item, role: "link", reference: "link-\(row)"))
			_ = add(.init(index: 0, parent: link, role: "staticText", text: "Comment \(row) on a long pull request"))
			_ = add(.init(
				index: 0,
				parent: item,
				role: "textField",
				name: "Reply \(row)",
				reference: "field-\(row)",
				value: "Draft reply \(row) with some words"
			))
		}
		result.snapshot.nodes = nodes
		result.snapshot.totalNodes = nodes.count
		return result
	}

	/// Chromium's inspector as it budgets a window: 1 KiB up front, 256 output bytes for every
	/// node and its text's JSON on top, the request's text budget and 256 references.
	private struct Renderer {
		var document: AutomationInspectionResult
		var outputBytes: Int
		let calls: Locked<[Int]> = .init([])

		func window(_ request: AutomationInspectionRequest) -> Result<AutomationInspectionResult, AutomationFailure> {
			calls.value.withLock { $0.append(request.maximumNodes) }
			let nodes = document.snapshot.nodes.dropFirst(request.windowStart).prefix(request.maximumNodes)
			var output = 1_024
			var text = 0
			var references = 0
			for node in nodes {
				output += 256
				for value in [node.name, node.text, request.includesFormValues ? node.value : nil].compactMap({ $0 }) {
					text += value.utf8.count
					output += value.utf8.count + 2
				}
				if node.reference != nil { references += 1 }
			}
			guard output <= outputBytes, text <= request.maximumTextBytes, references <= 256
			else { return .failure(.limitExceeded) }

			var result = document.window(request)
			if !request.includesFormValues {
				for index in result.snapshot.nodes.indices { result.snapshot.nodes[index].value = nil }
			}
			do {
				try result.validate()
			} catch {
				return .failure(error as? AutomationFailure ?? .invalidRequest)
			}
			return .success(result)
		}
	}

	private static func request(formValues: Bool = true) -> AutomationInspectionRequest {
		var request = AutomationInspectionTests.result().request
		request.maximumNodes = 512
		request.maximumTextBytes = 65_536
		request.includesFormValues = formValues
		return request
	}

	/// The output budget the app gave the renderer before DEV-1561: 444 nodes at most.
	@Test(arguments: [114_688, 196_608])
	internal func theLargestWindowReturnsAPageAndTheCursorReadsTheRest(outputBytes: Int) async throws {
		let renderer = Renderer(document: Self.large(), outputBytes: outputBytes)
		#expect(renderer.window(Self.request()) == .failure(.limitExceeded))

		var request = Self.request()
		var nodes: [PageInspectionNode] = []
		var total = 0
		repeat {
			let result = try await AutomationCalls.fittingWindow(request) { renderer.window($0) }.get()
			#expect(!result.snapshot.nodes.isEmpty)
			#expect(result.snapshot.windowStart == request.windowStart)
			nodes += result.snapshot.nodes
			total = result.snapshot.totalNodes
			request.windowStart += result.snapshot.nodes.count
		} while request.windowStart < total
		expectNoDifference(nodes.map(\.index), Array(0..<renderer.document.snapshot.nodes.count))
		expectNoDifference(nodes.last?.value, "Draft reply 1499 with some words")
	}

	@Test
	internal func aWholeDocumentReadKeepsTheWindowThatFitAndFindsWithFormValues() async throws {
		let renderer = Renderer(document: Self.large(), outputBytes: 196_608)
		let joined = try await AutomationCalls.wholeDocument(Self.request()) { renderer.window($0) }.get()
		expectNoDifference(joined.snapshot.nodes.count, renderer.document.snapshot.nodes.count)
		expectNoDifference(joined.snapshot.windowStart, 0)

		// A window shrinks once and the rest of the document reads at that size.
		let calls = renderer.calls.value.withLock { $0 }
		expectNoDifference(calls.prefix(2), [512, 256])
		#expect(calls.dropFirst(2).allSatisfy { $0 == 256 })

		let matches = AutomationReadableText.find("comment 1499", in: joined.snapshot.nodes)
		expectNoDifference(matches.map(\.reference), ["link-1499"])
	}

	@Test
	internal func aWindowThatFitsNowhereFailsWithAFixThatNamesWhatToUse() async throws {
		var document = Self.large(rows: 4)
		document.snapshot.nodes[0].name = String(repeating: "a", count: 4_096)
		let renderer = Renderer(document: document, outputBytes: 1_024 + 4_096)
		let failure = await AutomationCalls.fittingWindow(Self.request()) { renderer.window($0) }
		#expect(failure == .failure(.limitExceeded))
		expectNoDifference(
			renderer.calls.value.withLock { $0 },
			[512, 256, 128, 64, 32, 16, AutomationCalls.minimumWindowNodes]
		)

		for kind in [AutomationPageCursor.Kind.inspect, .read, .find] {
			let response = try AutomationCalls.readFailure(.limitExceeded, kind: kind)
			expectNoDifference(response.isError, true)
			guard
				case let .object(envelope)? = response.structuredContent,
				case let .object(result)? = envelope["result"],
				case let .string(fix)? = result["fix"]
			else {
				Issue.record("Missing the failure's fix")
				continue
			}
			expectNoDifference(result["code"], .string("limitExceeded"))
			#expect(fix.contains(kind == .inspect ? "Don't retry with a lower limit" : "limit 100"))
		}
	}

	@Test
	internal func otherFailuresAreNotRetried() async throws {
		let calls = Locked<Int>(0)
		let result = await AutomationCalls.fittingWindow(Self.request()) { _ in
			calls.value.withLock { $0 += 1 }
			return .failure(.staleTarget)
		}
		#expect(result == .failure(.staleTarget))
		expectNoDifference(calls.value.withLock { $0 }, 1)
	}
}

private final class Locked<Value: Sendable>: Sendable {
	internal let value: Mutex<Value>

	internal init(_ value: Value) {
		self.value = .init(value)
	}
}
