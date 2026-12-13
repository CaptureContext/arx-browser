import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import CommandBarFeature
import SwiftUI
import _ComposableArchitecture

/// Page PiP's floating window (DEV-950, DEV-1105): Little Arx's window around a tab's live page,
/// with Return to Tab where the window's buttons would be. It floats over other apps and
/// full-screen apps, joins every macOS desktop Space as video PiP does, and rests at a screen
/// corner 16 points inside its visible frame. Dragging its header moves it; let go, it's thrown
/// to the nearest corner where its velocity carries it (``PagePictureInPictureMotion``). It
/// takes clicks and the keyboard without bringing Arx's other windows forward.
@MainActor
internal final class PagePictureInPicturePanel: NSPanel, PagePictureInPictureMoving {
	/// The header and a page of at least 334 × 156: the header's controls, Return to Tab, Back,
	/// Forward, the URL bar with its profile and actions, Minimize and Close, need 332 points.
	internal static let minimumSize: NSSize = .init(
		width: 334,
		height: 156 + BrowserMetrics.LittleArx.toolbarHeight + BrowserMetrics.LittleArx.pageInset
	)
	internal static let defaultSize: NSSize = .init(
		width: 480,
		height: 300 + BrowserMetrics.LittleArx.toolbarHeight + BrowserMetrics.LittleArx.pageInset
	)

	/// Little Arx's window corners, concentric with its page's.
	internal static let cornerRadius: CGFloat = BrowserMetrics.LittleArx.cornerRadius

	/// Its window identifier, which the app menu's commands skip: it holds a page, not a
	/// browser window.
	internal static let identifier: String = "page-picture-in-picture"

	/// Page PiP follows the person onto every Space, other apps' full-screen ones included, as
	/// video PiP does (DEV-852). Little Arx takes it while it's Page PiP (DEV-1112), and only then
	/// (DEV-1227).
	internal static let collectionBehavior: NSWindow.CollectionBehavior = [
		.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications,
	]

	/// The site whose size the window remembers.
	internal let siteKey: String?

	/// Drags, throws and settles the window at its corners.
	internal private(set) var pictureInPictureMover: PagePictureInPictureMover?

	/// A drag from the header's controls moves the window too, as Little Arx's does (DEV-1247).
	private var controlDrag = WindowControlDrag()

