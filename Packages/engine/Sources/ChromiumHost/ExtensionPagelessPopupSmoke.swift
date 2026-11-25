import AppKit
import ChromiumEngine

/// DEV-1371: an extension's action popup opens with no page under it. The owned fixture's popup
/// proves it: the profile it's installed in lists it and one without it doesn't; it opens centred
/// with no anchor and under the point with one, in the app's window and a child of no window,
/// with the keyboard; asking again brings the open one forward; Escape closes it. A private
/// profile lists nothing and opens nothing.
@MainActor
internal enum ExtensionPagelessPopupSmoke {
	internal static func run(
		runtime: ChromiumRuntime,
		profileID: UUID,
		otherProfileID: UUID,
		privateProfileID: UUID?,
		extensionID: String
	) async throws {
		guard runtime.supportsPagelessExtensionPopups
		else { throw Failure.check("engine can't open a popup with no page") }

		// Listed for its own profile only.
		guard runtime.extensionPopupsWithoutPage(in: profileID).contains(where: { $0.id == extensionID })
		else { throw Failure.check("fixture not listed for its profile") }
		guard !runtime.extensionPopupsWithoutPage(in: otherProfileID).contains(where: { $0.id == extensionID })
		else { throw Failure.check("fixture listed for a profile without it") }

		if let privateProfileID {
			guard runtime.extensionPopupsWithoutPage(in: privateProfileID).isEmpty
			else { throw Failure.check("a private profile listed extensions") }
			do {
				try runtime.openExtensionPopupWithoutPage(extensionID, in: privateProfileID, placement: .centered)
				throw Failure.check("a private profile opened a popup")
			} catch let error as ChromiumExtensionActionFailure where error == .unavailable {}
		}

		var made: [NSWindow] = []
		guard runtime.setExtensionPopupWindows(.init(
			closing: .staysOpen,
			makeWindow: { view, title, _, size in
				let window = NSPanel(
					contentRect: .init(origin: .zero, size: size),
					styleMask: [.titled, .closable, .utilityWindow],
					backing: .buffered,
					defer: false
				)
				window.title = title
				window.contentView = view
				made.append(window)
				return window
			},
			resizeWindow: { window, size in
				let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
				window.setContentSize(size)
				window.setFrameTopLeftPoint(topLeft)
			}
		))
		else { throw Failure.check("presenter refused") }

		defer { runtime.setExtensionPopupWindows(nil) }

		// Centred, with no anchor: in the app's window, a child of none, with the keyboard.
		try runtime.openExtensionPopupWithoutPage(extensionID, in: profileID, placement: .centered)
		let centred = try await popup(extensionID)
		guard made.count == 1, centred === made.last, centred.parent == nil
		else { throw Failure.check("popup not in the app's window made=\(made.count) parent=\(centred.parent != nil)") }
		if let screen = centred.screen?.visibleFrame {
			guard abs(centred.frame.midX - screen.midX) < 2
			else { throw Failure.check("popup not centred frame=\(centred.frame) screen=\(screen)") }
		}
		try await wait("popup key") { centred.isKeyWindow }

		// Asked for again, the open one comes forward; no second window.
		try runtime.openExtensionPopupWithoutPage(extensionID, in: profileID, placement: .centered)
		guard made.count == 1
		else { throw Failure.check("reopening made another window") }

		// Escape the page doesn't take closes it.
		try press(keyCode: 53, characters: "\u{1B}", in: centred)
		try await wait("closed by Escape") { !ExtensionActionSmoke.popupVisible(extensionID: extensionID) }

		// Anchored: it hangs from the point.
		let screen = NSScreen.main?.visibleFrame ?? .init(x: 0, y: 0, width: 1440, height: 900)
		let point = CGPoint(x: screen.midX - 200, y: screen.maxY - 80)
		try runtime.openExtensionPopupWithoutPage(extensionID, in: profileID, placement: .anchored(point))
		let anchored = try await popup(extensionID)
		guard anchored.frame.insetBy(dx: -48, dy: -48).contains(point), anchored.parent == nil
		else { throw Failure.check("popup not at the anchor \(point) frame=\(anchored.frame)") }

		anchored.performClose(nil)
		try await wait("closed by Close") { !ExtensionActionSmoke.popupVisible(extensionID: extensionID) }
	}

	private static func popup(_ extensionID: String) async throws -> NSWindow {
		try await wait("popup") { ExtensionActionSmoke.popupWindow(extensionID: extensionID) != nil }
		guard let window = ExtensionActionSmoke.popupWindow(extensionID: extensionID)
		else { throw Failure.check("popup window") }

		return window
	}

	private static func press(
		keyCode: UInt16,
		characters: String,
		in window: NSWindow
	) throws {
		let timestamp = ProcessInfo.processInfo.systemUptime
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			guard
				let event = NSEvent.keyEvent(
					with: type,
					location: .zero,
					modifierFlags: [],
					timestamp: type == .keyDown ? timestamp : timestamp + 0.001,
					windowNumber: window.windowNumber,
					context: nil,
					characters: characters,
					charactersIgnoringModifiers: characters,
					isARepeat: false,
					keyCode: keyCode
				)
			else { throw Failure.check("key event") }

			window.sendEvent(event)
		}
	}

	private static func wait(
		_ step: String,
		_ ready: () -> Bool
	) async throws {
		for _ in 0..<200 {
			try Task.checkCancellation()

			if ready() { return }
			try await Task.sleep(for: .milliseconds(50))
		}

		throw Failure.check("timed out: \(step)")
	}

	private enum Failure: Error {
		case check(String)
	}
}
