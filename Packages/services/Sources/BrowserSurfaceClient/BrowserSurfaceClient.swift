import AppKit
import BrowserCore
import SwiftUI
import _Dependencies

/// MainActor-only presentation adapter, separate from engine commands and reducer state.
public struct BrowserSurfaceClient: Sendable {
	public var attach: @MainActor @Sendable (BrowserCore.Tab.ID, NSView) -> Void
	public var release: @MainActor @Sendable (BrowserCore.Tab.ID) -> Void
	public var focus: @MainActor @Sendable (BrowserCore.Tab.ID) -> Void
	public var detach: @MainActor @Sendable (NSView) -> Void

	/// Keeps a page that's likely to be shown next drawing in the window, out of sight in the
	/// given view, so showing it is immediate. `nil` lets the last one go.
	public var stage: @MainActor @Sendable (BrowserCore.Tab.ID?, NSView) -> Void

	/// Whether the page has drawn since it last came into a window, so showing it shows its
	/// content rather than an empty page. A page that stayed in one has.
	public var hasFrame: @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool

	/// Whether a page out of every window still holds its last frame, and shows it the moment it's
	/// in one (DEV-1539).
	public var holdsFrame: @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool

	/// Whether the page was unloaded and hasn't shown its content again yet, so its picture is
	/// still the better thing to show (DEV-1539).
	public var isRestoring: @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool

	/// Pictures of the pages that left their windows, shown until they draw again (DEV-1539).
	public var snapshots: BrowserPageSnapshots?
	public var bindUnhandledEscape: @MainActor @Sendable (
		BrowserCore.Tab.ID,
		NSView,
		BrowserUnhandledEscapeHandler?
	) -> Void

	public init(
		attach: @escaping @MainActor @Sendable (BrowserCore.Tab.ID, NSView) -> Void,
		detach: @escaping @MainActor @Sendable (NSView) -> Void,
		stage: @escaping @MainActor @Sendable (BrowserCore.Tab.ID?, NSView) -> Void = { _, _ in },
		hasFrame: @escaping @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool = { _ in true },
		holdsFrame: @escaping @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool = { _ in false },
		isRestoring: @escaping @MainActor @Sendable (BrowserCore.Tab.ID) -> Bool = { _ in false },
		snapshots: BrowserPageSnapshots? = nil,
		release: @escaping @MainActor @Sendable (BrowserCore.Tab.ID) -> Void = { _ in },
		focus: @escaping @MainActor @Sendable (BrowserCore.Tab.ID) -> Void = { _ in },
		bindUnhandledEscape: @escaping @MainActor @Sendable (
			BrowserCore.Tab.ID,
			NSView,
			BrowserUnhandledEscapeHandler?
		) -> Void = { _, _, _ in }
	) {
		self.attach = attach
		self.detach = detach
		self.stage = stage
		self.hasFrame = hasFrame
		self.holdsFrame = holdsFrame
		self.isRestoring = isRestoring
		self.snapshots = snapshots
		self.focus = focus
		self.release = release
		self.bindUnhandledEscape = bindUnhandledEscape
	}
}

extension BrowserSurfaceClient: DependencyKey {
	public static var liveValue: Self {
		.init(
			attach: { _, _ in },
			detach: { _ in }
		)
	}
}

extension DependencyValues {
	public var browserSurface: BrowserSurfaceClient {
		get { self[BrowserSurfaceClient.self] }
		set { self[BrowserSurfaceClient.self] = newValue }
	}
}

public struct BrowserSurface: NSViewRepresentable {
	public let tabID: BrowserCore.Tab.ID
	private let client: BrowserSurfaceClient
	private let onFocus: @MainActor () -> Void
	private let isFocused: Bool

	@Environment(\.suppressedBrowserTabs)
	private var suppressedTabs

	@Environment(\.browserSurfaceIsInteractive)
	private var isInteractive

	@Environment(\.browserUnhandledEscape)
	private var unhandledEscape

	@Environment(\.browserSurfaceVisibilityObserver)
	private var visibilityObserver

	@Environment(\.browserSurfaceBlurRadius)
	private var blurRadius

	@Environment(\.browserSurfaceBlurFader)
	private var blurFader

	@Environment(\.browserSurfaceBlurOwner)
	private var blurOwner

	@Environment(\.browserSurfaceBlurEaseIn)
	private var blurEaseIn

	@Environment(\.browserSurfaceBlurEasesOut)
	private var blurEasesOut

	@Environment(\.yieldingBrowserTabs)
	private var yieldingTabs

	@Environment(\.browserSurfaceYielded)
	private var yielded

	public init(
		tabID: BrowserCore.Tab.ID,
		client: BrowserSurfaceClient,
		onFocus: @escaping @MainActor () -> Void = {},
		isFocused: Bool = true
	) {
		self.tabID = tabID
		self.client = client
		self.onFocus = onFocus
		self.isFocused = isFocused
	}

	public func makeCoordinator() -> Coordinator { Coordinator(client: client) }

	public func makeNSView(context: Context) -> NSView {
		context.coordinator.makeHost()
	}

	public func updateNSView(
		_ view: NSView,
		context: Context
	) {
		// A host handing its page to another neither takes it back nor lets it go, so the other
		// host's attach wins whichever of the two SwiftUI updates first (29 Nov 2026).
		if yieldingTabs.contains(tabID) {
			context.coordinator.yield(in: view, then: yielded)
			return
		}

		let isSuppressed = suppressedTabs.contains(tabID)
		if let blurFader {
			blurFader.register(view, radius: blurRadius, owner: blurOwner)
		} else {
			SurfaceBlur.apply(radius: blurRadius, to: view, easesIn: blurEaseIn, easesOut: blurEasesOut)
		}
		context.coordinator.onVisibility = { visibilityObserver?($0) }
		if isInteractive && !isSuppressed {
			context.coordinator.onFocus = onFocus

		} else {
			context.coordinator.onFocus = {}
		}

		context.coordinator.onUnhandledEscape = isInteractive ? unhandledEscape : nil

		context.coordinator.update(
			tabID: tabID,
			isFocused: isFocused && isInteractive,
			isSuppressed: isSuppressed,
			in: view
		)

		// What changed may be a scale above the page starting or ending, as a Peek closing.
		(view as? SurfaceHost)?.checkScale()
	}

	public static func dismantleNSView(
		_ view: NSView,
		coordinator: Coordinator
	) {
		let tabID = coordinator.boundTabID
		coordinator.stop()
		(view as? SurfaceHost)?.stopObserving()

		// Another host that still shows the tab takes its page across before this one lets it go,
		// so the page never leaves the window (DEV-1536).
		if let tabID { Coordinator.handOver(tabID, from: view) }
		coordinator.client.detach(view)
	}

