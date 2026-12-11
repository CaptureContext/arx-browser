import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1518: an AI command's `{selection}` reads the page's selected text through an export outside
/// the ABI table; an engine built before it has none to give.
@MainActor
@Suite(.serialized)
internal struct ChromiumPageSelectionTests {
	// The C function can't capture: it reads what the test set here. The suite runs serially.
	nonisolated(unsafe) fileprivate static var text: String = ""
	nonisolated(unsafe) fileprivate static var pages: [UInt64] = []

	private let copy: ChromiumCopyPageSelectionFunction = { page, buffer, capacity in
		ChromiumPageSelectionTests.pages.append(page)
		let bytes = Array(ChromiumPageSelectionTests.text.utf8)
		if let buffer, capacity > bytes.count {
			for (index, byte) in bytes.enumerated() { buffer[index] = CChar(bitPattern: byte) }
			buffer[bytes.count] = 0
		}
		return bytes.count
	}

	@Test
	internal func theSelectionComesBackTrimmed() {
		Self.text = "  Ein ausgewählter Satz — mit Ümlauten.\n"
		Self.pages = []
		#expect(ChromiumRuntime.copyPageSelection(copy, page: 9) == "Ein ausgewählter Satz — mit Ümlauten.")
		#expect(Self.pages == [9, 9])
	}

	@Test
	internal func noSelectionIsNil() {
		Self.text = ""
		#expect(ChromiumRuntime.copyPageSelection(copy, page: 1) == nil)
		Self.text = " \n\t"
		#expect(ChromiumRuntime.copyPageSelection(copy, page: 1) == nil)
	}

	@Test
	internal func aLongSelectionIsCutOnACharacterBoundary() {
		Self.text = String(repeating: "é", count: ChromiumRuntime.maximumPageSelectionBytes)
		let selection = ChromiumRuntime.copyPageSelection(copy, page: 1)
		#expect(selection.map { $0.utf8.count <= ChromiumRuntime.maximumPageSelectionBytes } == true)
		#expect(selection?.allSatisfy { $0 == "é" } == true)
		#expect(selection?.count == ChromiumRuntime.maximumPageSelectionBytes / 2)
	}

	@Test
	internal func anOlderEngineReadsNoSelection() {
		let runtime = ChromiumRuntime(api: ArxEngineAPI())
		runtime.didBecomeReady()
		#expect(!runtime.supportsPageSelection)
	}
}
