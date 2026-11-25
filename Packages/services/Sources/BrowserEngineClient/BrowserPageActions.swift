import Foundation

/// ABI48 (DEV-819). The kind of document a tab shows.
public enum BrowserDocumentType: Equatable, Sendable {
	case web

	/// Chromium's PDF viewer shows it, also while it's still loading.
	case pdf
}

/// ABI48 (DEV-828). How running an extension's toolbar action went.
public enum BrowserExtensionActionRun: Equatable, Sendable {
	/// Its popup is opening.
	case popup

	/// It has no popup; the extension got the click.
	case clicked
}

/// ABI48 (DEV-828). Why an extension's action didn't run.
public enum BrowserExtensionActionFailure: Error, Equatable, Sendable {
	/// The tab can't run actions now: private, hidden, between documents, or an older engine.
	case unavailable

	/// No enabled extension with that ID and a visible action on the page.
	case invalid

	/// Chromium wouldn't run it here: the page needs a reload first, or it opens a side panel.
	case refused
}

/// Where an extension's popup opened with no tab goes (DEV-1371).
public enum BrowserExtensionPopupPlacement: Equatable, Sendable {
	/// Hung by the middle of its top edge from a point in AppKit screen coordinates, inside that
	/// screen: under the window or launcher it was opened from.
	case anchored(CGPoint)

	/// Centred on the key window's screen, when nothing anchors it.
	case centered
}

/// An extension whose popup opens with no tab (DEV-1371): its ID and name.
public struct BrowserExtensionPopupItem: Equatable, Sendable, Identifiable {
	public var id: String
	public var name: String

	public init(id: String, name: String) {
		self.id = id
		self.name = name
	}
}
