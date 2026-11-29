import AppKit
import os

/// A press on a floating window's header that turns into a drag moves the window, whatever it
/// started on: the URL bar, a button or the background. Its release then never reaches the
/// control, while a click that doesn't move past `threshold` still works (DEV-1247).
///
/// Little Arx and Page PiP both run their header's mouse events through one of these from
/// `sendEvent(_:)`, so the two windows can't drift apart again. The decisions are plain values,
/// tested on their own; `filter(_:in:)` is the AppKit glue.
///
/// A text field runs a tracking loop of its own once it has a press, which would take the drag
/// away. Where the header lets fields move the window (the launcher bar), a press on a field
/// beside its text is held back instead: past `threshold` it moves the window, and a click hands
/// the field its press and release then, so it still places the caret.
public struct WindowControlDrag: Equatable, Sendable {
	/// How far the mouse travels, in points, before a press becomes a drag.
	public static let threshold: CGFloat = 4

	public enum Decision: Equatable, Sendable {
		/// The window handles the event as usual.
		case deliver

		/// A press held back from a text field until it's known to be a click or a drag: nothing
		/// gets the event yet.
		case hold

		/// A held press ended without moving: the field gets the press, then this release.
		case releaseHeld(HeldPress)

		/// The press became a drag that started at this screen point: the control's press is
		/// cancelled and the window moves.
		case startDrag(from: CGPoint)

		/// Part of a drag the window already moved: nothing gets it.
		case drop
	}

	/// A press held back from a text field, kept as values so it can be sent again.
	public struct HeldPress: Equatable, Sendable {
		/// Where it landed, in the window's coordinates.
		public var location: CGPoint
		public var timestamp: TimeInterval
		public var modifierFlags: UInt
		public var clickCount: Int
		public var eventNumber: Int

		public init(
			location: CGPoint,
			timestamp: TimeInterval = 0,
			modifierFlags: UInt = 0,
			clickCount: Int = 1,
			eventNumber: Int = 0
		) {
			self.location = location
			self.timestamp = timestamp
			self.modifierFlags = modifierFlags
			self.clickCount = clickCount
			self.eventNumber = eventNumber
		}
	}

	private enum Phase: Equatable, Sendable {
		case idle
		case pressed(at: CGPoint)
		case held(at: CGPoint, HeldPress)
		case dragging
	}

	private var phase: Phase = .idle

	public init() {}

	/// Whether a press is being watched or a drag is under way.
	public var isTracking: Bool { phase != .idle }

	/// A press at `point`, in screen coordinates. Only a press on the header is watched; one that
	/// comes with `held` is kept from the window until it's a click or a drag.
	public mutating func mouseDown(
		at point: CGPoint,
		onHeader: Bool,
		holding held: HeldPress? = nil
	) -> Decision {
		guard onHeader else {
			phase = .idle
			return .deliver
		}
		guard let held else {
			phase = .pressed(at: point)
			return .deliver
		}
		phase = .held(at: point, held)
		return .hold
	}

	/// The mouse moved to `point` with the button down.
	public mutating func mouseDragged(to point: CGPoint) -> Decision {
		switch phase {
		case .idle:
			return .deliver

		case let .pressed(start):
			guard hypot(point.x - start.x, point.y - start.y) >= Self.threshold else { return .deliver }
			phase = .dragging
			return .startDrag(from: start)

		case let .held(start, _):
			guard hypot(point.x - start.x, point.y - start.y) >= Self.threshold else { return .hold }
			phase = .dragging
			return .startDrag(from: start)

		case .dragging:
			return .drop
		}
	}

	/// The button came up. After a drag it never reaches the control. A move loop that took the
	/// release leaves the drag to end with the next press.
	public mutating func mouseUp() -> Decision {
		defer { phase = .idle }
		switch phase {
		case .dragging: return .drop
		case let .held(_, press): return .releaseHeld(press)
		case .idle, .pressed: return .deliver
		}
	}
}

extension WindowControlDrag {
	/// Where a press lands in `window`, for `filter(_:in:)`.
	public struct Header: Equatable, Sendable {
		/// How tall the header is, from the top of the content.
		public var height: CGFloat

		/// The window shows no header now (page full screen, the launcher bar).
		public var isHidden: Bool

		/// A press on a text field beside its text moves the window when dragged, as anywhere
		/// else on the header; a press on the text itself still selects it. Off, a field the
		/// person is typing in never moves the window.
		public var dragsFieldsBesideText: Bool

