import AppKit
import AppUI
import BrowserCore
import SwiftUI

/// Settings' drill-down (DEV-1388): a page slides in over its pane from the trailing edge, with
/// the pane drifting back and dimming under it, and slides out the same way on Back, ⌘[ or ←. A
/// two-finger swipe right on a trackpad drags the page back with the fingers; letting go past a
/// third of the width, or with a flick, finishes going back, and otherwise the page springs home.
/// The pane stays laid out under the page, so going back finds it where it was.
internal struct SettingsPageStack<Pane: View, Page: View>: View {
	private let page: SettingsPage?
	private let pane: Pane
	private let pageContent: (SettingsPage) -> Page
	private let goBack: () -> Void

	/// Whether a two-finger swipe drags the page back. A stack whose page holds another stack
	/// leaves the swipe to the page in front.
	private let swipes: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	/// How far the fingers have dragged the page toward the trailing edge.
	@State
	private var dragOffset: CGFloat = 0

	/// The page leaving under a finished swipe: drawn where the fingers left it while it slides
	/// out, with no transition of its own.
	@State
	private var isSwipingOut: Bool = false

	private typealias Metrics = SettingsPageStackMetrics

	internal init(
		page: SettingsPage?,
		goBack: @escaping () -> Void,
		swipes: Bool = true,
		@ViewBuilder pane: () -> Pane,
		@ViewBuilder page pageContent: @escaping (SettingsPage) -> Page
	) {
		self.page = page
		self.goBack = goBack
		self.swipes = swipes
		self.pane = pane()
		self.pageContent = pageContent
	}

	internal var body: some View {
		GeometryReader { geometry in
			let width = max(geometry.size.width, 1)
			let progress = page == nil ? 1 : min(max(dragOffset / width, 0), 1)
			ZStack {
				pane
					.offset(x: reduceMotion ? 0 : -width * Metrics.paneTravel * (1 - progress))
					.overlay {
						Color.black
							.opacity(Metrics.paneDimming * (1 - progress))
							.allowsHitTesting(false)
					}
					.allowsHitTesting(page == nil)
					.accessibilityHidden(page != nil)

				if let page {
					pageContent(page)
						.background { SettingsPageBackground() }
						.shadow(color: .black.opacity(dragOffset > 0 ? Metrics.shadowOpacity : 0), radius: 12, x: -2)
						.offset(x: dragOffset)
						.transition(
							reduceMotion
							? .opacity
							: .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing))
						)
						.background {
							if swipes {
								SettingsPageSwipe(
									width: width,
									changed: { offset in dragOffset = offset },
									ended: { commit, velocity in finishSwipe(commit: commit, velocity: velocity, width: width) }
								)
							}
						}
						.zIndex(1)
				}
			}
			.clipped()
			.animation(reduceMotion ? .easeOut(duration: 0.15) : Metrics.animation, value: page)
		}
	}

	private func finishSwipe(
		commit: Bool,
		velocity: CGFloat,
		width: CGFloat
	) {
		guard commit else {
			withAnimation(Metrics.animation) { dragOffset = 0 }
			return
		}

		// The page leaves where the fingers let go, at their speed, then Back takes it away with
		// no slide of its own.
		let remaining = max(width - dragOffset, 0)
		let duration = min(max(remaining / max(velocity, 1), 0.12), 0.3)
		withAnimation(.easeOut(duration: duration)) {
			dragOffset = width
		} completion: {
			var transaction = Transaction()
			transaction.disablesAnimations = true
			withTransaction(transaction) {
				goBack()
				dragOffset = 0
			}
		}
	}
}

internal enum SettingsPageStackMetrics {
	/// How far the pane drifts toward the leading edge under a page, as a share of the width.
	internal static let paneTravel: CGFloat = 0.3

	/// How dark the pane gets under a page.
	internal static let paneDimming: Double = 0.12

	internal static let shadowOpacity: Double = 0.18
	internal static let animation: Animation = .spring(duration: 0.35, bounce: 0)

	/// Past this share of the width a swipe goes back when let go.
	internal static let commitShare: CGFloat = 1.0 / 3

	/// Points a second: a flick this fast goes back wherever it's let go.
	internal static let commitVelocity: CGFloat = 600

	/// How far the fingers travel before a gesture is read as a swipe back or as something else.
	internal static let axisDistance: CGFloat = 6

	/// What a two-finger gesture is, from how far it has gone since the fingers came down.
	internal enum SwipeAxis: Equatable {
		/// Too short to tell yet.
		case undecided

		/// To the trailing edge and mostly sideways: the page's swipe back.
		case back

		/// A vertical scroll, or a swipe the other way: the page's own, for the rest of the gesture.
		case other
	}

