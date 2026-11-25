import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1371: the exports that open an extension's popup with no page, and the engine's list of the
/// extensions that can.
@Suite
internal struct ChromiumPagelessExtensionPopupsTests {
	private let onePassword = "aeblfdkhhhdcdjpifhhbdiojplfjncoa"
	private let other = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

	@Test
	internal func theListIsOneExtensionPerLine() {
		let text = "\(onePassword)\t1Password – Password Manager\n\(other)\tOther\n"
		expectList(ChromiumPagelessExtensionPopup.parse(text), [
			.init(id: onePassword, name: "1Password – Password Manager"),
			.init(id: other, name: "Other"),
		])
	}

	/// A line with an invalid ID, no name or a repeated ID is left out; the rest stay in order.
	@Test
	internal func malformedLinesAreLeftOut() {
		let text = [
			"not-an-id\tName",
			"\(onePassword)\t   ",
			"\(onePassword)",
			"\(other)\tOther",
			"\(other)\tOther again",
			"\(onePassword)\t1Password",
		].joined(separator: "\n")
		expectList(ChromiumPagelessExtensionPopup.parse(text), [
			.init(id: other, name: "Other"),
			.init(id: onePassword, name: "1Password"),
		])
		#expect(ChromiumPagelessExtensionPopup.parse("").isEmpty)
	}

	/// The engine exports both outside the ABI table, so the framework must list them.
	@Test
	internal func theExportsAreTheOnesTheEngineListsOutsideTheTable() throws {
		let overlay = try String(contentsOf: Self.root.appending(path: "Scripts/engine/overlay.py"), encoding: .utf8)
		#expect(overlay.contains("\"_\(ChromiumOpenExtensionPopupSymbol)\","))
		#expect(overlay.contains("\"_\(ChromiumCopyExtensionPopupsSymbol)\","))

		let bridge = try String(contentsOf: Self.root.appending(path: "Packages/engine/Native/engine_bridge.mm"), encoding: .utf8)
		#expect(bridge.contains("uint32_t \(ChromiumOpenExtensionPopupSymbol)(const char* profile_key"))
		#expect(bridge.contains("size_t \(ChromiumCopyExtensionPopupsSymbol)(const char* profile_key"))
	}

	/// An engine built before them lacks both; neither opens nor lists anything then.
	@Test
	internal func withoutTheExportsNothingIsListed() {
		#expect(ChromiumOptionalExports().pagelessPopups == nil)
	}

	private func expectList(
		_ actual: [ChromiumPagelessExtensionPopup],
		_ expected: [ChromiumPagelessExtensionPopup],
		sourceLocation: SourceLocation = #_sourceLocation
	) {
		#expect(actual == expected, sourceLocation: sourceLocation)
	}

	private static let root: URL = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
		.deletingLastPathComponent()
}