	@MainActor
	public final class Coordinator {
		fileprivate let client: BrowserSurfaceClient
		fileprivate var onFocus: @MainActor () -> Void = {}
		internal var onVisibility: @MainActor (BrowserSurfaceVisibility) -> Void = { _ in }
		internal var onUnhandledEscape: BrowserUnhandledEscapeHandler?
		private weak var host: NSView?
		private let hostID: UUID = UUID()
		private var lastVisibility: BrowserSurfaceVisibility?
		private var windowObservers: [any NSObjectProtocol] = []
		private var monitor: Any?
		private var tabID: BrowserCore.Tab.ID?
		private var isFocused: Bool = false
		private var isSuppressed: Bool = false
		private var pendingFocus: Bool = false
		private var isYielding: Bool = false
		private var yieldHandler: BrowserSurfaceYieldHandler?

		/// Every host that's up, so one going away can hand its page to another that shows the
		/// same tab (DEV-1536).
		private static var live: [UUID: WeakCoordinator] = [:]

		internal init(client: BrowserSurfaceClient) { self.client = client }

		/// The tab this host shows, while it's up.
		fileprivate var boundTabID: BrowserCore.Tab.ID? { tabID }

		/// Gives `tabID`'s page to another host that shows it, when `view`, going away, holds it.
		///
		/// The engine's page goes to the host that attached it last, and a host attaches only as
		/// SwiftUI updates it or it joins a window. With two hosts for one tab, as a Peek's card
		/// over its pane and the same card coming in with its space, the one that attached last
		/// took the page, and its going away took the page out of the window: the other was left
		/// empty, the card a gray rectangle, until something updated it, such as a pinch
		/// (DEV-1536). So the host that's left takes the page straight across instead.
		fileprivate static func handOver(
			_ tabID: BrowserCore.Tab.ID,
			from view: NSView
		) {
			guard view.subviews.contains(where: SurfaceHost.isPage) else { return }

			let window = view.window
			for entry in live.values {
				guard
					let other = entry.coordinator,
					other.tabID == tabID,
					!other.isSuppressed,
					!other.isYielding,
					let host = other.host,
					host !== view,
					let hostWindow = host.window,
					// Within one window: the engine brings another window holding a page forward.
					window == nil || hostWindow === window,
					!host.subviews.contains(where: SurfaceHost.isPage)
				else { continue }

				other.client.attach(tabID, host)
				other.focusIfReady(in: host)
				return
			}
		}

		/// Whether a host in a window holds the tab's page, drawn (DEV-1539).
		fileprivate static func isShown(_ tabID: BrowserCore.Tab.ID) -> Bool {
			live.values.contains { ($0.coordinator?.host as? SurfaceHost)?.shows(tabID) == true }
		}

		internal func makeHost() -> NSView {
			let view = SurfaceHost()
			self.host = view
			Self.live[hostID] = .init(coordinator: self)
			view.hasFrame = { [weak self] in
				guard let self, let tabID = self.tabID else { return true }
				return self.client.hasFrame(tabID)
			}
			view.holdsFrame = { [weak self] in
				guard let self, let tabID = self.tabID else { return false }
				return self.client.holdsFrame(tabID)
			}
			view.isRestoring = { [weak self] in
				guard let self, let tabID = self.tabID else { return false }
				return self.client.isRestoring(tabID)
			}
			view.snapshot = { [weak self] in
				guard
					let self,
					let tabID = self.tabID,
					!self.isSuppressed,
					!self.isYielding,
					!Self.isShown(tabID)
				else { return nil }
				return self.client.snapshots?.snapshot(of: tabID)
			}
			view.onPageLeft = { [weak snapshots = client.snapshots] tabID, width, scale in
				snapshots?.pageLeft(tabID, width: width, scale: scale) { Self.isShown(tabID) }
			}
			observe(view)
			view.onWindowChanged = { [weak self, weak view] in
				guard let self, let view else { return }
				self.attachIfReady(in: view)
				self.reportVisibility(in: view)
			}
			view.onAttachmentChanged = { [weak self, weak view] in
				guard let self, let view else { return }
				self.focusIfReady(in: view)
				self.reportVisibility(in: view)
				self.reportYieldIfDone(in: view)
			}
			return view
		}

		/// The page is being handed to another host: this one stops reacting to it until it's
		/// dismantled, and its detach then finds the page mapped elsewhere. `then` hears, once,
		/// that the page has left this host.
		internal func yield(
			in view: NSView,
			then handler: BrowserSurfaceYieldHandler?
		) {
			onFocus = {}
			onUnhandledEscape = nil
			pendingFocus = false
			if !isYielding { yieldHandler = handler }
			isYielding = true
			(view as? SurfaceHost)?.removeSnapshot()
			reportYieldIfDone(in: view)
		}

		/// Called whenever the host's pages change.
		fileprivate func reportYieldIfDone(in view: NSView) {
			guard isYielding, let tabID, let handler = yieldHandler else { return }

			// A page kept on its way out isn't this host's to hand on.
			let pages = view.subviews.filter {
				$0.identifier?.rawValue != "ArxDockedDeveloperTools" && !($0 is BrowserLeavingPage)
			}
			guard pages.isEmpty else { return }

			yieldHandler = nil
			Task { @MainActor in handler(tabID) }
		}

		internal func update(
			tabID: BrowserCore.Tab.ID,
			isFocused: Bool,
			isSuppressed: Bool,
			in view: NSView
		) {
			let escapeBindingChanged = self.tabID != tabID || self.isSuppressed != isSuppressed
			let shouldFocus = isFocused && !isSuppressed
			if self.tabID != tabID || self.isFocused != shouldFocus {
				pendingFocus = shouldFocus
			}
			self.tabID = tabID
			self.isFocused = shouldFocus
			self.isSuppressed = isSuppressed
			(view as? SurfaceHost)?.shownTabID = isSuppressed ? nil : tabID
			defer { (view as? SurfaceHost)?.showSnapshotIfEmpty() }

			if isSuppressed {
				client.detach(view)

			} else {
				client.attach(tabID, view)
				focusIfReady(in: view)
			}
			if escapeBindingChanged {
				let handler: BrowserUnhandledEscapeHandler = { [weak self] sourceIsCurrent in
					guard
						let self,
						self.tabID == tabID,
						!self.isSuppressed
					else { return false }

					return self.onUnhandledEscape?(sourceIsCurrent) ?? false
				}
				client.bindUnhandledEscape(tabID, view, isSuppressed ? nil : handler)
			}
			reportVisibility(in: view)
		}

