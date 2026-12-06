import AppKit
import AppUI
import BrowserCore
import MainFeature
import SwiftUI
import _ComposableArchitecture

/// A sidebar tab dragged out of its window. While the pointer is outside every Arx window, a
/// small window with a picture of the page follows it; dropped there, that window grows into
/// place and the tab moves into a Little Arx window with that frame (DEV-793). Dropped on a Little Arx window, the tab moves into Little Arx in that window's place
/// (`LittleArxAction.UI.dropTab`). Inside Arx's windows the sidebar's own drag preview shows, and
/// their drop targets (panes, other sidebars) take the tab as before.
///
/// The system drag goes on as usual: SwiftUI's drag session reports no pointer, so the controller
/// follows `NSEvent.mouseLocation` while the drag lasts, as the sidebar's drag preview does.
@MainActor
internal final class TabTearOffController {
	/// What the controller needs from the windows it runs in.
	internal struct Host {
		/// The frames of Arx's visible windows on the active Space, the tear-off window aside.
		internal var windowFrames: @MainActor () -> [CGRect]

		/// The Little Arx window under a point that may take a tab, with its frame.
		internal var littleArx: @MainActor (CGPoint) -> (id: UUID, frame: CGRect)?

		/// Lights up a Little Arx window as the drop's target, or none.
		internal var highlightLittleArx: @MainActor (UUID?) -> Void

		/// The size a new browser window opens at from `windowID`: that window's own.
		internal var windowSize: @MainActor (_ windowID: UUID) -> CGSize?
	}

	private struct Drag {
		internal let tabID: BrowserCore.Tab.ID
		internal let windowID: UUID
		internal let size: CGSize
		internal var target: UUID?
		internal var tracking: Task<Void, Never>?
	}

	/// Frames promised to the windows a drop opens, by the tab each opens to show.
	private struct Promise {
		internal let frame: CGRect
		internal let madeAt: ContinuousClock.Instant
	}

	/// A new browser window takes this much of its source's size while it follows the pointer.
	internal static let miniScale: CGFloat = 0.26

	/// Where the pointer holds the small window, from its top-left corner: in its title strip, near
	/// the leading edge, where a window is picked up.
	internal static let grip = CGPoint(x: 36, y: 12)

	/// How long a promised frame waits for its window.
	private static let promiseLifetime: Duration = .seconds(3)

	private let store: StoreOf<AppFeature>
	private let host: Host
	private let pictures: @MainActor (BrowserCore.Tab.ID) async -> CGImage?

	private var drag: Drag?
	private var ghost: TabTearOffGhost?
	private var littleFrames: [BrowserCore.Tab.ID: Promise] = [:]

	/// Small windows grown into a new window's frame, waiting for that window.
	private var settling: [BrowserCore.Tab.ID: TabTearOffGhost] = [:]

	internal init(
		store: StoreOf<AppFeature>,
		host: Host,
		pictures: @escaping @MainActor (BrowserCore.Tab.ID) async -> CGImage?
	) {
		self.store = store
		self.host = host
		self.pictures = pictures
	}

	/// What a window's sidebar reports its drags to.
	internal func tracking(windowID: UUID) -> SidebarTabTearOffTracking {
		.init(
			began: { [weak self] id in self?.began(.init(rawValue: id), in: windowID) },
			ended: { [weak self] id, point in self?.ended(.init(rawValue: id), at: point) }
		)
	}

	// MARK: Drag

	private func began(
		_ tabID: BrowserCore.Tab.ID,
		in windowID: UUID
	) {
		cancel()
		guard
			let window = store.state.window(windowID),
			let tab = window.tabTearingOff(tabID),
			store.state.tearOffIsAllowed(tabID)
		else { return }

		let size = host.windowSize(windowID) ?? BrowserWindowSize.mainMinimum
		let ghost = TabTearOffGhost(
			title: tab.displayTitle,
			site: tab.restoration.url.host() ?? "",
			size: .init(width: size.width * Self.miniScale, height: size.height * Self.miniScale)
		)
		self.ghost = ghost
		Task { @MainActor [weak ghost, pictures] in
			let picture = await pictures(tabID)
			ghost?.picture = picture
		}
		drag = .init(tabID: tabID, windowID: windowID, size: size)
		drag?.tracking = Task { @MainActor [weak self] in
			var release = DragReleaseWatch()
			while !Task.isCancelled, let self, self.drag?.tabID == tabID {
				self.follow(NSEvent.mouseLocation)

				// Some drops never reach the row the drag came from, as the sidebar's own preview
				// knows: the drag ends here once the button has been up a while, so the small
				// window never stays behind following the pointer.
				if release.update(isPressed: NSEvent.pressedMouseButtons & 1 != 0, at: .now) {
					self.endUnreported(tabID)
					return
				}
				try? await Task.sleep(for: .milliseconds(8))
			}
		}
	}