	internal init(
		contentSize: NSSize,
		on screen: NSScreen?,
		siteKey: String?,
		corner: PagePictureInPictureMotion.Corner = PagePictureInPictureMotion.rememberedCorner()
	) {
		self.siteKey = siteKey
		let visible = (screen ?? NSScreen.main)?.visibleFrame ?? .init(x: 0, y: 0, width: 1280, height: 800)
		let size = Self.fitted(contentSize, in: visible)
		super.init(
			contentRect: .init(
				origin: PagePictureInPictureMotion.origin(of: corner, size: size, in: visible),
				size: size
			),
			styleMask: [.borderless, .resizable, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		self.isReleasedWhenClosed = false
		self.isFloatingPanel = true
		self.hidesOnDeactivate = false
		self.becomesKeyOnlyIfNeeded = false
		self.level = .floating
		self.collectionBehavior = Self.collectionBehavior
		self.minSize = Self.minimumSize
		self.isOpaque = false
		self.backgroundColor = .clear
		self.hasShadow = true
		self.isMovableByWindowBackground = false
		self.animationBehavior = .utilityWindow
		self.pictureInPictureMover = .init(window: self, corner: corner)
	}

	/// Two-finger moves and pinches over the header (DEV-1342).
	private let gestures = PagePictureInPictureGestures()

	internal override var canBecomeKey: Bool { true }
	internal override var canBecomeMain: Bool { false }

	internal override func sendEvent(_ event: NSEvent) {
		// Two fingers over the header move or resize the window (DEV-1342).
		if gestures.handle(
			event,
			in: self,
			mover: pictureInPictureMover,
			headerHeight: BrowserMetrics.LittleArx.toolbarHeight
		) { return }

		let handles = controlDrag.filter(
			event,
			in: self,
			header: .init(
				height: BrowserMetrics.LittleArx.toolbarHeight,
				sideBand: PagePictureInPictureResize.sideBand,
				topBand: PagePictureInPictureResize.band
			),
			send: { super.sendEvent($0) },
			move: { [pictureInPictureMover] event, start in pictureInPictureMover?.track(event, from: start) }
		)
		if handles { super.sendEvent(event) }
	}

	internal override func close() {
		pictureInPictureMover?.invalidate()
		pictureInPictureMover = nil
		super.close()
	}

	/// Shows `content` in the window, with the window's minimum size as its own. A plain hosting
	/// view publishes its content's minimum instead, which is only the header's: a resize could
	/// then shrink the window to its header and the page to nothing.
	internal func show(_ content: some View) {
		contentView = BrowserHostingView(rootView: content, minimumSize: Self.minimumSize)
	}

	/// The size within the screen: at least the minimum, at most 80% of each side.
	internal static func fitted(
		_ size: NSSize,
		in visible: NSRect
	) -> NSSize {
		.init(
			width: min(max(size.width, minimumSize.width), max(minimumSize.width, visible.width * 0.8)),
			height: min(max(size.height, minimumSize.height), max(minimumSize.height, visible.height * 0.8))
		)
	}
}

/// Page PiP's window content, reading the store for the floating tab.
internal struct PagePictureInPictureContent: View {
	internal let store: StoreOf<AppFeature>
	internal let tabID: BrowserCore.Tab.ID
	internal let windowID: UUID
	internal let surface: BrowserSurfaceClient

	internal var body: some View {
		let navigation = store.pagePictureInPicture?.navigation ?? .init()
		let commandBar = store.pagePictureInPictureCommandBar
		PagePictureInPictureView(
			tabID: tabID,
			surface: surface,
			url: navigation.url,
			isLoading: navigation.isLoading,
			profiles: store.state.pagePictureInPictureProfiles(),
			onSelectProfile: { store.send(.pictureInPicture(.ui(.pagePictureInPictureSelectProfile($0)))) },
			// The tab's space instead of its profile, where it has one (DEV-1184).
			spaces: PagePictureInPictureSpacesFeatureFlag.isOn() ? store.state.pagePictureInPictureSpaces() : nil,
			onSelectSpace: { store.send(.pictureInPicture(.ui(.pagePictureInPictureMoveToSpace($0)))) },
			onReturnToTab: { store.send(.pictureInPicture(.ui(.closePagePictureInPicture(focusesTab: true)))) },
			// The page goes back to its tab, which isn't shown (Max, 29 November).
			onMinimize: { store.send(.pictureInPicture(.ui(.minimizePagePictureInPicture))) },
			onCloseTab: { store.send(.pictureInPicture(.ui(.closePagePictureInPictureTab))) },
			onBack: navigation.canGoBack ? { store.send(.pictureInPicture(.ui(.pagePictureInPictureBack))) } : nil,
			onForward: navigation.canGoForward ? { store.send(.pictureInPicture(.ui(.pagePictureInPictureForward))) } : nil,
			// Its address edits as the main window's (DEV-1124).
			onActivate: PagePictureInPictureAddressFeatureFlag.isOn()
			? { store.send(.pictureInPicture(.ui(.editPagePictureInPictureAddress))) }
			: nil,
			onCopy: { store.send(.pictureInPicture(.ui(.copyPagePictureInPictureURL))) },
			// The agent indicator, its Stop, and the link toast stay with the page.
			notice: pageNotices(store: store, windowID: windowID).content(tabID),
			// The page's media visibility follows it, so automatic PiP doesn't take a floating
			// video for a hidden one. Reported for the window it left, which Arx keeps.
			onVisibility: { store.send(.appMedia(.event(.mediaSurfaceVisibility(windowID, $0)))) }
		)

		// Over the URL bar, as the main window edits its address.
		.commandBarPresentation(
			isPresented: commandBar.isPresented,
			anchoredToURL: true,
			urlFieldText: commandBar.query,
			urlFieldShowsAgentHint: commandBar.showsAgentHint,
			onDismiss: { store.send(.pagePictureInPictureCommandBar(.ui(.dismissed))) }
		) { maximumHeight in
			CommandBarView(
				store: store.scope(state: \.pagePictureInPictureCommandBar, action: \.pagePictureInPictureCommandBar),
				style: .urlField,
				maximumResultsHeight: maximumHeight
			)
		}

		// Moving the tab to another profile's space asks over the page first (DEV-1184).
		.profileMoveConfirmationOverlay(
			store.state.pagePictureInPictureProfileMoveConfirmation(),
			onCancel: { store.send(.pictureInPicture(.ui(.cancelPagePictureInPictureSpaceMove))) },
			onConfirm: { store.send(.pictureInPicture(.ui(.confirmPagePictureInPictureSpaceMove))) }
		)
		.browserChromeAppearance(store.settings.chromeAppearance)
		.browserWindowMaterials(store.settings.windowMaterials)

		// The profile's Show Full URL, as Little Arx's address shows it.
		.environment(\.showsFullURL, profile?.showsWholeURL ?? false)
	}

	/// The profile the tab's page belongs to, as Little Arx's profile picker shows it: a space's
	/// tab, a private window's, Little Arx's or a Peek's.
	private var profile: BrowserCore.Profile? {
		let window = windowID == store.main.id ? store.main : store.windows[id: windowID]
		let tab = store.workspace.tabs[id: tabID]
		?? window?.sidebar.organization.tabs[id: tabID]
		?? store.littleWindows.first { $0.tab.id == tabID }?.tab
		?? store.peeks.first { $0.tab.id == tabID }?.tab
		guard let profileID = tab?.profileID else { return nil }

		return store.workspace.profiles[id: profileID]
		?? window?.sidebar.organization.profiles[id: profileID]
	}
}

/// What Page PiP's window shows (DEV-1105): Little Arx's window, its header with Return to Tab
/// where the window's buttons would be, Back and Forward, the space picker (DEV-1184) or Little
/// Arx's profile picker, and no "Open in", above the page in Little Arx's card. The header is
/// outside the page, which keeps every click; while the pointer is away it fades with the window
/// around the page, which stays where it is (DEV-1389).
internal struct PagePictureInPictureView: View {
	/// `ARX_TRANSPARENT_PAGES` (DEV-1505), read once: it waits for a relaunch.
	private static let transparentPages: Bool = FeatureFlag.transparentPages.isOn()

	internal let tabID: BrowserCore.Tab.ID
	internal let surface: BrowserSurfaceClient
	internal let url: URL?
	internal let isLoading: Bool
	internal let profiles: (options: [LittleWindowProfilePicker.Option], current: BrowserCore.Profile.ID?)
	internal let onSelectProfile: (BrowserCore.Profile.ID) -> Void

	/// The space picker in the profile picker's place (DEV-1184); `nil` keeps the profile picker:
	/// with the feature flag off, or for a page that has no space.
	internal var spaces: (options: [PagePictureInPictureSpacePicker.Option], current: Space.ID?)? = nil
	internal var onSelectSpace: (Space.ID) -> Void = { _ in }
	internal let onReturnToTab: () -> Void

	/// Closes the window and leaves the page in its tab, without showing the tab.
	internal var onMinimize: (() -> Void)? = nil

	/// Closes the window and its tab (DEV-1345).
	internal var onCloseTab: (() -> Void)? = nil
	internal let onBack: (() -> Void)?
	internal let onForward: (() -> Void)?

	/// Edits the address on a click (DEV-1124); `nil` while the feature flag is off.
	internal var onActivate: (() -> Void)? = nil
	internal let onCopy: () -> Void
	internal let notice: AnyView?
	internal let onVisibility: @MainActor @Sendable (BrowserSurfaceVisibility) -> Void

	/// The window opens as the page alone: the header shows once the pointer is over it, and
	/// the tracker says at once when it already is (29 Nov 2026).
	@State
	private var isPointerInside: Bool = false

	@State
	private var showsHeader: Bool = PagePictureInPictureHeaderVisibility.isAlwaysShown

	/// How far the page sits above its place while the header is hidden: up to the edge at a top
	/// corner, so no empty strip stays above it (#7). Changes with `showsHeader`, in its animation.
	@State
	private var pageLift: CGFloat = 0

	@State
	private var hideTask: Task<Void, Never>?

	@State
	private var window: NSWindow?

	internal var body: some View {
		ZStack(alignment: .top) {
			// Little Arx's window around the page: its header above the page and a thin frame
			// around it. While the pointer is away the frame closes onto the page, which stays
			// where it was, and the header slides down behind it; it opens out again from the
			// page to the window, with no fade (DEV-1389).
			ZStack(alignment: .top) {
				BrowserChromeBackground(textured: true, isTranslucent: TranslucentChrome.isEnabledForThisLaunch)
				header
					.offset(y: showsHeader ? 0 : BrowserMetrics.LittleArx.toolbarHeight)
					.allowsHitTesting(showsHeader)
			}
			.clipShape(PagePictureInPictureChromeShape(progress: showsHeader ? 1 : 0, lift: pageLift))
			// While the header is hidden at a top corner, the page rises by `pageLift` and keeps its
			// size (#7).
			VStack(spacing: 0) {
				Color.clear
					.frame(height: BrowserMetrics.LittleArx.toolbarHeight - pageLift)
					.allowsHitTesting(false)
				ZStack(alignment: .top) {
					BrowserSurface(tabID: tabID, client: surface)
						// A transparent page (DEV-1505) lets the card's see-through ground through,
						// as in the main window: the solid ground under it made PiP opaque.
						.browserTransparentPage(Self.transparentPages)
					if let notice {
						notice
					}
				}
				.browserPageCard(cornerRadius: BrowserMetrics.LittleArx.pageCornerRadius)
				.padding(.horizontal, BrowserMetrics.LittleArx.pageInset)
				.padding(.bottom, BrowserMetrics.LittleArx.pageInset + pageLift)
			}
		}
		.background {
			PagePictureInPicturePointerTracker(onChange: { isPointerInside = $0 }, onWindow: { window = $0 })
		}
		.onChange(of: isPointerInside, initial: true) { _, inside in pointerMoved(inside: inside) }
		#if DEBUG
		// The top-edge smoke hides and shows the header as the pointer would (#7).
		.onReceive(NotificationCenter.default.publisher(for: PagePictureInPictureHeaderVisibility.smokeRequest)) { note in
			guard let window, note.object as? NSWindow === window, let shows = note.userInfo?["shows"] as? Bool
			else { return }

			pointerMoved(inside: shows, honoursSmokes: false)
		}
		#endif
		.clipShape(.rect(cornerRadius: PagePictureInPicturePanel.cornerRadius, style: .continuous))
		.environment(\.browserSurfaceVisibilityObserver, .init(report: onVisibility))
		.ignoresSafeArea()
	}
}

extension PagePictureInPictureView {
	private var header: some View {
		PagePictureInPictureHeader(
			url: url,
			isLoading: isLoading,
			onReturnToTab: onReturnToTab,
			onMinimize: onMinimize,
			onCloseTab: onCloseTab,
			onBack: onBack,
			onForward: onForward,
			onActivate: onActivate,
			onCopy: onCopy,
			profilePicker: {
				if let spaces {
					PagePictureInPictureSpacePicker(
						options: spaces.options,
						currentID: spaces.current,
						onSelect: onSelectSpace
					)
				} else {
					LittleWindowProfilePicker(
						options: profiles.options,
						currentID: profiles.current,
						onSelect: onSelectProfile
					)
				}
			},
			dragArea: { PagePictureInPictureDragArea() }
		)
	}
}

/// Page PiP's chrome, from the page card's frame and corners (`progress` 0) out to the whole
/// window and its corners (1). The header and the frame show through it, so they open out of
/// the page as it grows rather than fading in (DEV-1389). `lift` moves it up with the page, which
/// rises to a top edge while the header is hidden (#7).
internal struct PagePictureInPictureChromeShape: Shape {
	internal var progress: CGFloat
	internal var lift: CGFloat = 0

	internal var animatableData: AnimatablePair<CGFloat, CGFloat> {
		get { .init(progress, lift) }
		set {
			progress = newValue.first
			lift = newValue.second
		}
	}

	internal func path(in rect: CGRect) -> Path {
		let metrics = BrowserMetrics.LittleArx.self
		let closed = 1 - min(max(progress, 0), 1)
		let side = metrics.pageInset * closed
		let top = metrics.toolbarHeight * closed
		let frame = CGRect(
			x: rect.minX + side,
			y: rect.minY + top - lift,
			width: max(rect.width - 2 * side, 0),
			height: max(rect.height - top - side, 0)
		)
		let radius = metrics.cornerRadius - (metrics.cornerRadius - metrics.pageCornerRadius) * closed
		return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame)
	}
}

extension PagePictureInPictureView {
	/// Shows the header at once as the pointer comes in, and hides it a moment after it leaves.
	/// At a top corner the page moves up to the edge as the header hides and back down as it
	/// shows, in the same animation (#7). Smokes keep it shown: their clicks don't move the
	/// pointer.
	fileprivate func pointerMoved(
		inside: Bool,
		honoursSmokes: Bool = true
	) {
		hideTask?.cancel()
		guard !inside, !honoursSmokes || !PagePictureInPictureHeaderVisibility.isAlwaysShown else {
			withAnimation(.smooth(duration: 0.3)) {
				showsHeader = true
				pageLift = 0
			} completion: { refreshShadow() }
			return
		}
		hideTask = Task { @MainActor in
			try? await Task.sleep(for: .seconds(BrowserMetrics.PagePictureInPictureChrome.hideDelay))
			guard !Task.isCancelled else { return }
			let lift = hiddenHeaderPageLift
			withAnimation(.smooth(duration: 0.3)) {
				showsHeader = false
				pageLift = lift
			} completion: { refreshShadow() }
		}
	}

