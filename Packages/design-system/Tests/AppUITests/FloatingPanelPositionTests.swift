import AppKit
@testable import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing

/// Where the movable theme panel opens and how it keeps its place (DEV-1286).
internal struct FloatingPanelPositionTests {
	private static let visible: CGRect = .init(x: 0, y: 0, width: 1_440, height: 875)
	private static let size: CGSize = .init(width: 328, height: 420)
	private static let gap: CGFloat = 8

	@Test
	internal func trailingOpensBesideTheAnchorCenteredOnIt() {
		let anchor = CGRect(x: 20, y: 400, width: 220, height: 36)
		let origin = FloatingPanelPosition.origin(of: Self.size, beside: anchor, in: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(origin.x == anchor.maxX + Self.gap)
		#expect(origin.y == anchor.midY - Self.size.height / 2)
	}

	@Test
	internal func trailingFlipsToTheLeadingSideAtTheScreensEdge() {
		let anchor = CGRect(x: 1_200, y: 400, width: 220, height: 36)
		let origin = FloatingPanelPosition.origin(of: Self.size, beside: anchor, in: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(origin.x == anchor.minX - Self.gap - Self.size.width)
	}

	@Test
	internal func rightToLeftOpensOnTheLeftWhereItFits() {
		let anchor = CGRect(x: 1_000, y: 400, width: 220, height: 36)
		let origin = FloatingPanelPosition.origin(
			of: Self.size,
			beside: anchor,
			in: Self.visible,
			placement: .trailing,
			layoutDirection: .rightToLeft,
			gap: Self.gap
		)
		#expect(origin.x == anchor.minX - Self.gap - Self.size.width)
	}

	@Test
	internal func trailingStaysInsideTheVisibleFrame() {
		// Near the bottom of the screen: the panel is pushed up rather than off screen.
		let low = CGRect(x: 20, y: 30, width: 220, height: 36)
		let lowOrigin = FloatingPanelPosition.origin(of: Self.size, beside: low, in: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(lowOrigin.y == Self.visible.minY + Self.gap)

		// Near the top: pushed down below the menu bar's visible frame.
		let high = CGRect(x: 20, y: 840, width: 220, height: 30)
		let highOrigin = FloatingPanelPosition.origin(of: Self.size, beside: high, in: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(highOrigin.y + Self.size.height == Self.visible.maxY - Self.gap)

		// On a second screen to the left, in its own coordinates.
		let second = CGRect(x: -1_920, y: 0, width: 1_920, height: 1_050)
		let anchor = CGRect(x: -1_900, y: 500, width: 220, height: 36)
		let origin = FloatingPanelPosition.origin(of: Self.size, beside: anchor, in: second, placement: .trailing, gap: Self.gap)
		#expect(second.contains(CGRect(origin: origin, size: Self.size)))
	}

	@Test
	internal func verticalKeepsTheFloatingPanelsPlacement() {
		let anchor = CGRect(x: 100, y: 40, width: 28, height: 28)
		let above = FloatingPanelPosition.origin(of: Self.size, beside: anchor, in: Self.visible, placement: .vertical(.top), gap: Self.gap)
		#expect(above.y == anchor.maxY + Self.gap)
		#expect(above.x == Self.visible.minX + Self.gap)

		let tooHigh = CGRect(x: 600, y: 700, width: 28, height: 28)
		let below = FloatingPanelPosition.origin(of: Self.size, beside: tooHigh, in: Self.visible, placement: .vertical(.top), gap: Self.gap)
		#expect(below.y == tooHigh.minY - Self.gap - Self.size.height)
		#expect(below.x == tooHigh.midX - Self.size.width / 2)
	}

	@Test
	internal func aPanelGrowingPastTheScreensBottomRisesToStayInside() {
		var position = FloatingPanelPosition()
		let anchor = CGRect(x: 20, y: 30, width: 220, height: 36)
		_ = position.open(size: Self.size, anchor: anchor, visible: Self.visible, placement: .trailing, gap: Self.gap)

		// Dragged down to the bottom of the screen, then a row is added.
		position.moved(to: .init(origin: .init(x: 600, y: Self.gap), size: Self.size))
		let taller = CGSize(width: Self.size.width, height: Self.size.height + 60)
		let origin = position.resized(to: taller, in: Self.visible, gap: Self.gap)
		#expect(origin?.y == Self.visible.minY + Self.gap)
		#expect(origin?.x == 600)

		// Without a screen (offscreen), the top edge is kept.
		var unplaced = FloatingPanelPosition(frame: .init(origin: .init(x: 0, y: 0), size: Self.size))
		#expect(unplaced.resized(to: taller, in: nil)?.y == -60)
	}

	@Test
	internal func aDraggedPanelKeepsItsPlaceUntilItCloses() {
		let anchor = CGRect(x: 20, y: 400, width: 220, height: 36)
		var position = FloatingPanelPosition()
		let opened = position.open(size: Self.size, anchor: anchor, visible: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(position.frame == CGRect(origin: opened, size: Self.size))

		let dragged = CGRect(origin: .init(x: 900, y: 300), size: Self.size)
		position.moved(to: dragged)
		#expect(position.frame == dragged)

		// The content grows (a section opens): the top edge stays where the drag left it.
		let taller = CGSize(width: Self.size.width, height: Self.size.height + 60)
		let resized = position.resized(to: taller, in: Self.visible, gap: Self.gap)
		#expect(resized == CGPoint(x: dragged.minX, y: dragged.maxY - taller.height))
		#expect(position.frame?.maxY == dragged.maxY)

		// Closing forgets the drag; the next opening starts beside the anchor again.
		position.close()
		#expect(position.frame == nil)
		#expect(position.resized(to: Self.size, in: Self.visible, gap: Self.gap) == nil)
		position.moved(to: dragged)
		#expect(position.frame == nil)
		let reopened = position.open(size: Self.size, anchor: anchor, visible: Self.visible, placement: .trailing, gap: Self.gap)
		#expect(reopened == opened)
	}
}

/// Writes offscreen PNGs of the movable theme panel with its handle (DEV-1286), light and dark,
/// when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct MovableFloatingPanelSnapshotTests {
	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	internal func thePanelWithItsHandle(_ appearance: NSAppearance.Name) throws {
		try SidebarChromeSnapshot.write(
			HStack(alignment: .top, spacing: 24) {
				FloatingPanelChrome(
					isMovable: true,
					content: AnyView(
						SpaceThemeEditor(
							choices: AppearanceOverride().settingThemeColors([.init(hue: 205, intensity: 0.35)], over: .default),
							inherited: .default,
							onCommit: { _ in },
							onClear: {}
						)
						.frame(width: SpaceThemeEditor.width)
						.padding([.horizontal, .bottom], 14)
						.padding(.top, 4)
					)
				)
				FloatingPanelChrome(
					isMovable: true,
					content: AnyView(
						Text(verbatim: "Panel content")
							.frame(width: 200, height: 80)
					)
				)
			}
			.padding(24)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
			size: .init(width: 680, height: 600),
			appearance: appearance,
			name: "movable-floating-panel"
		)
	}
}

/// DEV-1407: a movable panel's handle hands the press to AppKit's own window drag, so moving the
/// panel is the window's frame and nothing else. Here the panel's surface sits in a window far off
/// every screen that moves as a drag moves it, and none of its content is evaluated.
@MainActor
@Suite(.renderTurn, .enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views"))
internal struct MovableFloatingPanelMoveTests {
	@Test
	internal func movingThePanelEvaluatesNoneOfItsContent() {
		let evaluations = Evaluations()
		let host = NSHostingView(rootView: FloatingPanelChrome(
			isMovable: true,
			content: AnyView(
				VStack(spacing: 0) {
					CountedContent(evaluations: evaluations)
					SpaceThemeEditor(
						choices: AppearanceOverride().settingThemeColors([.init(hue: 205, intensity: 0.35)], over: .default),
						inherited: .default,
						onCommit: { _ in },
						onClear: {}
					)
				}
				.frame(width: SpaceThemeEditor.width)
			)
		))
		let size = host.fittingSize
		host.frame = CGRect(origin: .zero, size: size)

		// Never shown: the window only gives the hosting view somewhere to lay out.
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		settle(host)
		#expect(evaluations.count > 0)

		var moves: Int = 0
		let observer = NotificationCenter.default.addObserver(
			forName: NSWindow.didMoveNotification,
			object: window,
			queue: nil
		) { _ in
			MainActor.assumeIsolated { moves += 1 }
		}
		defer { NotificationCenter.default.removeObserver(observer) }

		evaluations.count = 0
		let traced = RenderTrace.recording {
			for step in 1...60 {
				window.setFrameOrigin(.init(x: -10_000 + CGFloat(step) * 4, y: -10_000 - CGFloat(step) * 2))
				host.layoutSubtreeIfNeeded()
				RunLoop.main.run(until: .now.addingTimeInterval(0.005))
			}
			settle(host)
		}
		#expect(moves == 60)
		#expect(evaluations.count == 0)
		#expect(traced.isEmpty, "\(traced)")
	}

	/// DEV-1407: a press on the handle moves the panel in the app's own loop. After every step of
	/// the drag the panel has moved by exactly what the pointer has since the press, none of its
	/// content is evaluated for it, and a press that stays inside the drag threshold moves nothing.
	/// With the press handed to AppKit's window drag, nothing here moves.
	@Test
	internal func aDragOnTheHandleKeepsThePanelUnderThePointer() throws {
		let evaluations = Evaluations()
		let host = NSHostingView(rootView: FloatingPanelChrome(
			isMovable: true,
			content: AnyView(CountedContent(evaluations: evaluations).frame(width: 240, height: 120))
		))
		let size = host.fittingSize
		host.frame = CGRect(origin: .zero, size: size)

		// Never shown: the window only gives the handle somewhere to be pressed.
		let start = CGPoint(x: -10_000, y: -10_000)
		let window = NSWindow(
			contentRect: .init(origin: start, size: size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		settle(host)

		let handle = try #require(Self.dragView(in: host))
		let inWindow = handle.convert(CGPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
		let press = try #require(NSEvent.mouseEvent(
			with: .leftMouseDown,
			location: inWindow,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			eventNumber: 0,
			clickCount: 1,
			pressure: 1
		))
		let pressed = window.convertPoint(toScreen: inWindow)

		// What the pointer has moved by at each step: a wide sweep, back and forth, as in the recording.
		let offsets: [CGVector] = (1...60).map { step in
			.init(dx: CGFloat(step) * 9 - CGFloat(step % 7) * 20, dy: CGFloat(step % 11) * 30 - CGFloat(step) * 4)
		}

		/// Where the panel stood when each next step was asked for, which is after the step before it.
		var origins: [CGPoint] = []
		var steps: [WindowBackgroundDragView.Step] = offsets.map {
			.init(location: .init(x: pressed.x + $0.dx, y: pressed.y + $0.dy), isRelease: false)
		} + [.init(location: pressed, isRelease: true)]
		let appKitQueue = WindowBackgroundDragView.nextStep
		WindowBackgroundDragView.nextStep = { window in
			origins.append(window.frame.origin)
			return steps.isEmpty ? nil : steps.removeFirst()
		}
		defer { WindowBackgroundDragView.nextStep = appKitQueue }

		evaluations.count = 0
		let traced = RenderTrace.recording {
			handle.mouseDown(with: press)
			settle(host)
		}

		#expect(origins.count == offsets.count + 1)
		for (offset, origin) in zip(offsets, origins.dropFirst()) {
			#expect(origin == CGPoint(x: start.x + offset.dx, y: start.y + offset.dy))
		}
		#expect(evaluations.count == 0)
		#expect(traced.isEmpty, "\(traced)")

		// A press that stays inside the threshold is a click: the panel keeps its place.
		let resting = window.frame.origin
		let nudge = WindowControlDrag.threshold - 1
		let pressedAgain = window.convertPoint(toScreen: inWindow)
		steps = [
			.init(location: .init(x: pressedAgain.x + nudge, y: pressedAgain.y), isRelease: false),
			.init(location: .init(x: pressedAgain.x + nudge, y: pressedAgain.y), isRelease: true),
		]
		handle.mouseDown(with: press)
		#expect(window.frame.origin == resting)
	}

	private static func dragView(in view: NSView) -> FloatingPanelDragView? {
		if let found = view as? FloatingPanelDragView { return found }

		for subview in view.subviews {
			if let found = dragView(in: subview) { return found }
		}
		return nil
	}

	private func settle(_ host: NSView) {
		for _ in 0..<4 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}

@MainActor
private final class Evaluations {
	fileprivate var count: Int = 0
}

private struct CountedContent: View {
	fileprivate let evaluations: Evaluations

	fileprivate var body: some View {
		let _ = evaluations.count += 1
		Color.clear.frame(height: 1)
	}
}