		private func reportVisibility(in view: NSView) {
			guard let tabID else { return }
			let visible: Bool?
			let window: NSWindow? = view.window

			// Docked DevTools shares the host with its page (DEV-733), and so does the page that was
			// there until this one has drawn; only the page counts.
			let pages = view.subviews.filter {
				$0.identifier?.rawValue != "ArxDockedDeveloperTools" && !($0 is BrowserLeavingPage)
			}
			let nativeView: NSView? = pages.count == 1 ? pages.first : nil
			if let window, !isSuppressed, let nativeView, nativeView.window === window {
				visible = window.isVisible
				&& !window.isMiniaturized
				&& window.occlusionState.contains(.visible)
				&& !nativeView.isHiddenOrHasHiddenAncestor
				&& nativeView.visibleRect.width > 0
				&& nativeView.visibleRect.height > 0

			} else {
				visible = nil
			}
			let report = BrowserSurfaceVisibility(
				hostID: hostID,
				tabID: tabID,
				isVisible: visible
			)
			guard lastVisibility != report else { return }
			lastVisibility = report
			if visible == true { InteractionSignposts.surfaceVisible() }

			// Defer out of SwiftUI/AppKit updates. A newer binding supersedes queued reports.
			Task { @MainActor [weak self] in
				guard let self, self.lastVisibility == report else { return }
				self.onVisibility(report)
			}
		}

		private func attachIfReady(in view: NSView) {
			guard
				!isSuppressed,
				!isYielding,
				let tabID,
				view.window != nil
			else { return }

			// SwiftUI can replace a host before its old view is dismantled. Retry
			// the mount when this replacement acquires its actual window identity.
			client.attach(tabID, view)
			focusIfReady(in: view)
		}

		fileprivate func focusIfReady(in view: NSView) {
			guard
				pendingFocus,
				isFocused,
				let tabID,
				let window = view.window,
				!view.subviews.isEmpty,
				view.subviews.allSatisfy({ $0.window === window })
			else { return }

			pendingFocus = false
			client.focus(tabID)
		}

		fileprivate func observe(_ view: NSView) {
			let names: [Notification.Name] = [
				NSWindow.didChangeOcclusionStateNotification,
				NSWindow.didMiniaturizeNotification,
				NSWindow.didDeminiaturizeNotification,
				NSWindow.didResizeNotification,
				NSApplication.didHideNotification,
				NSApplication.didUnhideNotification,
			]
			for name in names {
				let observer = NotificationCenter.default.addObserver(
					forName: name,
					object: nil,
					queue: .main
				) { [weak self, weak view] _ in
					MainActor.assumeIsolated {
						guard let view else { return }
						self?.reportVisibility(in: view)
					}
				}
				windowObservers.append(observer)
			}

			let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
			monitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self, weak view] event in
				MainActor.assumeIsolated {
					guard
						let self,
						let view,
						let window = view.window,
						event.window === window
					else { return }

					if event.type == .keyDown {
						let responder: NSView? = window.firstResponder as? NSView
						let isInsideHost: Bool = responder.map { $0 === view || $0.isDescendant(of: view) } ?? false
						if isInsideHost { self.onFocus() }

					} else if view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
						self.onFocus()
					}
				}
				return event
			}
		}

		internal func stop() {
			Self.live[hostID] = nil
			if let tabID, let host {
				client.bindUnhandledEscape(tabID, host, nil)
			}
			onUnhandledEscape = nil
			yieldHandler = nil
			windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
			windowObservers = []
			lastVisibility = nil
			if let tabID {
				let report = BrowserSurfaceVisibility(
					hostID: hostID,
					tabID: tabID,
					isVisible: nil
				)
				let callback = onVisibility
				Task { @MainActor in callback(report) }
			}
			if let monitor { NSEvent.removeMonitor(monitor) }
			monitor = nil
			tabID = nil
			pendingFocus = false
			isFocused = false
			onFocus = {}
		}
	}
}

@MainActor
private struct WeakCoordinator {
	weak var coordinator: BrowserSurface.Coordinator?
}

/// Drives a `BrowserSurfaceStage` directly, so getting a page ready never re-renders the views
/// around it: a swipe frame that did so lost several frames to layout.
@MainActor
public final class BrowserSurfaceStageController {
	private let client: BrowserSurfaceClient
	fileprivate weak var view: StageView? {
		didSet { apply() }
	}
	private var tabID: BrowserCore.Tab.ID?
	private var isPresented: Bool

	/// Waits for a page asked to be shown to draw first.
	private var frameWait: Task<Void, Never>?

	/// Whether a page asked to be shown waits until it has drawn (`BrowserPageSwap`).
	private let waitsForFrame: Bool

	/// How long a page asked to be shown may take to draw before the stage stops waiting and
	/// leaves it out of sight; the host that takes it then holds the page before it instead.
	private static let longestFrameWait: Duration = .seconds(1)

	public init(
		client: BrowserSurfaceClient,
		waitsForFrame: Bool = BrowserPageSwap.isEnabled
	) {
		self.client = client
		self.tabID = nil
		self.isPresented = false
		self.frameWait = nil
		self.waitsForFrame = waitsForFrame
	}

	isolated deinit {
		frameWait?.cancel()
	}

	/// The window the stage is in, so its owner can tell its own window's events apart.
	public var window: NSWindow? { view?.window }

	/// The page kept drawing on the stage, if any.
	public var stagedTabID: BrowserCore.Tab.ID? { tabID }

	/// The view the staged page is drawing in, over the page card, which a space transition moves
	/// into place by its layer (DEV-1433).
	public var stageView: NSView? { view }

	/// Shows the staged page while a space transition moves it in (DEV-1433), whether or not it's
	/// presented: it's the page coming in, already in the window, moved by the stage's layer.
	public var isShownForTransition: Bool = false {
		didSet { view?.isShownForTransition = isShownForTransition }
	}

	/// Keeps a presented page out of sight while a space transition moves the page area, until
	/// the transition shows it where it stands (`isShownForTransition`): presented on its own, it
	/// would show at rest over the page leaving (DEV-1433).
	public var isHeldForTransition: Bool = false {
		didSet { view?.isHeldForTransition = isHeldForTransition }
	}