	/// How far the page rises while the header is hidden, from the corner the window rests at, or
	/// settles towards, on the screen it's on (#7).
	private var hiddenHeaderPageLift: CGFloat {
		guard
			let window,
			let mover = (window as? any PagePictureInPictureMoving)?.pictureInPictureMover,
			let area = PagePictureInPictureMotion.area(
				for: .init(x: window.frame.midX, y: window.frame.midY),
				in: NSScreen.screens.map(\.visibleFrame)
			)
		else { return 0 }

		return PagePictureInPictureMotion.pageLift(
			corner: mover.corner,
			windowHeight: window.frame.height,
			area: area,
			headerHeight: BrowserMetrics.LittleArx.toolbarHeight,
			pageInset: BrowserMetrics.LittleArx.pageInset
		)
	}
}

extension PagePictureInPictureView {
	/// The window's shadow follows what it shows: the whole window with its header, or the page
	/// alone.
	fileprivate func refreshShadow() {
		window?.invalidateShadow()
	}
}

/// Whether Page PiP's header stays shown whatever the pointer does: in the smokes, which click it
/// with events of their own.
internal enum PagePictureInPictureHeaderVisibility {
	internal static let isAlwaysShown: Bool = ProcessInfo.processInfo.environment.keys.contains { name in
		name.hasPrefix("ARX_") && name.hasSuffix("_SMOKE")
	}