		/// How far in from a resizable window's sides and its top edge presses resize rather than
		/// move it: AppKit's resize band, or the header's own padding where its window resizes
		/// from there itself (Page PiP, DEV-1394).
		public var sideBand: CGFloat
		public var topBand: CGFloat

		public init(
			height: CGFloat,
			isHidden: Bool = false,
			dragsFieldsBesideText: Bool = false,
			sideBand: CGFloat = WindowControlDrag.resizeBand,
			topBand: CGFloat = WindowControlDrag.resizeBand
		) {
			self.height = height
			self.isHidden = isHidden
			self.dragsFieldsBesideText = dragsFieldsBesideText
			self.sideBand = sideBand
			self.topBand = topBand
		}
	}

	/// Runs `event` through the drag. Returns whether the window should handle it as usual.
	///
	/// - Parameters:
	///   - send: Hands an event to the window's own `sendEvent(_:)`, past this filter, to cancel
	///     the control's press.
	///   - move: Moves the window for a drag that started at the screen point, returning once the
	///     button is up, as `follow(_:from:)` does.
	@MainActor
	public mutating func filter(
		_ event: NSEvent,
		in window: NSWindow,
		header: Header,
		send: (NSEvent) -> Void,
		move: (NSEvent, CGPoint) -> Void
	) -> Bool {
		switch event.type {
		case .leftMouseDown:
			let point = window.convertPoint(toScreen: event.locationInWindow)
			let place = place(of: event, in: window, header: header)

			// DEV-1348: where a press on the launcher bar landed, for a person reproducing a drag
			// that didn't happen. The view's class only.
			if header.dragsFieldsBesideText {
				let hit = window.contentView.flatMap { $0.hitTest($0.convert(event.locationInWindow, from: nil)) }
				dragLog.notice("Launcher press on \(hit.map { String(describing: type(of: $0)) } ?? "nothing", privacy: .public): \(String(describing: place), privacy: .public)")
			}
			switch place {
			case .off:
				return mouseDown(at: point, onHeader: false) == .deliver

			case .header:
				return mouseDown(at: point, onHeader: true) == .deliver

			case .fieldBesideText:
				let held = HeldPress(
					location: event.locationInWindow,
					timestamp: event.timestamp,
					modifierFlags: event.modifierFlags.rawValue,
					clickCount: event.clickCount,
					eventNumber: event.eventNumber
				)
				return mouseDown(at: point, onHeader: true, holding: held) == .deliver
			}

		case .leftMouseDragged:
			switch mouseDragged(to: NSEvent.mouseLocation) {
			case .deliver:
				return true

			case let .startDrag(start):
				if header.dragsFieldsBesideText { dragLog.notice("Launcher drag started") }

				// The control sees its press end outside itself, so it doesn't act.
				if let cancel = Self.cancellation(of: event, in: window) { send(cancel) }

				// The move loop takes the release; one that ends without it leaves it to be dropped.
				move(event, start)
				return false

			case .drop, .hold, .releaseHeld:
				return false
			}

		case .leftMouseUp:
			switch mouseUp() {
			case let .releaseHeld(press):
				// The field's own tracking loop reads the release from the queue, so it goes back
				// there before the field gets its press.
				guard let down = Self.press(press, in: window) else { return true }
				NSApp.postEvent(event, atStart: true)
				send(down)
				return false

			case .deliver:
				return true

			case .hold, .startDrag, .drop:
				return false
			}

		default:
			return true
		}
	}

