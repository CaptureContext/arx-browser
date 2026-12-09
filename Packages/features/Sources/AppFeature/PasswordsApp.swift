import AppKit

/// Apple's Passwords app, which the Apple Passwords experiment pairs with (DEV-1487): its icon for
/// the pairing sheet and the autofill list, and opening it. Found at run time by its bundle
/// identifier; nothing of Apple's is in the repository.
internal enum PasswordsApp {
	internal static let bundleID = "com.apple.Passwords"

	@MainActor
	internal static func url(workspace: NSWorkspace = .shared) -> URL? {
		workspace.urlForApplication(withBundleIdentifier: bundleID)
	}

	/// Its icon, as macOS draws it for the installed app; nil when it can't be found.
	@MainActor
	internal static func icon(workspace: NSWorkspace = .shared) -> NSImage? {
		url(workspace: workspace).map { workspace.icon(forFile: $0.path) }
	}

	/// Opens it; false when it can't be found.
	@MainActor
	@discardableResult
	internal static func open(workspace: NSWorkspace = .shared) -> Bool {
		guard let url = url(workspace: workspace) else { return false }

		workspace.openApplication(at: url, configuration: .init())
		return true
	}
}