	#if DEBUG
	/// Posted with the window as its object and `shows` in its user info: the header shows, or
	/// hides after its delay, as when the pointer comes in or leaves (the top-edge smoke, #7).
	internal static let smokeRequest: Notification.Name = .init("ArxPagePictureSmokeHeader")
	#endif
}

/// Reports the pointer entering and leaving Page PiP's window, also while the window isn't key,
/// as it floats over another app. It takes no clicks.
internal struct PagePictureInPicturePointerTracker: NSViewRepresentable {
	internal let onChange: @MainActor (Bool) -> Void

	/// The window it's in, once it's in one.
	internal var onWindow: @MainActor (NSWindow?) -> Void = { _ in }

	internal func makeNSView(context: Context) -> TrackerView {
		TrackerView(onChange: onChange)
	}

	internal func updateNSView(
		_ view: TrackerView,
		context: Context
	) {
		view.onChange = onChange
		view.onWindow = onWindow
	}

	internal final class TrackerView: NSView {
		internal var onChange: @MainActor (Bool) -> Void
		internal var onWindow: @MainActor (NSWindow?) -> Void = { _ in }

		internal override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			let window = window
			DispatchQueue.main.async { [weak self] in
				self?.onWindow(window)

				// Entered and exited events only say what changes: a window that opens under
				// the pointer says so itself.
				if let window { self?.onChange(window.frame.contains(NSEvent.mouseLocation)) }
			}
		}

