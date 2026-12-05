import CoreServices
import Foundation
import UniformTypeIdentifiers

/// The content types Arx declares, such as `dev.capturecontext.arx.sidebar-item`, known to this
/// test process. The app's Info.plist declares them, so only a Mac where an Arx app is registered
/// knows them; on a clean Mac, such as CI's, SwiftUI couldn't instantiate the sidebar's drag type
/// and every drop on the page or the sidebar went nowhere. This registers a stub bundle with the
/// app's own declarations, read from `Containers/macOS/Info.plist`, the first time a hosting test
/// runs on such a Mac, and does nothing where the types are known.
internal enum ArxTypeDeclarations {
	private static let declared: Void = declare()

	internal static func ensure() {
		_ = declared
	}

	private static func declare() {
		let root = URL(filePath: #filePath)
			.deletingLastPathComponent() // IntegrationFeatureTests
			.deletingLastPathComponent() // Tests
			.deletingLastPathComponent() // features
			.deletingLastPathComponent() // Packages
			.deletingLastPathComponent()
		let appInfo = root.appending(path: "Containers/macOS/Info.plist")
		guard
			let data = try? Data(contentsOf: appInfo),
			let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
			let declarations = plist["UTExportedTypeDeclarations"] as? [[String: Any]]
		else {
			return
		}

		let identifiers = declarations.compactMap { $0["UTTypeIdentifier"] as? String }
		guard identifiers.contains(where: { UTType($0) == nil }) else { return }

		let bundle = FileManager.default.temporaryDirectory
			.appending(path: "ArxTestTypes-\(ProcessInfo.processInfo.processIdentifier).app")
		let contents = bundle.appending(path: "Contents")
		let info: [String: Any] = [
			"CFBundleIdentifier": "dev.capturecontext.arx.test-types",
			"CFBundlePackageType": "APPL",
			"UTExportedTypeDeclarations": declarations,
		]
		do {
			try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
			let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
			try infoData.write(to: contents.appending(path: "Info.plist"))
		} catch {
			return
		}
		LSRegisterURL(bundle as CFURL, true)
	}
}