	/// How the staged page looks behind the Peek that comes in over it with a space transition
	/// (DEV-1536): as the page behind a Peek does at rest. Nil shows it as it is.
	public var recession: BrowserSurfaceRecession? {
		didSet { if recession != oldValue { view?.recession = recession } }
	}

	/// Asks for the staged page again when the stage is still empty (DEV-1536): the engine leaves
	/// a page where it is while its last host is still in the window, as a pane animating out is.
	public func retry() {
		guard let view, view.window != nil, let tabID, view.subviews.isEmpty else { return }
		client.stage(tabID, view)
	}

	/// Keeps a page drawing out of sight, or, presented, shows it until a host takes it.
	///
	/// A page that has only just come into the window has nothing to show yet: presented at
	/// once, as a key that slides to another space asks, the stage showed an empty page over
	/// the one still in the card. So the stage shows its page only once the page has drawn.
	public func stage(
		_ tabID: BrowserCore.Tab.ID?,
		isPresented: Bool
	) {
		let changed = self.tabID != tabID
		self.tabID = tabID
		self.isPresented = isPresented
		guard waitsForFrame else {
			view?.isPresented = isPresented
			if changed, let view { client.stage(tabID, view) }
			return
		}

		if changed, let view { client.stage(tabID, view) }
		present()
	}

	/// A stage view this controller drives, for a container that lays its stages out in AppKit,
	/// as the panes of a Split View coming in between spaces are (DEV-1529): placing them from
	/// SwiftUI would render it again on the frame a swipe starts.
	public func makeView() -> NSView {
		let view = StageView()
		view.onWindowChanged = { [weak self] in self?.apply() }
		self.view = view
		return view
	}

	fileprivate func apply() {
		guard let view, view.window != nil else { return }
		view.isShownForTransition = isShownForTransition
		view.isHeldForTransition = isHeldForTransition
		view.recession = recession
		guard waitsForFrame else {
			view.isPresented = isPresented
			client.stage(tabID, view)
			return
		}

		client.stage(tabID, view)
		present()
	}

	private func present() {
		frameWait?.cancel()
		frameWait = nil
		guard let view else { return }
		guard isPresented, let tabID, !client.hasFrame(tabID) else {
			view.isPresented = isPresented
			return
		}

		view.isPresented = false
		frameWait = Task { @MainActor [weak self] in
			let start: ContinuousClock.Instant = .now
			while !Task.isCancelled, ContinuousClock.now - start < Self.longestFrameWait {
				try? await Task.sleep(for: BrowserPageFrames.pollInterval)
				guard
					!Task.isCancelled,
					let self,
					self.isPresented,
					self.tabID == tabID,
					let view = self.view
				else { return }

				if self.client.hasFrame(tabID) {
					view.isPresented = true
					return
				}
			}
		}
	}
}

/// Where a page waits, drawing but out of sight, until a host shows it.
///
/// Place it over the page it may replace, at the same size, so the page moves across without
/// a resize. It stays transparent unless presented: a hidden view would hide the page too.
/// Presented, it shows its page until a host takes the page. A stage that leaves its window
/// takes its page out with it, which hides the page again.
public struct BrowserSurfaceStage: NSViewRepresentable {
	private let controller: BrowserSurfaceStageController

	public init(controller: BrowserSurfaceStageController) {
		self.controller = controller
	}

	public func makeNSView(context: Context) -> NSView {
		controller.makeView()
	}

	public func updateNSView(
		_ view: NSView,
		context: Context
	) {
		guard let view = view as? StageView, controller.view !== view else { return }
		controller.view = view
	}
}

/// A page out of sight takes no drags (DEV-1309). AppKit gives a drag to the front-most view
/// registered for its type whatever its opacity or `hitTest`, so a file dropped on the page card
/// went to the transparent page staged over it. The stage takes its page's drag types away while
/// it hides the page and gives them back when it shows the page or lets it go.
@MainActor
private final class StageView: NSView {
	fileprivate var onWindowChanged: (() -> Void)?
	fileprivate var isPresented: Bool = false {
		didSet {
			updateOpacity(pageCount: subviews.count)
			updateDragTypes()
		}
	}

	/// Shown for a space transition, which moves it (DEV-1433); its page takes no drags meanwhile.
	fileprivate var isShownForTransition: Bool = false {
		didSet {
			guard isShownForTransition != oldValue else { return }
			updateOpacity(pageCount: subviews.count)
		}
	}

	/// Out of sight, presented or not, while a space transition hasn't shown it yet (DEV-1433).
	fileprivate var isHeldForTransition: Bool = false {
		didSet {
			guard isHeldForTransition != oldValue else { return }
			updateOpacity(pageCount: subviews.count)
		}
	}

	/// Behind the Peek coming in over it (DEV-1536).
	fileprivate var recession: BrowserSurfaceRecession? {
		didSet {
			guard recession != oldValue else { return }
			SurfaceBlur.apply(radius: recession?.blurRadius ?? 0, to: self, eases: false)
			updateOpacity(pageCount: subviews.count)
		}
	}

	/// The drag types taken from each staged page while it's out of sight.
	private var takenDragTypes: [ObjectIdentifier: [NSPasteboard.PasteboardType]] = [:]

	/// Set once the stage is going away, from when it lets its pages go.
	private var isTornDown: Bool = false

	internal override init(frame: NSRect) {
		super.init(frame: frame)
		alphaValue = 0
		setAccessibilityElement(false)
	}

	internal required init?(coder: NSCoder) { nil }

	/// Lets its pages go, with their drag types back, before AppKit takes the view apart, and
	/// leaves its opacity alone meanwhile. A stage freed while it showed a page crashed the app
	/// later (5 Dec): `NSView`'s dealloc removed the page, the stage then set its opacity, and
	/// AppKit registered the view it was freeing in a table of its own. The next window to lay out
	/// a titlebar or a scroll edge reached the freed view there.
	isolated deinit {
		isTornDown = true
		for page in subviews {
			page.removeFromSuperview()
		}
	}

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

	internal override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		onWindowChanged?()
	}

	internal override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		updateOpacity(pageCount: subviews.count)
		updateDragTypes()
	}

	internal override func willRemoveSubview(_ subview: NSView) {
		super.willRemoveSubview(subview)
		updateOpacity(pageCount: subviews.count - 1)
		giveBackDragTypes(subview)
	}

	private func updateOpacity(pageCount: Int) {
		guard !isTornDown else { return }
		let shows: Bool = isShownForTransition || (isPresented && !isHeldForTransition)
		let opacity: CGFloat = shows && pageCount > 0 ? recession?.opacity ?? 1 : 0
		if alphaValue != opacity { alphaValue = opacity }
	}

	private func updateDragTypes() {
		for page in subviews {
			if isPresented {
				giveBackDragTypes(page)
			} else if takenDragTypes[ObjectIdentifier(page)] == nil, !page.registeredDraggedTypes.isEmpty {
				takenDragTypes[ObjectIdentifier(page)] = page.registeredDraggedTypes
				page.unregisterDraggedTypes()
			}
		}
	}

	private func giveBackDragTypes(_ page: NSView) {
		guard let types = takenDragTypes.removeValue(forKey: ObjectIdentifier(page)) else { return }
		page.registerForDraggedTypes(types)
	}
}