	/// Decided once, from the whole distance so far and not from one event (29 Nov 2026): a
	/// vertical scroll whose fingers drift sideways for a moment stays a scroll, where a single
	/// sideways event used to turn it into a swipe back.
	internal static func swipeAxis(
		deltaX: CGFloat,
		deltaY: CGFloat
	) -> SwipeAxis {
		guard hypot(deltaX, deltaY) >= axisDistance else { return .undecided }
		return deltaX > 0 && abs(deltaX) > abs(deltaY) * 1.5 ? .back : .other
	}

	/// Whether a swipe let go at `offset`, moving at `velocity`, goes back.
	internal static func commits(
		offset: CGFloat,
		velocity: CGFloat,
		width: CGFloat
	) -> Bool {
		offset > width * commitShare || velocity > commitVelocity && offset > 0
	}
}

/// What the Settings window draws under a page: the same as the window's own background, so the
/// page covers the pane under it.
private struct SettingsPageBackground: View {
	var body: some View {
		if TranslucentChrome.isEnabledForThisLaunch {
			BrowserChromeBackground(textured: true, isTranslucent: true)
		} else {
			Color(nsColor: .windowBackgroundColor)
		}
	}
}

/// Follows a two-finger horizontal trackpad swipe over the page, in its window, and reports how
/// far it has dragged the page and, when the fingers lift, whether that goes back. A vertical
/// scroll, a mouse wheel and a swipe to the leading edge pass through to the page.
private struct SettingsPageSwipe: NSViewRepresentable {
	let width: CGFloat
	let changed: @MainActor (CGFloat) -> Void
	let ended: @MainActor (Bool, CGFloat) -> Void

	func makeNSView(context: Context) -> TrackerView {
		TrackerView()
	}

	func updateNSView(
		_ view: TrackerView,
		context: Context
	) {
		view.width = width
		view.changed = changed
		view.ended = ended
	}

	static func dismantleNSView(
		_ view: TrackerView,
		coordinator: ()
	) {
		view.stop()
	}

	final class TrackerView: NSView {
		var width: CGFloat = 1
		var changed: @MainActor (CGFloat) -> Void = { _ in }
		var ended: @MainActor (Bool, CGFloat) -> Void = { _, _ in }

		private var monitor: Any?
		private var isTracking: Bool = false

		/// The gesture turned out not to be a swipe back; nothing of it is taken until the next one.
		private var isPassedOn: Bool = false

		/// How far the fingers have gone while the gesture is still undecided.
		private var undecided: CGSize = .zero
		private var offset: CGFloat = 0
		private var velocity: CGFloat = 0
		private var lastTime: TimeInterval = 0

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			stop()
			guard window != nil else { return }

			monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
				MainActor.assumeIsolated { self?.consumes(event) == true } ? nil : event
			}
		}

		func stop() {
			if let monitor { NSEvent.removeMonitor(monitor) }
			monitor = nil
		}

		/// Whether the swipe takes `event`, which then doesn't reach the page.
		private func consumes(_ event: NSEvent) -> Bool {
			guard
				event.window === window,
				event.hasPreciseScrollingDeltas,
				event.momentumPhase.isEmpty || isTracking
			else { return false }

			// Only over the page.
			let point = convert(event.locationInWindow, from: nil)
			if !isTracking, !bounds.contains(point) { return false }

			if event.phase.contains(.began) {
				isTracking = false
				isPassedOn = false
				undecided = .zero
				offset = 0
				velocity = 0
				lastTime = event.timestamp
			}
			var delta = event.scrollingDeltaX
			if !isTracking {
				// Decided once a gesture: a scroll that began up or down stays the page's however
				// the fingers drift afterwards.
				guard
					!isPassedOn,
					event.phase.contains(.changed) || event.phase.contains(.began)
				else { return false }

				undecided.width += event.scrollingDeltaX
				undecided.height += event.scrollingDeltaY
				switch SettingsPageStackMetrics.swipeAxis(deltaX: undecided.width, deltaY: undecided.height) {
				case .undecided:
					return false

				case .other:
					isPassedOn = true
					return false

				case .back:
					isTracking = true

					// All of it so far, so the page starts where the fingers are.
					delta = undecided.width
				}
			}

			if event.momentumPhase.isEmpty == false {
				// Its momentum after the fingers lifted is spent: the swipe already decided.
				return true
			}
			if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
				isTracking = false
				let commits = event.phase.contains(.ended)
					&& SettingsPageStackMetrics.commits(offset: offset, velocity: velocity, width: width)
				ended(commits, velocity)
				offset = 0
				return true
			}

			offset = min(max(offset + delta, 0), width)
			let elapsed = max(event.timestamp - lastTime, 1.0 / 240)
			velocity = delta / elapsed
			lastTime = event.timestamp
			changed(offset)
			return true
		}
	}
}