		internal init(onChange: @escaping @MainActor (Bool) -> Void) {
			self.onChange = onChange
			super.init(frame: .zero)
		}

		@available(*, unavailable)
		internal required init?(coder: NSCoder) {
			fatalError("init(coder:) is not supported")
		}

		internal override func updateTrackingAreas() {
			super.updateTrackingAreas()
			for area in trackingAreas { removeTrackingArea(area) }
			addTrackingArea(NSTrackingArea(
				rect: .zero,
				options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
				owner: self
			))
		}

		internal override func mouseEntered(with event: NSEvent) { onChange(true) }
		internal override func mouseExited(with event: NSEvent) { onChange(false) }
		internal override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}

/// Where a drag moves Page PiP's window and throws it to a corner.
internal struct PagePictureInPictureDragArea: NSViewRepresentable {
	internal func makeNSView(context: Context) -> DragView { DragView() }

	internal func updateNSView(
		_ view: DragView,
		context: Context
	) {}

	internal final class DragView: NSView {
		internal override var mouseDownCanMoveWindow: Bool { false }

		internal override func mouseDown(with event: NSEvent) {
			let mover = (window as? any PagePictureInPictureMoving)?.pictureInPictureMover

			// The top edge, top corners and the sides beside the header resize, as the other
			// edges do (DEV-1342, DEV-1394); then the window settles in its corner, as after any
			// resize.
			if let window, let edge = resizeEdge(at: event.locationInWindow, in: window) {
				edge.track(event, in: window)
				mover?.settle(velocity: .zero)
				return
			}
			mover?.track(event)
		}