/// Hosts a page's AppKit view, and keeps the page's size right under a scale (DEV-1424).
///
/// Chromium reads a page's size from its view's bounds converted to the window. AppKit's
/// conversion includes the layer transform SwiftUI's `scaleEffect` puts on an ancestor, so under
/// a growing Peek card, or behind an open Peek, that size is the scaled one. Chromium uses it
/// twice:
/// - for the view a page gets when it's made, and again when a navigation to another site
///   commits (`WebContentsImpl::GetSizeForMainFrame`, then `SetSize`). That view's frame is set
///   to the scaled size inside the page's own, full-size view, and from then on only follows
///   its changes, so it stays that much smaller: a page that committed while the card was at
///   94% drew at 94% of the card, with an empty strip beside and below it.
/// - for what the page is told its size is (`sendViewBoundsInWindowToHost`), when its frame
///   changes, when it joins a window and when the window moves or resizes.
///
/// So the host looks whenever the views around it change, and for a while after: it fits such
/// a view to the page's again, and once a scale it saw has gone it has the page send its size
/// again.
@MainActor
private final class SurfaceHost: NSView {
	fileprivate var onWindowChanged: (() -> Void)?

	/// The tab whose page this host shows, nil while it's suppressed (`BrowserSurfacePages`).
	fileprivate var shownTabID: BrowserCore.Tab.ID? {
		didSet {
			// The picture is the last tab's; a page still held takes its own with it as it goes.
			if shownTabID != oldValue, heldPage == nil { removeSnapshot() }
		}
	}
	fileprivate var onAttachmentChanged: (() -> Void)?

	/// The host was seen under a scale, so its page may have taken a scaled size.
	private var wasScaled: Bool = false
	private var scaleWatch: Task<Void, Never>?
	private var scaleWatchIsFast: Bool = false
	private var fastUntil: TimeInterval = 0
	private var windowObservers: [any NSObjectProtocol] = []

	/// How long the host looks every frame after something changed, which covers an animation;
	/// a scale that stays, as on the page behind an open Peek, is then looked at a few times a
	/// second.
	private static let fastWatch: TimeInterval = 2
	private static let fastInterval: Duration = .milliseconds(16)
	private static let slowInterval: Duration = .milliseconds(250)

