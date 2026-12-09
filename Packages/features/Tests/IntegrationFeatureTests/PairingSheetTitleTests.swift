#if APPLE_PASSWORDS_EXPERIMENT
@testable import AppFeature
import AppKit
import Foundation
import Testing

/// The pairing sheet's title stays on one line beside the Passwords app's icon in every language
/// (Max, DEV-1487). A translation that grows past the column fails here instead of wrapping
/// silently.
@MainActor
@Suite
internal struct PairingSheetTitleTests {
	private static let catalog: URL = URL(fileURLWithPath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../design-system/Sources/AppUI/Resources/AppUI.xcstrings")
		.standardized

	@Test
	internal func everyLanguagesTitleFitsOneLine() throws {
		let data = try Data(contentsOf: Self.catalog)
		let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		let strings = try #require(root["strings"] as? [String: Any])
		let entry = try #require(strings["autofill.applePasswordsCodeTitle"] as? [String: Any])
		let localizations = try #require(entry["localizations"] as? [String: [String: Any]])
		#expect(localizations.count >= 9)
		for (language, localization) in localizations {
			let unit = try #require(localization["stringUnit"] as? [String: Any])
			let title = try #require(unit["value"] as? String)
			let width = (title as NSString).size(withAttributes: [.font: PairingSheetView.titleFont]).width
			#expect(width <= PairingSheetView.titleWidth, "\(language): “\(title)” is \(width) pt wide")
		}
	}

	@Test
	internal func theTitleColumnIsTheFramesOne() {
		// Max's frames: a 327 pt card, 24 pt padding, a 56 pt icon and 10 pt to the text.
		#expect(PairingSheetView.titleWidth == 213)
	}

	@Test
	internal func theIconIsThePasswordsApps() {
		#expect(PairingSheetView.passwordsBundleID == "com.apple.Passwords")
	}
}
#endif