		internal override func resetCursorRects() {
			super.resetCursorRects()
			guard let window else { return }

			let rects = PagePictureInPictureResize.cursorRects(
				windowWidth: window.frame.width,
				windowHeight: window.contentView.map { $0.bounds.height } ?? window.frame.height,
				headerHeight: bounds.height,
				in: bounds,
				convert: { [unowned self] rect in convert(rect, from: nil) }
			)
			for (rect, edge) in rects {
				addCursorRect(rect, cursor: edge.cursor)
			}
		}

		internal override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			window?.invalidateCursorRects(for: self)
		}

		internal override func setFrameSize(_ newSize: NSSize) {
			super.setFrameSize(newSize)
			window?.invalidateCursorRects(for: self)
		}

		private func resizeEdge(
			at point: CGPoint,
			in window: NSWindow
		) -> PagePictureInPictureResize? {
			let height = window.contentView?.bounds.height ?? window.frame.height
			return PagePictureInPictureResize.edge(fromTop: height - point.y, x: point.x, width: window.frame.width)
		}
	}
}

/// What a tab shows while its page floats in Page PiP (DEV-950), on the empty page's see-through
/// card: the same ground, hairline and corners in light, dark and every space's tint, without the
/// empty page's motes (3 Dec 2026, Max: "it should match empty state, but without our metal
/// shader").
internal struct PagePictureInPicturePlaceholder: View {
	internal let onBackToTab: () -> Void

	internal var body: some View {
		VStack(spacing: 12) {
			Image(systemName: "pip")
				.font(.system(size: 36, weight: .regular))
				.foregroundStyle(BrowserTheme.secondary)
				.accessibilityHidden(true)
			Text(localized: .appUI.pagePicture.playing)
				.font(.system(size: 15, weight: .semibold))
				.foregroundStyle(BrowserTheme.text)
			Button(String.localized(.appUI.pagePicture.backToTab), action: onBackToTab)
				.buttonStyle(.arxRaised(size: .regular))
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.preference(key: BrowserPageSeeThroughKey.self, value: true)
		.accessibilityElement(children: .contain)
	}
}

/// Page PiP's sizes per site, kept on this Mac (DEV-950).
internal enum PagePictureInPictureSizes {
	private static let key: String = "ArxPagePictureInPictureSizes"

	internal static func size(
		for site: String?,
		defaults: UserDefaults = .standard
	) -> NSSize? {
		guard
			let site,
			let sizes = defaults.dictionary(forKey: key) as? [String: [Double]],
			let size = sizes[site],
			size.count == 2
		else { return nil }

		return .init(width: size[0], height: size[1])
	}

	internal static func remember(
		_ size: NSSize,
		for site: String?,
		defaults: UserDefaults = .standard
	) {
		guard let site else { return }
		var sizes = defaults.dictionary(forKey: key) as? [String: [Double]] ?? [:]
		sizes[site] = [Double(size.width), Double(size.height)]
		defaults.set(sizes, forKey: key)
	}
}
