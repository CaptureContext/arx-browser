import AppKit

/// The titles of a WebKit page's JavaScript dialog buttons. Services have no string catalog, so
/// the app passes them in from AppUI's (DEV-1291).
public struct WebKitDialogButtons: Equatable, Sendable {
	public var ok: String
	public var cancel: String

	public init(
		ok: String,
		cancel: String
	) {
		self.ok = ok
		self.cancel = cancel
	}

	/// English, for tests and anything that runs before the app sets its own.
	public static let untranslated: Self = .init(ok: "OK", cancel: "Cancel")
}

/// A page's JavaScript dialog as Arx shows it (DEV-1363): `alert`, `confirm` or `prompt`.
public struct WebKitPageDialog: Equatable, Sendable {
	/// What the person chose: the button's index, first one 0, and a prompt's text.
	public struct Answer: Equatable, Sendable {
		public var button: Int
		public var text: String?

		public init(
			button: Int,
			text: String? = nil
		) {
			self.button = button
			self.text = text
		}
	}

	/// The sheet's text field, so the app smoke can find it.
	public static let textFieldIdentifier: NSUserInterfaceItemIdentifier = .init("ArxWebKitPromptField")

	public var message: String

	/// The asking frame's host; empty for a page without one, such as a `data:` page.
	public var host: String
	public var buttons: [String]

	/// A prompt's text field, holding the page's suggested text; nil for alert and confirm.
	public var text: String?

	public init(
		message: String,
		host: String,
		buttons: [String],
		text: String? = nil
	) {
		self.message = message
		self.host = host
		self.buttons = buttons
		self.text = text
	}
}
