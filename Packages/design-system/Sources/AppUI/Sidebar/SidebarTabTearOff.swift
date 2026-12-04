import AppKit
import SwiftUI

/// A sidebar tab dragged out of its window. Without a tracker, one dropped outside every Arx
/// window, where nothing took it, moves into Little Arx at the drop point (DEV-793). With one
/// (`sidebarTabTearOff`), the app follows the drag itself: a window forms under the pointer
/// outside Arx's windows and opens there on drop, and a drop on Little Arx moves the tab into it.
public enum SidebarTabTearOff {
	/// Whether a drag that ended with `operation` was dropped where nothing took it: not accepted,
	/// and not cancelled with Escape. Both end with `.cancel`, so `cancelledByKey` tells them apart.
	public static func isUnclaimed(
		operation: DropOperation,
		cancelledByKey: Bool = false
	) -> Bool {
		guard !cancelledByKey else { return false }

		switch operation {
		case .cancel, .forbidden: return true
		default: return false
		}
	}

	/// The pointer, if the drag that just ended was dropped where nothing took it.
	@MainActor
	internal static func droppedUnclaimed(_ operation: DropOperation) -> CGPoint? {
		isUnclaimed(operation: operation, cancelledByKey: dragCancelledByKey) ? NSEvent.mouseLocation : nil
	}

	/// Tells the tracker, or without one the window, how a single tab's drag goes. `isMovable` is
	/// whether the tab may leave its window: an open tab, not a pinned one.
	@MainActor
	internal static func report(
		_ phase: DragSession.Phase,
		tab id: UUID,
		isMovable: Bool,
		tracking: SidebarTabTearOffTracking?,
		windowDrop: (@MainActor (UUID, CGPoint) -> Void)?
	) {
		guard isMovable else { return }

		switch phase {
		case .initial:
			tracking?.began(id)

		case .active:
			break

		case let .ended(operation):
			if let tracking {
				tracking.ended(id, droppedUnclaimed(operation))
			} else if let point = droppedOutside(operation) {
				windowDrop?(id, point)
			}

		default:
			tracking?.ended(id, nil)
		}
	}

	/// Whether a drag that ended with `operation` at `point` landed outside every window in
	/// `windowFrames`. Both are in screen coordinates. A drop something accepted never tears off,
	/// and neither does a drag the user cancelled with Escape: both end with `.cancel`, so
	/// `cancelledByKey` tells them apart.
	public static func isOutside(
		point: CGPoint,
		operation: DropOperation,
		cancelledByKey: Bool = false,
		windowFrames: [CGRect]
	) -> Bool {
		guard !cancelledByKey else { return false }

		switch operation {
		case .cancel, .forbidden:
			return !windowFrames.contains { $0.contains(point) }

		default:
			return false
		}
	}

	/// Checks a drag that just ended against the app's visible windows, at the pointer.
	@MainActor
	internal static func droppedOutside(_ operation: DropOperation) -> CGPoint? {
		let point = NSEvent.mouseLocation
		let frames = NSApp.windows
			.filter { $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace }
			.map(\.frame)
		return isOutside(
			point: point,
			operation: operation,
			cancelledByKey: dragCancelledByKey,
			windowFrames: frames
		) ? point : nil
	}

	/// Escape ends a drag with the same `.cancel` as a drop nothing took. The drag ended on Escape
	/// when the event that ended it was Escape, or Escape is still held down.
	@MainActor
	internal static var dragCancelledByKey: Bool {
		let escape: UInt16 = 53
		if
			let event = NSApp.currentEvent,
			[.keyDown, .keyUp].contains(event.type),
			event.keyCode == escape
		{ return true }

		return CGEventSource.keyState(.combinedSessionState, key: escape)
	}
}

/// Follows a single open tab's drag out of the sidebar, for the window that forms under the
/// pointer. `began` comes once a drag starts; `ended` once it's over, with the pointer when the
/// tab was dropped where nothing took it, or nil when something took it or Escape cancelled it.
public struct SidebarTabTearOffTracking: Sendable {
	public var began: @MainActor @Sendable (UUID) -> Void
	public var ended: @MainActor @Sendable (UUID, CGPoint?) -> Void

	public init(
		began: @escaping @MainActor @Sendable (UUID) -> Void,
		ended: @escaping @MainActor @Sendable (UUID, CGPoint?) -> Void
	) {
		self.began = began
		self.ended = ended
	}
}

extension EnvironmentValues {
	/// The app's tear-off tracker. When there's one, a tab dropped outside every window goes to
	/// it instead of `sidebarTabDroppedOutside`.
	@Entry
	public var sidebarTabTearOff: SidebarTabTearOffTracking? = nil
}

private enum SidebarTabDroppedOutsideKey: EnvironmentKey {
	internal static var defaultValue: (@MainActor (UUID, CGPoint) -> Void)? { nil }
}

extension EnvironmentValues {
	/// A single unpinned tab dropped outside every Arx window, with the drop point in screen
	/// coordinates (DEV-793).
	public var sidebarTabDroppedOutside: (@MainActor (UUID, CGPoint) -> Void)? {
		get { self[SidebarTabDroppedOutsideKey.self] }
		set { self[SidebarTabDroppedOutsideKey.self] = newValue }
	}
}