	/// A drag whose source never said it ended: dropped where the small window showed, outside
	/// every Arx window, it opens there as a reported drop would; anywhere else nothing moves.
	private func endUnreported(_ tabID: BrowserCore.Tab.ID) {
		let point = NSEvent.mouseLocation
		ended(tabID, at: ghost?.isShown == true ? point : nil)
	}

	private func follow(_ point: CGPoint) {
		guard var drag, let ghost else { return }

		let little = host.littleArx(point)?.id
		if drag.target != little {
			drag.target = little
			self.drag = drag
			host.highlightLittleArx(little)
		}

		// Inside an Arx window the sidebar's preview and the window's drop targets take over.
		let isInside = little != nil || host.windowFrames().contains { $0.contains(point) }
		isInside ? ghost.hide(at: point) : ghost.show(at: point)
	}

	private func ended(
		_ tabID: BrowserCore.Tab.ID,
		at point: CGPoint?
	) {
		guard let drag, drag.tabID == tabID else { return }

		drag.tracking?.cancel()
		self.drag = nil
		host.highlightLittleArx(nil)
		let ghost = self.ghost
		self.ghost = nil

		guard let point else {
			ghost?.discard()
			return
		}

		if let little = host.littleArx(point) {
			ghost?.discard()
			littleFrames[tabID] = .init(frame: little.frame, madeAt: .now)
			store.send(.littleArx(.ui(.dropTab(tabID, from: drag.windowID, onto: little.id, at: point))))
			return
		}

		guard let ghost, ghost.isShown, !host.windowFrames().contains(where: { $0.contains(point) }) else {
			ghost?.discard()
			return
		}

		// The tab moves into Little Arx there (DEV-793), not into a new browser window.
		let frame = LittleArxPanel.droppedTabFrame(at: point)
		littleFrames[tabID] = .init(frame: frame, madeAt: .now)
		settling[tabID]?.discard()
		settling[tabID] = ghost
		ghost.settle(into: frame)
		let drop: MainFeature.Action = .transfer(.ui(.dropTabOutsideWindows(tabID, point)))
		let action: AppFeature.Action = drag.windowID == store.main.id
		? .main(drop)
		: .windows(.element(id: drag.windowID, action: drop))
		store.send(action)

		// A move the app refused opens no window: the small one fades.
		Task { @MainActor [weak self, weak ghost] in
			try? await Task.sleep(for: Self.promiseLifetime)
			guard let self, let ghost, self.settling[tabID] === ghost else { return }
			self.settling[tabID] = nil
			ghost.discard()
		}
	}

	private func cancel() {
		drag?.tracking?.cancel()
		drag = nil
		host.highlightLittleArx(nil)
		ghost?.discard()
		ghost = nil
	}

	// MARK: Windows the drop opens

	/// The frame of the Little Arx window a tab dropped on took the place of, or that a tab dropped
	/// outside every window opens at, once.
	internal func takeLittleArxFrame(showing tabID: BrowserCore.Tab.ID) -> CGRect? {
		guard let frame = take(tabID, from: &littleFrames) else { return nil }

		fadeSettled(tabID)
		return frame
	}

	/// The new window is in front of the small one now; it fades once the window has drawn.
	private func fadeSettled(_ tabID: BrowserCore.Tab.ID) {
		guard let ghost = settling.removeValue(forKey: tabID) else { return }

		Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(120))
			ghost.discard()
		}
	}

	private func take(
		_ tabID: BrowserCore.Tab.ID,
		from promises: inout [BrowserCore.Tab.ID: Promise]
	) -> CGRect? {
		promises = promises.filter { $0.value.madeAt.duration(to: .now) < Self.promiseLifetime }
		guard let promise = promises.removeValue(forKey: tabID) else { return nil }
		return promise.frame
	}

	// MARK: Geometry

	/// The small window's frame with the pointer at `point`, in screen coordinates.
	internal static func miniFrame(
		at point: CGPoint,
		size: CGSize
	) -> CGRect {
		.init(x: point.x - grip.x, y: point.y + grip.y - size.height, width: size.width, height: size.height)
	}
}

/// Whether a drag is over although its source hasn't said so: the mouse button has been up for
/// ``grace``, long enough for a late report to have come first.
internal struct DragReleaseWatch {
	internal static let grace: Duration = .milliseconds(250)