	internal override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)

		// A page that comes into a window with its host was out of every window, or in another.
		if let newWindow, newWindow !== window, let page = subviews.first(where: Self.isPage) {
			holdUntilDrawn(page)
		}
		if newWindow == nil { pageLeaves() }
	}

	internal override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		observeWindow()
		self.onWindowChanged?()
		self.showSnapshotIfEmpty()
		self.checkScale()
	}

	internal override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		if Self.isPage(subview) { hostedTabID = shownTabID }

		// Here the page still has the window it came from: none means it was out of every window.
		if window != nil, subview.window == nil {
			holdUntilDrawn(subview)
		} else if window != nil, Self.isPage(subview) {
			removeSnapshot()
		}

		// The child acquires its window after this callback unwinds.
		Task { @MainActor [weak self] in
			self?.onAttachmentChanged?()
			self?.checkScale()
		}
	}

	internal override func willRemoveSubview(_ subview: NSView) {
		super.willRemoveSubview(subview)
		if window != nil, Self.isPage(subview) { pageLeaves() }
		if subview === heldPage { reveal() }

		// This hook also runs during deallocation; reuse the existing weak callback.
		let callback = self.onAttachmentChanged
		Task { @MainActor in callback?() }
	}

	internal override func layout() {
		super.layout()
		if let snapshotLayer { Self.withoutAnimation { snapshotLayer.frame = bounds } }
		self.onAttachmentChanged?()
		self.checkScale()
	}

	internal override func viewDidHide() {
		super.viewDidHide()
		self.onAttachmentChanged?()
	}

	internal override func viewDidUnhide() {
		super.viewDidUnhide()
		self.onAttachmentChanged?()
	}

	/// Whether the page has drawn since it came into its window, from the engine.
	fileprivate var hasFrame: (() -> Bool)?

	/// Whether the page coming in still holds the frame it was hidden with (DEV-1539).
	fileprivate var holdsFrame: (() -> Bool)?

	/// Whether the page is loading again after it was unloaded (DEV-1539).
	fileprivate var isRestoring: (() -> Bool)?

	/// The picture of the tab's page from when it was last shown, unless another host shows it.
	fileprivate var snapshot: (() -> BrowserPageSnapshot?)?

	/// A page is about to leave the window: its tab, and the width and scale it had.
	fileprivate var onPageLeft: ((BrowserCore.Tab.ID, CGFloat, CGFloat) -> Void)?

	/// The tab of the page the host holds. `shownTabID` is already the next one as pages change.
	private var hostedTabID: BrowserCore.Tab.ID?

	/// The page kept out of sight until it has drawn, and what watches for that.
	private weak var heldPage: NSView?
	private var drawWatch: Task<Void, Never>?

	/// The page's picture, under everything in the host, and what takes it away in time.
	private var snapshotLayer: CALayer?
	private var snapshotWatch: Task<Void, Never>?

	/// How long a page is kept out of sight at most, in case its frame never tells.
	private static let longestHold: Duration = .seconds(2)

	/// PROVISIONAL (DEV-1539): how long at most with its picture in its place, and while it loads
	/// again after it was unloaded. The person can't tell a picture from a page that hangs.
	private static let longestPicturedHold: Duration = .seconds(5)
	private static let longestRestore: Duration = .seconds(15)

	/// Whether a subview is the page itself: not docked DevTools beside it, nor a page kept over
	/// it until it has drawn.
	fileprivate static func isPage(_ view: NSView) -> Bool {
		view.identifier?.rawValue != "ArxDockedDeveloperTools" && !(view is BrowserLeavingPage)
	}

	/// Whether the host has the tab's page in a window, in sight.
	fileprivate func shows(_ tabID: BrowserCore.Tab.ID) -> Bool {
		window != nil && hostedTabID == tabID && heldPage == nil && subviews.contains(where: Self.isPage)
	}

	private func pageLeaves() {
		// A page still waiting to draw has nothing worth a picture; the last one stays.
		guard
			let window,
			let hostedTabID,
			heldPage == nil,
			subviews.contains(where: Self.isPage)
		else { return }
		onPageLeft?(hostedTabID, bounds.width, window.backingScaleFactor)
	}

	/// Keeps a page coming in from outside every window transparent until it has drawn, so the
	/// card's glass ground shows instead of the page's own solid background (DEV-1536), or the
	/// page's picture when there is one (DEV-1539). Chromium gives a page that left its window a
	/// new compositor, which shows only that background until its first frame: a Peek's card
	/// coming back with its tab was an opaque gray rectangle. A transparent page still draws, as
	/// on a stage; a hidden one wouldn't. A page kept leaving over it already covers it, so
	/// without a picture it isn't held, and a page moved from another host in its window has drawn.
	private func holdUntilDrawn(_ page: NSView) {
		guard Self.isPage(page), heldPage == nil else { return }

		// A page still drawn from when it was hidden shows at once (DEV-1539).
		guard holdsFrame?() != true else { return removeSnapshot() }

		let snapshot = snapshot?()
		guard snapshot != nil || !subviews.contains(where: { $0 is BrowserLeavingPage }) else { return }

		if let snapshot { show(snapshot) }
		heldPage = page
		page.alphaValue = 0
		drawWatch = Task { @MainActor [weak self] in
			let start: ContinuousClock.Instant = .now
			while !Task.isCancelled {
				try? await Task.sleep(for: BrowserPageFrames.pollInterval)
				guard !Task.isCancelled, let self else { return }
				guard self.heldPage?.superview === self else { break }
				let restores = snapshot != nil && self.isRestoring?() == true
				let limit = snapshot == nil ? Self.longestHold : restores ? Self.longestRestore : Self.longestPicturedHold
				if ContinuousClock.now - start >= limit { break }
				if !restores, self.hasFrame?() ?? true { break }
			}
			guard !Task.isCancelled else { return }
			self?.reveal()
		}
	}

	private func reveal() {
		drawWatch?.cancel()
		drawWatch = nil
		heldPage?.alphaValue = 1
		heldPage = nil
		removeSnapshot()
	}

	/// Shows the page's picture while the host has no page yet, as when the engine hasn't opened
	/// it again; a page coming in keeps it until it has drawn.
	fileprivate func showSnapshotIfEmpty() {
		guard window != nil, shownTabID != nil, !subviews.contains(where: Self.isPage) else {
			if heldPage == nil { removeSnapshot() }
			return
		}
		guard snapshotLayer == nil, let snapshot = snapshot?() else { return }
		show(snapshot)
	}

	private func show(_ snapshot: BrowserPageSnapshot) {
		removeSnapshot()
		wantsLayer = true
		guard let layer else { return }

		let picture = CALayer()
		picture.name = Self.snapshotName
		picture.contentsGravity = .topLeft
		picture.contentsScale = snapshot.scale
		picture.masksToBounds = true
		picture.zPosition = -1
		Self.withoutAnimation {
			picture.frame = bounds
			layer.insertSublayer(picture, at: 0)
		}
		snapshotLayer = picture

		// Decoding takes a frame or two, away from the main actor; the page may be there first.
		snapshotWatch = Task { @MainActor [weak self, weak picture] in
			let image = await Task.detached(priority: .userInitiated) { snapshot.image() }.value
			guard !Task.isCancelled, let self, let picture, self.snapshotLayer === picture else { return }
			Self.withoutAnimation { picture.contents = image }

			// The page never came: its picture would pass for one that doesn't answer.
			try? await Task.sleep(for: Self.longestRestore)
			guard !Task.isCancelled, self.snapshotLayer === picture, self.heldPage == nil else { return }
			self.removeSnapshot()
		}
	}

	/// The picture's layer, for tests.
	fileprivate static let snapshotName: String = "ArxPageSnapshot"

	fileprivate func removeSnapshot() {
		snapshotWatch?.cancel()
		snapshotWatch = nil
		snapshotLayer?.removeFromSuperlayer()
		snapshotLayer = nil
	}

	private static func withoutAnimation(_ change: () -> Void) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		change()
		CATransaction.commit()
	}

	/// Whether something above the host scales it in its window.
	fileprivate var isScaled: Bool {
		let size = convert(bounds, to: nil).size
		return abs(size.width - bounds.width) > 0.01 || abs(size.height - bounds.height) > 0.01
	}

	/// Looks for a scale now and for a while after, as when the views around the host changed.
	fileprivate func checkScale() {
		guard window != nil, !subviews.isEmpty else {
			stopWatchingScale()
			return
		}

		fastUntil = ProcessInfo.processInfo.systemUptime + Self.fastWatch
		lookAtScale()
	}

	private func lookAtScale() {
		guard window != nil, !subviews.isEmpty else {
			stopWatchingScale()
			return
		}

		subviews.forEach { Self.fitContents(of: $0) }
		if isScaled {
			wasScaled = true
			watchScale(fast: ProcessInfo.processInfo.systemUptime < fastUntil)
			return
		}

		stopWatchingScale()
		guard wasScaled else { return }
		wasScaled = false
		subviews.forEach(Self.sendSizeAgain)
	}

	/// Inside a page's view, a view at its corner that resizes with it in both directions fills
	/// it, as Chromium lays out the page's contents; one that doesn't was sized under a scale.
	private static func fitContents(of page: NSView) {
		for view in page.subviews {
			guard
				view.autoresizingMask.contains([.width, .height]),
				view.frame.origin == .zero,
				view.frame.size != page.bounds.size
			else { continue }

			view.frame = page.bounds
		}
	}

	/// Chromium's page view sends its bounds in the window from `setFrameSize`, whether or not
	/// the size changed; the same size is no change to any other view.
	private static func sendSizeAgain(_ view: NSView) {
		view.setFrameSize(view.frame.size)
		view.subviews.forEach(sendSizeAgain)
	}

	private func watchScale(fast: Bool) {
		if scaleWatch != nil, scaleWatchIsFast == fast { return }

		scaleWatch?.cancel()
		scaleWatchIsFast = fast
		let interval: Duration = fast ? Self.fastInterval : Self.slowInterval
		scaleWatch = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: interval)
				guard !Task.isCancelled, let self else { return }
				self.lookAtScale()
			}
		}
	}

	private func stopWatchingScale() {
		scaleWatch?.cancel()
		scaleWatch = nil
	}

	/// A page sends its size again by itself when its window moves or resizes, scaled or not.
	private func observeWindow() {
		windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
		windowObservers = []
		guard let window else {
			stopWatchingScale()
			return
		}

		for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
			let observer = NotificationCenter.default.addObserver(
				forName: name,
				object: window,
				queue: .main
			) { [weak self] _ in
				MainActor.assumeIsolated { self?.checkScale() }
			}
			windowObservers.append(observer)
		}
	}

	/// Called as the host is dismantled.
	fileprivate func stopObserving() {
		// A page that never drew here has nothing to picture as it goes.
		if heldPage != nil { hostedTabID = nil }
		reveal()
		stopWatchingScale()
		windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
		windowObservers = []
	}
}

