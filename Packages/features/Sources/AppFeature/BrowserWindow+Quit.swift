import AppKit
import QuartzCore

extension BrowserWindow {
	/// A decided quit leaves the screen at once (DEV-1359): Arx's own windows are ordered out, the
	/// app hides so the app behind it becomes active, and the Dock icon goes. The engine and its
	/// helpers then shut down unseen. Nothing closes here: closing a window would run its close
	/// questions and the store's window bookkeeping, which the quit has already settled.
	internal func hideForQuit() {
		// A headless run has nothing on screen and no Dock icon to take away.
		guard headless == nil else { return }

		let application: NSApplication = .shared
		for window in application.windows where Self.ordersOutForQuit(window) {
			window.orderOut(nil)
		}

		// Chromium's own windows (DevTools, its video Picture in Picture, extension pop-ups) hide
		// with the app, the way ⌘H hides them, rather than being ordered out under Chromium.
		application.hide(nil)
		application.setActivationPolicy(.accessory)

		// The window server shows the change before the main thread starts closing pages.
		CATransaction.flush()
	}

	/// Arx's own visible windows: Chromium's views windows are left to `NSApplication.hide`.
	private static func ordersOutForQuit(_ window: NSWindow) -> Bool {
		guard window.isVisible else { return false }
		guard let chromiumWindow = NSClassFromString("NativeWidgetMacNSWindow") else { return true }

		return !window.isKind(of: chromiumWindow)
	}
}