	/// Moves `window` 1:1 with the mouse from `start`, a screen point, until the button is up:
	/// Little Arx's move once a press on its header became a drag.
	@MainActor
	public static func follow(
		_ window: NSWindow,
		from start: CGPoint
	) {
		let origin = window.frame.origin
		func move() {
			let mouse = NSEvent.mouseLocation
			window.setFrameOrigin(.init(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y))
		}

		// The mouse has already left the press's point: the window catches up first.
		move()
		while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
			move()
			if next.type == .leftMouseUp { return }
		}
	}

	/// Where a press lands, for `filter(_:in:header:send:move:)`.
	private enum Place {
		/// Off the header, or on text a drag selects: the window handles it as usual.
		case off

		/// On the header: a drag moves the window.
		case header

		/// On a text field beside its text: held back until it's a click or a drag.
		case fieldBesideText
	}

	/// On the header and not in text being edited, where a drag selects text instead. With
	/// `dragsFieldsBesideText`, a press on a field away from its text is the header's too.
	@MainActor
	private func place(
		of event: NSEvent,
		in window: NSWindow,
		header: Header
	) -> Place {
		guard
			!header.isHidden,
			!window.styleMask.contains(.fullScreen),
			let content = window.contentView
		else { return .off }

		let point = content.convert(event.locationInWindow, from: nil)
		let fromTop = content.isFlipped ? point.y : content.bounds.height - point.y
		guard
			Self.isOnHeader(
				fromTop: fromTop,
				x: point.x,
				width: content.bounds.width,
				headerHeight: header.height,
				isResizable: window.styleMask.contains(.resizable),
				sideBand: header.sideBand,
				topBand: header.topBand
			)
		else { return .off }

		let hit = content.hitTest(point)
		guard header.dragsFieldsBesideText else { return hit is NSText ? .off : .header }
		guard let field = Self.textField(from: hit) else { return .header }

		return Self.isOnText(field, at: event.locationInWindow) ? .off : .fieldBesideText
	}

	/// How far in from a resizable window's sides and top edge a press is AppKit's, or the
	/// window's own, to resize with (DEV-1394): the resize cursor shows there.
	public static let resizeBand: CGFloat = 5

	/// Whether a press `fromTop` points below the content's top and `x` points from its left edge,
	/// in content `width` wide, is on a header `headerHeight` tall. A press outside the content
	/// (a borderless window's resize margin) or in a resizable window's resize band never is, so
	/// a drag from there resizes rather than moving the window (DEV-1394).
	public static func isOnHeader(
		fromTop: CGFloat,
		x: CGFloat,
		width: CGFloat,
		headerHeight: CGFloat,
		isResizable: Bool,
		sideBand: CGFloat = resizeBand,
		topBand: CGFloat = resizeBand
	) -> Bool {
		guard
			fromTop >= 0,
			fromTop <= headerHeight,
			x >= 0,
			x <= width
		else { return false }
		guard isResizable else { return true }

		return fromTop >= topBand && x >= sideBand && x <= width - sideBand
	}

	/// The text view or text field `view` belongs to, if it's part of one.
	@MainActor
	private static func textField(from view: NSView?) -> NSView? {
		var current = view
		for _ in 0 ..< 6 {
			guard let view = current else { return nil }
			if view is NSText || view is NSTextField { return view }
			current = view.superview
		}
		return nil
	}

	/// Whether `location`, in window coordinates, is on the field's typed text (with a few points
	/// to spare at each end), where a drag selects. An empty field has none.
	@MainActor
	internal static func isOnText(
		_ field: NSView,
		at location: CGPoint
	) -> Bool {
		let point = field.convert(location, from: nil)
		let spare: CGFloat = 4
		if
			let text = field as? NSTextView,
			let layout = text.layoutManager,
			let container = text.textContainer
		{
			guard !text.string.isEmpty else { return false }

			let used = layout.usedRect(for: container).offsetBy(dx: text.textContainerOrigin.x, dy: 0)
			return point.x >= used.minX - spare && point.x <= used.maxX + spare
		}
		if let text = field as? NSTextField {
			guard !text.stringValue.isEmpty else { return false }

			let title = text.cell?.titleRect(forBounds: text.bounds) ?? text.bounds
			let width = text.attributedStringValue.size().width
			return point.x >= title.minX - spare && point.x <= title.minX + width + spare
		}
		return false
	}

	/// The held press, made again for the window to send once it turned out to be a click.
	@MainActor
	private static func press(
		_ press: HeldPress,
		in window: NSWindow
	) -> NSEvent? {
		NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: press.location,
			modifierFlags: .init(rawValue: press.modifierFlags),
			timestamp: press.timestamp,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: press.eventNumber,
			clickCount: press.clickCount,
			pressure: 1
		)
	}

	/// A mouse up far outside the window, ending the control's press without its action.
	@MainActor
	private static func cancellation(
		of event: NSEvent,
		in window: NSWindow
	) -> NSEvent? {
		NSEvent.mouseEvent(
			with: .leftMouseUp,
			location: .init(x: -100_000, y: -100_000),
			modifierFlags: event.modifierFlags,
			timestamp: event.timestamp,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: event.eventNumber,
			clickCount: 1,
			pressure: 0
		)
	}
}

/// DEV-1348: the launcher bar's drags, in the Swipe log's subsystem.
private let dragLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "Drag")