/// Hears, with its tab, that a host has handed its page on.
public typealias BrowserSurfaceYieldHandler = @MainActor (BrowserCore.Tab.ID) -> Void

/// Scales the blur of the pages it's handed, a frame at a time and without SwiftUI: `fraction`
/// sets each page's filter to its radius times the fraction at once, with no easing. A pinch
/// closing a Peek sets it on every frame, so the page behind clears as the fingers close
/// (29 Nov 2026).
@MainActor
public final class BrowserSurfaceBlurFader {
	private struct Host {
		weak var view: NSView?
		var radius: CGFloat
		var owner: UUID?
	}

	/// The Peek being pinched: only the pages behind it follow `fraction`, and the pages behind
	/// other panes' Peeks keep their blur (DEV-1536). Nil scales every page.
	public var owner: UUID? {
		didSet {
			guard owner != oldValue, fraction != 1 else { return }
			apply()
		}
	}

	/// 1 is each page's full radius, 0 sharp.
	public var fraction: CGFloat {
		didSet {
			guard fraction != oldValue else { return }
			apply()
		}
	}

	private var hosts: [ObjectIdentifier: Host] = [:]

	public init(fraction: CGFloat = 1) {
		self.fraction = fraction
	}

	/// How many pages it blurs now, for tests.
	public var pageCount: Int {
		hosts.values.filter { $0.view != nil && $0.radius > 0 }.count
	}

	fileprivate func register(
		_ view: NSView,
		radius: CGFloat,
		owner: UUID? = nil
	) {
		let id = ObjectIdentifier(view)
		let previous = hosts[id]?.radius
		let host = Host(view: view, radius: radius, owner: owner)
		hosts[id] = radius > 0 ? host : nil
		let shown: CGFloat = radius > 0 ? self.radius(of: host) : 0
		SurfaceBlur.apply(radius: shown, to: view, eases: previous.map { $0 != radius } ?? true)
	}

	private func apply() {
		hosts = hosts.filter { $0.value.view != nil }
		for host in hosts.values {
			guard let view = host.view else { continue }
			SurfaceBlur.apply(radius: radius(of: host), to: view, eases: false)
		}
	}

	private func radius(of host: Host) -> CGFloat {
		let follows: Bool = owner == nil || host.owner == nil || host.owner == owner
		return Self.radius(host.radius, fraction: follows ? fraction : 1)
	}

	/// The filter stays on, barely, at a fraction of 0, so fingers that close and open again
	/// don't rebuild the page's filters; it goes once the page stops blurring at all.
	private static func radius(
		_ radius: CGFloat,
		fraction: CGFloat
	) -> CGFloat {
		max(radius * fraction, 0.01)
	}
}

/// How a page looks behind a Peek, for a page a space transition brings in (DEV-1536). The
/// transition scales it back itself, with its layer.
public struct BrowserSurfaceRecession: Equatable, Sendable {
	public var opacity: CGFloat
	public var blurRadius: CGFloat

	public init(
		opacity: CGFloat,
		blurRadius: CGFloat
	) {
		self.opacity = opacity
		self.blurRadius = blurRadius
	}

	/// Blurs a layer as a page behind a Peek is, such as a picture of its header.
	@MainActor
	public static func blur(
		_ layer: CALayer,
		radius: CGFloat
	) {
		SurfaceBlur.apply(radius: radius, to: layer, eases: false)
	}
}

/// Blurs the page itself (25 Nov 2026), as behind an open Peek: a Gaussian filter on the host's own
/// layer, which reaches the engine's page where SwiftUI's `blur` and a backdrop layer above it
/// don't. Core Animation's `gaussianBlur` filter is private; where it's missing, as on a future
/// macOS, the page stays sharp.
@MainActor
private enum SurfaceBlur {
	private static let filterName: String = "arxSurfaceBlur"
	private static let animationKey: String = "arxSurfaceBlurRadius"

	/// As AppUI's `BrowserPeekMotion.blurDuration`, which eases the SwiftUI content around the page.
	private static let easeDuration: TimeInterval = 0.35

	/// `easesIn`: how long a sharp page takes to blur, as a closing Peek's does (DEV-1509); nil
	/// blurs it at once. `easesOut`: a blurred page eases into focus instead of sharpening at
	/// once, as a Peek's page does once it has loaded.
	static func apply(
		radius: CGFloat,
		to view: NSView,
		eases: Bool = true,
		easesIn: TimeInterval? = nil,
		easesOut: Bool = false
	) {
		view.wantsLayer = true
		guard let layer = view.layer else { return }
		apply(radius: radius, to: layer, eases: eases, easesIn: easesIn, easesOut: easesOut)
	}

