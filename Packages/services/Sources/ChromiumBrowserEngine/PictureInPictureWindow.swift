import AppKit
import Foundation

/// Finds Media PiP's window and keeps the behaviour that puts it on every OS workspace, other
/// apps' full-screen ones included (DEV-848, DEV-852, DEV-962), and outside Stage Manager's
/// sets (DEV-1427).
///
/// The engine creates Chromium's video Picture in Picture window: a non-activating panel from
/// creation (macOS decides then whether a window may join another app's full-screen Space,
/// DEV-962), with activation independence, `.canJoinAllSpaces`, `.fullScreenAuxiliary` and
/// `.canJoinAllApplications` before it's first shown, at the floating level. Ordering
/// Chromium's window out again ends Picture in Picture, so Arx never re-orders it.
///
/// Chromium also marks the window `.managed` whenever it sets a level
/// (`NativeWidgetNSWindowBridge::SetWindowLevel`), which is what an ordinary document window
/// has: macOS then files it with Arx's windows, so it can stay behind with them when another
/// stage or OS workspace comes forward. A floating panel is `.transient` by default, as
/// Page PiP's is, and `PictureInPictureWindowKeeper` puts that back. Window flags alone don't
/// show whether the window can join; the media smoke checks that it does, over another app's
/// full-screen window.
public enum PictureInPictureWindow {
	/// The collection behaviour the window keeps while it shows.
	public static let collectionBehavior: NSWindow.CollectionBehavior = [
		.canJoinAllSpaces,
		.transient,
		.fullScreenAuxiliary,
		.canJoinAllApplications,
	]

	/// Behaviours that contradict `collectionBehavior`: AppKit allows one of each group.
	public static let excludedBehavior: NSWindow.CollectionBehavior = [
		.moveToActiveSpace,
		.managed,
		.stationary,
		.primary,
		.auxiliary,
		.fullScreenPrimary,
		.fullScreenNone,
	]

	/// `behavior` with the window's rule applied, keeping what the rule doesn't cover.
	public static func settled(_ behavior: NSWindow.CollectionBehavior) -> NSWindow.CollectionBehavior {
		behavior.subtracting(excludedBehavior).union(collectionBehavior)
	}

	/// Gives `window` the rule's behaviour, without ordering it. Returns whether it changed.
	@MainActor
	@discardableResult
	public static func settle(_ window: NSWindow) -> Bool {
		let behavior = settled(window.collectionBehavior)
		let changes = window.collectionBehavior != behavior || window.hidesOnDeactivate
		if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
		if window.hidesOnDeactivate { window.hidesOnDeactivate = false }
		return changes
	}

	/// Whether `window` is Chromium's video Picture in Picture window: Arx's other windows are
	/// AppKit's own, and Chromium shows no other frameless window at the floating level.
	@MainActor
	public static func isPictureInPictureWindow(_ window: NSWindow) -> Bool {
		NSStringFromClass(type(of: window)) == "NativeWidgetMacFramelessNSWindow"
		&& window.level == .floating
	}

	/// Whether `window` has the behaviour that puts it on every Space and over full-screen apps.
	@MainActor
	public static func joinsEverySpace(_ window: NSWindow) -> Bool {
		window.collectionBehavior.isSuperset(of: collectionBehavior)
		&& window.collectionBehavior.isDisjoint(with: excludedBehavior)
		&& !window.hidesOnDeactivate
	}

	/// The one visible Picture in Picture window, if exactly one is showing.
	@MainActor
	public static func visible() -> NSWindow? {
		let windows = NSApplication.shared.windows.filter { $0.isVisible && isPictureInPictureWindow($0) }
		return windows.count == 1 ? windows.first : nil
	}
}