	private var releasedAt: ContinuousClock.Instant?

	internal init() {}

	/// Whether the drag should end now, with the button `isPressed` at `now`.
	internal mutating func update(
		isPressed: Bool,
		at now: ContinuousClock.Instant
	) -> Bool {
		guard !isPressed else {
			releasedAt = nil
			return false
		}

		let releasedAt = self.releasedAt ?? now
		self.releasedAt = releasedAt
		return releasedAt.duration(to: now) >= Self.grace
	}
}

/// The small window that follows the pointer: a title strip and a picture of the page. It never
/// takes clicks or the drop, so the drag goes on beneath it.
@MainActor
internal final class TabTearOffGhost {
	private let window: NSWindow
	private let model: TabTearOffGhostModel
	private let size: CGSize
	private var spring: WindowFrameSpring?

	internal private(set) var isShown: Bool = false

	internal var picture: CGImage? {
		get { model.picture }
		set { model.picture = newValue }
	}

	internal init(
		title: String,
		site: String,
		size: CGSize
	) {
		self.size = size
		self.model = .init(title: title, site: site)
		let window = NSWindow(
			contentRect: .init(origin: .zero, size: size),
			styleMask: .borderless,
			backing: .buffered,
			defer: true
		)
		window.isReleasedWhenClosed = false
		window.isOpaque = false
		window.backgroundColor = .clear
		window.hasShadow = true
		window.ignoresMouseEvents = true
		window.level = .popUpMenu
		window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllSpaces]
		window.isExcludedFromWindowsMenu = true
		window.alphaValue = 0
		window.contentView = NSHostingView(rootView: TabTearOffGhostView(model: model))
		self.window = window
	}

	private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

	/// Where it starts and folds back to: half its size around the pointer.
	private func seed(at point: CGPoint) -> CGRect {
		let mini = TabTearOffController.miniFrame(at: point, size: size)
		return mini.insetBy(dx: mini.width / 4, dy: mini.height / 4)
			.offsetBy(dx: point.x - mini.midX, dy: point.y - mini.midY)
	}

	internal func show(at point: CGPoint) {
		let frame = TabTearOffController.miniFrame(at: point, size: size)
		if !isShown {
			isShown = true
			if spring == nil {
				spring = .init(window: window, frame: seed(at: point), alpha: 0)
			}
			window.orderFrontRegardless()
		}
		if reducesMotion {
			spring?.set(frame, alpha: 1)
		} else {
			spring?.animate(to: frame, alpha: 1, with: .follow)
		}
	}

	internal func hide(at point: CGPoint) {
		guard isShown else { return }
		isShown = false
		guard !reducesMotion else {
			spring?.set(seed(at: point), alpha: 0)
			return
		}
		spring?.animate(to: seed(at: point), alpha: 0, with: .collapse)
	}

	/// The drop: it grows into the new window's frame, and fades once that window is there.
	internal func settle(into frame: CGRect) {
		window.level = .floating
		model.isSettling = true
		guard !reducesMotion else {
			spring?.set(frame, alpha: 1)
			return
		}
		spring?.animate(to: frame, alpha: 1, with: .settle)
	}

	/// Folds away and closes. It keeps itself until it has: nothing else holds it once the drag
	/// is over, and freed mid-fade, its spring stopped with it and the window stayed on screen,
	/// grown to the new window's size, until Arx quit (5 Dec).
	internal func discard() {
		isShown = false
		let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
		guard let spring, window.isVisible, !reducesMotion else {
			close()
			return
		}
		let target = model.isSettling
		? window.frame
		: seed(at: center)
		spring.animate(to: target, alpha: 0, with: .collapse) { self.close() }

		// A spring that never reports settling still closes the window.
		Task { @MainActor in
			try? await Task.sleep(for: Self.discardLimit)
			self.close()
		}
	}

	/// The longest the fold away takes before the window closes anyway.
	internal static let discardLimit: Duration = .milliseconds(800)

	/// The window, for tests that watch it go.
	internal var windowForTesting: NSWindow { window }

	private func close() {
		spring?.stop()
		spring = nil
		guard window.isVisible else { return }
		window.orderOut(nil)
		window.close()
	}
}

@MainActor
@Observable
internal final class TabTearOffGhostModel {
	internal let title: String
	internal let site: String
	internal var picture: CGImage?
	internal var isSettling: Bool = false

	internal init(
		title: String,
		site: String
	) {
		self.title = title
		self.site = site
	}
}