	static func apply(
		radius: CGFloat,
		to layer: CALayer,
		eases: Bool = true,
		easesIn: TimeInterval? = nil,
		easesOut: Bool = false
	) {
		let current = (layer.filters?.first { ($0 as? NSObject)?.value(forKey: "name") as? String == filterName } as? NSObject)
		let currentRadius = (current?.value(forKey: "inputRadius") as? CGFloat) ?? 0
		guard currentRadius != radius else { return }

		if radius <= 0 {
			// Into focus, then the filter goes, unless the page blurred again meanwhile.
			if easesOut, eases, current != nil, currentRadius > 0 {
				let keyPath = "filters.\(filterName).inputRadius"
				let animation = CABasicAnimation(keyPath: keyPath)
				animation.fromValue = layer.presentation()?.value(forKeyPath: keyPath) ?? currentRadius
				animation.toValue = 0
				animation.duration = easeDuration
				animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
				CATransaction.begin()
				CATransaction.setCompletionBlock { [weak layer] in
					MainActor.assumeIsolated {
						guard let layer, (layer.value(forKeyPath: keyPath) as? CGFloat ?? 0) <= 0 else { return }
						layer.filters = layer.filters?.filter { ($0 as? NSObject)?.value(forKey: "name") as? String != filterName }
					}
				}
				layer.setValue(0, forKeyPath: keyPath)
				layer.add(animation, forKey: animationKey)
				CATransaction.commit()
				return
			}
			layer.removeAnimation(forKey: animationKey)
			layer.filters = layer.filters?.filter { ($0 as? NSObject)?.value(forKey: "name") as? String != filterName }
			return
		}

		// From one blur to another, as when the Peek over the page finishes loading (DEV-1424),
		// the radius eases: the same filter, animated by the render server for that moment only.
		if eases, current != nil, currentRadius > 0 {
			let keyPath = "filters.\(filterName).inputRadius"
			let animation = CABasicAnimation(keyPath: keyPath)
			animation.fromValue = layer.presentation()?.value(forKeyPath: keyPath) ?? currentRadius
			animation.toValue = radius
			animation.duration = easeDuration
			animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
			layer.setValue(radius, forKeyPath: keyPath)
			layer.add(animation, forKey: animationKey)
			return
		}
		let filter = current ?? make()
		guard let filter else { return }

		// Stepped a frame at a time, as under a pinch: the radius is set, never eased.
		if current != nil {
			layer.removeAnimation(forKey: animationKey)
			layer.setValue(radius, forKeyPath: "filters.\(filterName).inputRadius")
			return
		}

		filter.setValue(radius, forKey: "inputRadius")
		var filters = (layer.filters ?? []).filter { ($0 as? NSObject)?.value(forKey: "name") as? String != filterName }
		filters.append(filter)
		layer.filters = filters

		// From sharp, as a closing Peek's page blurs on its way out (DEV-1509).
		if let easesIn, easesIn > 0 {
			let animation = CABasicAnimation(keyPath: "filters.\(filterName).inputRadius")
			animation.fromValue = 0
			animation.toValue = radius
			animation.duration = easesIn
			animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
			layer.add(animation, forKey: animationKey)
		}
	}

	private static func make() -> NSObject? {
		guard
			let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
			filterClass.responds(to: NSSelectorFromString("filterWithType:")),
			let filter = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?
				.takeUnretainedValue() as? NSObject
		else { return nil }

		filter.setValue(filterName, forKey: "name")
		filter.setValue(true, forKey: "inputNormalizeEdges")
		return filter
	}
}

extension EnvironmentValues {
	/// How far the page is blurred, in points; 0 keeps it sharp. The page behind an open Peek
	/// sets it (25 Nov 2026).
	@Entry
	public var browserSurfaceBlurRadius: CGFloat = 0

	/// Scales `browserSurfaceBlurRadius` frame by frame without rendering the page's views again,
	/// as a pinch closing a Peek clears the blur behind it (29 Nov 2026). Nil keeps the radius.
	@Entry
	public var browserSurfaceBlurFader: BrowserSurfaceBlurFader? = nil

	/// The Peek the page is behind, whose pinch alone clears its blur (DEV-1536).
	@Entry
	public var browserSurfaceBlurOwner: UUID? = nil

	/// How long a sharp page takes to reach `browserSurfaceBlurRadius`, as a closing Peek's page
	/// does (DEV-1509); nil blurs it at once, as the page behind a Peek does.
	@Entry
	public var browserSurfaceBlurEaseIn: TimeInterval? = nil

	/// Whether a blurred page eases into focus, as a Peek's page does once it has loaded
	/// (12 Dec 2026), instead of sharpening at once, as the page behind a Peek does.
	@Entry
	public var browserSurfaceBlurEasesOut: Bool = false

	/// Temporarily return a native page to another explicit host without replacing its session.
	@Entry
	public var suppressedBrowserTabs: Set<BrowserCore.Tab.ID> = []

	/// Hears that a host handing its page to another (`yieldingBrowserTabs`) no longer holds it.
	@Entry
	public var browserSurfaceYielded: BrowserSurfaceYieldHandler? = nil

	/// Pages this host is handing to another host in the same window, as a Peek's card hands its
	/// page to the tab it becomes (29 Nov 2026). The host neither attaches nor detaches them, so
	/// the page moves straight across to the host that attaches it, at the same size.
	@Entry
	public var yieldingBrowserTabs: Set<BrowserCore.Tab.ID> = []

	@Entry
	public var browserSurfaceIsInteractive: Bool = true

	@Entry
	public var browserUnhandledEscape: BrowserUnhandledEscapeHandler? = nil

	@Entry
	public var browserSurfaceVisibilityObserver: BrowserSurfaceVisibilityObserver? = nil

	/// Whether the viewer's first pane keeps one page host whichever pane it shows, so another
	/// space's page goes into the same host (`BrowserPageSwap`).
	@Entry
	public var browserPageSwapKeepsHost: Bool = BrowserPageSwap.isEnabled
}

/// The pages a part of a window shows, for a space transition that draws them elsewhere
/// (DEV-1433): each page host under a view, with its tab and where it is.
@MainActor
public enum BrowserSurfacePages {
	public struct Page {
		public var tabID: BrowserCore.Tab.ID

		/// The host's view, which holds the page's native view.
		public weak var view: NSView?

		/// Where the host is, in the view the frames were asked for.
		public var frame: CGRect

		public init(
			tabID: BrowserCore.Tab.ID,
			view: NSView?,
			frame: CGRect
		) {
			self.tabID = tabID
			self.view = view
			self.frame = frame
		}
	}

	/// The page hosts under `root` that show a page and aren't hidden, back to front, with their
	/// frames in `space`. `includesTransparent` counts those under a view drawn at no opacity too,
	/// such as content waiting out of sight to move in with a space transition.
	public static func pages(
		under root: NSView,
		in space: NSView,
		includesTransparent: Bool = false
	) -> [Page] {
		var pages: [Page] = []
		collect(root, space: space, includesTransparent: includesTransparent, into: &pages)
		return pages
	}

	private static func collect(
		_ view: NSView,
		space: NSView,
		includesTransparent: Bool,
		into pages: inout [Page]
	) {
		guard !view.isHidden, includesTransparent || view.alphaValue > 0.01 else { return }
		if let host = view as? SurfaceHost {
			if let tabID = host.shownTabID {
				pages.append(.init(tabID: tabID, view: host, frame: host.convert(host.bounds, to: space)))
			}
			return
		}
		for subview in view.subviews { collect(subview, space: space, includesTransparent: includesTransparent, into: &pages) }
	}
}
