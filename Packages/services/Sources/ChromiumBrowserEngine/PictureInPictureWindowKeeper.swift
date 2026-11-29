import AppKit
import Foundation

/// Keeps Media PiP's window on `PictureInPictureWindow.collectionBehavior` (DEV-1427).
///
/// Chromium owns the window and sets its behaviour on several paths of its own: when it sets
/// the level, when it shows the window on every OS workspace, and when it moves it to a
/// full-screen one and restores what it had a turn later. So the rule is applied again
/// whenever the window comes on screen, and whenever the person moves: another OS workspace,
/// or another app or stage coming forward. Nothing here orders the window or takes focus.
@MainActor
public final class PictureInPictureWindowKeeper {
	private let isPictureInPictureWindow: @MainActor (NSWindow) -> Bool
	private let windows: @MainActor () -> [NSWindow]
	private let center: NotificationCenter
	private let workspaceCenter: NotificationCenter
	private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

	/// - Parameters:
	///   - isPictureInPictureWindow: Which windows are Media PiP's.
	///   - windows: The app's windows, read when the person moves.
	///   - center: Where AppKit posts window and application notifications.
	///   - workspaceCenter: Where `NSWorkspace` posts the change of OS workspace.
	public init(
		isPictureInPictureWindow: @escaping @MainActor (NSWindow) -> Bool = PictureInPictureWindow.isPictureInPictureWindow,
		windows: @escaping @MainActor () -> [NSWindow] = { NSApplication.shared.windows },
		center: NotificationCenter = .default,
		workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
	) {
		self.isPictureInPictureWindow = isPictureInPictureWindow
		self.windows = windows
		self.center = center
		self.workspaceCenter = workspaceCenter

		// The window coming on screen, on any OS workspace.
		observe(NSWindow.didChangeOcclusionStateNotification, in: center) { keeper, notification in
			guard let window = notification.object as? NSWindow else { return }
			keeper.settle(window)
		}

		// The person moving: Stage Manager brings another stage forward by activating its app.
		observe(NSWorkspace.activeSpaceDidChangeNotification, in: workspaceCenter) { keeper, _ in
			keeper.settleAll()
		}
		observe(NSApplication.didResignActiveNotification, in: center) { keeper, _ in
			keeper.settleAll()
		}
		observe(NSApplication.didBecomeActiveNotification, in: center) { keeper, _ in
			keeper.settleAll()
		}
	}

	isolated deinit {
		for observer in observers {
			observer.center.removeObserver(observer.token)
		}
	}

	/// Applies the rule to every Media PiP window that is showing.
	public func settleAll() {
		for window in windows() where window.isVisible {
			settle(window)
		}
	}

	private func settle(_ window: NSWindow) {
		guard isPictureInPictureWindow(window) else { return }
		PictureInPictureWindow.settle(window)
	}

	private func observe(
		_ name: Notification.Name,
		in center: NotificationCenter,
		_ handler: @escaping @MainActor (PictureInPictureWindowKeeper, Notification) -> Void
	) {
		let token = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
			// AppKit posts these on the main thread.
			nonisolated(unsafe) let notification = notification
			MainActor.assumeIsolated {
				guard let self else { return }
				handler(self, notification)
			}
		}
		observers.append((center, token))
	}
}