private struct TabTearOffGhostView: View {
	internal let model: TabTearOffGhostModel

	internal var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 6) {
				Text(model.title)
					.font(.system(size: 11, weight: .semibold))
					.lineLimit(1)
				Spacer(minLength: 0)
			}
			.padding(.horizontal, 10)
			.frame(height: 24)

			ZStack {
				Rectangle().fill(.background)
				if let picture = model.picture {
					// Over a clear view, which takes the room left under the title: a filling image
					// asks for its whole size, and pushed the title out of the window (5 Dec).
					Color.clear
						.overlay(alignment: .top) {
							Image(decorative: picture, scale: 1)
								.resizable()
								.aspectRatio(contentMode: .fill)
						}
						.clipped()
				} else {
					Text(model.site)
						.font(.system(size: 11))
						.foregroundStyle(.secondary)
				}
			}
			.clipShape(.rect(cornerRadius: 6))
			.padding([.horizontal, .bottom], 4)
		}
		.background(.regularMaterial, in: .rect(cornerRadius: 10))
		.overlay {
			RoundedRectangle(cornerRadius: 10)
				.strokeBorder(.separator, lineWidth: 0.5)
		}
	}
}

/// Steps a window's frame and opacity toward a target with a spring, so the window can follow a
/// target that keeps moving. AppKit's frame animations only ease toward a fixed frame. A timer in
/// the common run-loop modes keeps it running in a drag's event-tracking loop.
@MainActor
internal final class WindowFrameSpring {
	internal struct Parameters {
		internal var stiffness: Double
		internal var damping: Double

		/// Close behind the pointer, without overshoot.
		internal static let follow = Parameters(stiffness: 1_400, damping: 1)

		/// Grows into a window with a little overshoot.
		internal static let settle = Parameters(stiffness: 260, damping: 0.8)

		/// Folds away quickly.
		internal static let collapse = Parameters(stiffness: 700, damping: 1)
	}

	private weak var window: NSWindow?
	private var value: [Double]
	private var velocity: [Double] = .init(repeating: 0, count: 5)
	private var target: [Double]
	private var parameters: Parameters = .follow
	private var completion: (@MainActor () -> Void)?
	private var timer: Timer?
	private var lastStep: CFTimeInterval = 0

	internal init(
		window: NSWindow,
		frame: CGRect,
		alpha: CGFloat
	) {
		self.window = window
		self.value = Self.components(frame, alpha)
		self.target = value
		apply()
	}

	internal func set(
		_ frame: CGRect,
		alpha: CGFloat
	) {
		stop()
		value = Self.components(frame, alpha)
		target = value
		velocity = .init(repeating: 0, count: 5)
		apply()
	}

	internal func animate(
		to frame: CGRect,
		alpha: CGFloat,
		with parameters: Parameters,
		then completion: (@MainActor () -> Void)? = nil
	) {
		target = Self.components(frame, alpha)
		self.parameters = parameters
		self.completion = completion
		guard timer == nil else { return }

		lastStep = CACurrentMediaTime()
		let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
			MainActor.assumeIsolated { self?.step() }
		}
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
	}

	internal func stop() {
		timer?.invalidate()
		timer = nil
		completion = nil
	}

	private func step() {
		let now = CACurrentMediaTime()
		let elapsed = min(now - lastStep, 1.0 / 30)
		lastStep = now

		// Semi-implicit Euler in small steps stays stable at these stiffnesses.
		let substeps = 4
		let dt = elapsed / Double(substeps)
		let damping = 2 * parameters.damping * parameters.stiffness.squareRoot()
		for _ in 0..<substeps {
			for index in value.indices {
				let force = -parameters.stiffness * (value[index] - target[index]) - damping * velocity[index]
				velocity[index] += force * dt
				value[index] += velocity[index] * dt
			}
		}
		apply()

		let resting = value.indices.allSatisfy { index in
			abs(value[index] - target[index]) < (index == 4 ? 0.01 : 0.5) && abs(velocity[index]) < 1
		}
		guard resting else { return }

		value = target
		apply()
		let completion = completion
		stop()
		completion?()
	}

	private func apply() {
		guard let window else { return }
		window.setFrame(.init(x: value[0], y: value[1], width: max(1, value[2]), height: max(1, value[3])), display: true)
		window.alphaValue = min(1, max(0, value[4]))
	}

	private static func components(
		_ frame: CGRect,
		_ alpha: CGFloat
	) -> [Double] {
		[frame.minX, frame.minY, frame.width, frame.height, alpha]
	}
}
