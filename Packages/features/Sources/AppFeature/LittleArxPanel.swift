import AppKit
import AppUI
import BrowserCore
import SwiftUI

@MainActor
internal final class LittleArxPanel: NSPanel, PagePictureInPictureMoving {
	private var commandOnly: Bool

	/// The launcher bar's entrance (5 Dec): it opens from its search field, the results coming
	/// out from under it, and closes the other way round (`closeLauncher(then:)`).
	internal let launcherEntrance: LittleArxLauncherEntrance = .init()

	/// Little Arx's frame and the page's site while the window is Page PiP (DEV-1112).
	private var pictureInPictureRestoration: PictureInPictureRestoration?

	/// Page PiP asked for while page full screen was still ending, with the page's site: it
	/// starts once the transition ends.
	private var pendingPictureInPicture: String??

	/// Moves the window as Page PiP while it is one.
	internal private(set) var pictureInPictureMover: PagePictureInPictureMover?

	/// What page full screen changed, put back when it ends (DEV-949).
	private var pageFullScreenRestoration: PageFullScreenRestoration?

	/// A page full-screen transition the panel started hasn't ended yet.
	private var isPageFullScreenTransitioning: Bool = false

	/// A drag from the header's controls moves the window, as Page PiP's does (DEV-1247).
	private var controlDrag = WindowControlDrag()

	/// As Page PiP, two fingers over the header move or resize it (DEV-1342).
	private let gestures = PagePictureInPictureGestures()

	/// Never activates Arx. Activating would raise its other windows and leave a
	/// full-screen app's Space, and this panel takes the keyboard without it.
	private static let browserStyle: NSWindow.StyleMask = [
		.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel,
	]
	private static let commandStyle: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]

	/// Little Arx as a browser window stays on the Space it opened on, as a document window does,
	/// and moves only when the person drags it to another Space or moves it with Mission Control
	/// or Stage Manager (DEV-1227). A window above the normal level is transient unless it says
	/// otherwise, and transient windows float onto whatever Space is active, so it says `managed`.
	/// `fullScreenAuxiliary` lets one that opened over another app's full-screen window stay there.
	internal static let windowBehavior: NSWindow.CollectionBehavior = [
		.managed, .participatesInCycle, .fullScreenAuxiliary,
	]

	/// Little Arx as a regular window, with Keep Window on Top off: it stays on its Space as an
	/// overlay does, and can take a full-screen Space of its own, as a document window can, but no
	/// longer joins another app's full-screen Space.
	internal static let regularWindowBehavior: NSWindow.CollectionBehavior = [
		.managed, .participatesInCycle, .fullScreenPrimary,
	]

	/// Whether the browser window is an overlay above other apps' windows, as Little Arx always
	/// was, or a regular window (`LittleArxFeature.State.floatsOnTop`).
	internal private(set) var floatsOnTop: Bool = true

	/// The launcher bar opens wherever the person is when they call it, as Spotlight does, other
	/// apps' full-screen Spaces included.
	internal static let launcherBehavior: NSWindow.CollectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

	private static func behavior(
		commandOnly: Bool,
		floatsOnTop: Bool = true
	) -> NSWindow.CollectionBehavior {
		if commandOnly { return launcherBehavior }
		return floatsOnTop ? windowBehavior : regularWindowBehavior
	}

	/// The level and Space behaviour of the browser window in its mode.
	private var browserLevel: NSWindow.Level { floatsOnTop || commandOnly ? .floating : .normal }
	private var browserBehavior: NSWindow.CollectionBehavior {
		Self.behavior(commandOnly: commandOnly, floatsOnTop: floatsOnTop)
	}

	internal init(
		commandOnly: Bool = false,
		launcherPosition: LittleArxLauncherPosition = .topRight,
		origin: CGPoint? = nil
	) {
		self.commandOnly = commandOnly
		let anchor = origin ?? NSEvent.mouseLocation
		let screen = NSScreen.screens.first { $0.frame.contains(anchor) }
			?? NSScreen.main
		let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
		let size = commandOnly
		? NSSize(width: min(Self.launcherWidth, visible.width - 40), height: 138)
		: Self.browserSize(in: visible)

		super.init(
			contentRect: commandOnly
			? Self.launcherFrame(position: launcherPosition, size: size, visible: visible)
			: origin.map { Self.droppedFrame(at: $0, size: size, visible: visible) } ?? .init(
				x: visible.midX - size.width / 2,
				y: visible.midY - size.height / 2,
				width: size.width,
				height: size.height
			),
			styleMask: commandOnly ? Self.commandStyle : Self.browserStyle,
			backing: .buffered,
			defer: false
		)

		self.isReleasedWhenClosed = false
		self.isFloatingPanel = true
		self.hidesOnDeactivate = false
		self.becomesKeyOnlyIfNeeded = false
		self.level = .floating
		self.collectionBehavior = Self.behavior(commandOnly: commandOnly)
		self.contentMinSize = self.minimumBrowserContentSize
		self.isOpaque = false
		self.backgroundColor = .clear
		self.titleVisibility = .hidden
		self.titlebarAppearsTransparent = true
		self.animationBehavior = Self.animationBehavior(commandOnly: commandOnly)

		// The launcher bar can be dragged by its background (DEV-1335); it stays on screen.
		launcherMoveObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didMoveNotification,
			object: self,
			queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.keepLauncherOnScreen() }
		}
	}

	/// The launcher bar has its own entrance, from its search field: AppKit's own, which it chose
	/// for a panel that didn't say, grew the window out of its middle as it opened (5 Dec). A
	/// Little Arx showing a page opens as AppKit opens a window.
	internal static func animationBehavior(commandOnly: Bool) -> NSWindow.AnimationBehavior {
		commandOnly ? .none : .default
	}

	/// Watches the launcher bar's moves, to keep it on screen (DEV-1335).
	private var launcherMoveObserver: NSObjectProtocol?

	/// A dragged launcher bar stays wholly inside its screen's usable area (DEV-1335). It's where
	/// the person put it only while this bar is open: the next one opens at `launcherFrame` again,
	/// as every bar does. A Little Arx showing a page moves as it always has.
	private func keepLauncherOnScreen() {
		guard commandOnly, let visible = screen?.visibleFrame else { return }

		let clamped = Self.launcherFrameOnScreen(frame, visible: visible)
		guard clamped != frame else { return }
		setFrame(clamped, display: true, animate: false)
	}

	/// `frame` moved the least way to lie wholly inside `visible`; a bar larger than it keeps its
	/// top-left corner inside.
	internal static func launcherFrameOnScreen(
		_ frame: NSRect,
		visible: NSRect
	) -> NSRect {
		let x = min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - frame.width))
		let top = max(min(frame.maxY, visible.maxY), min(visible.maxY, visible.minY + frame.height))
		return .init(x: x, y: top - frame.height, width: frame.width, height: frame.height)
	}

	/// Where the bar opens, inside the screen's usable area. It grows downward from
	/// its top edge as results appear, so `center` only places the top of the bar.
	internal static func launcherFrame(
		position: LittleArxLauncherPosition,
		size: NSSize,
		visible: NSRect,
		margin: CGFloat = 12
	) -> NSRect {
		let x: CGFloat
		switch position {
		case .topRight: x = visible.maxX - size.width - margin
		case .topLeft: x = visible.minX + margin
		case .topCenter, .center: x = visible.midX - size.width / 2
		}
		let y = position == .center
		? visible.midY
		: visible.maxY - size.height - margin
		return .init(x: x, y: y, width: size.width, height: size.height)
	}

	/// The size Little Arx opens at as a browser window: 1200 × 800 (Max, 6 Dec 2026; it was
	/// 800 × 620), capped at the screen's usable area less 40 points across and 60 down.
	private static func browserSize(in visible: NSRect) -> NSSize {
		.init(width: min(1200, visible.width - 40), height: min(800, visible.height - 60))
	}

	/// The frame Little Arx opens at for a tab dropped outside every window at `point` (DEV-793),
	/// on that point's screen.
	internal static func droppedTabFrame(at point: CGPoint) -> NSRect {
		let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
		let visible = screen?.visibleFrame ?? NSRect(origin: .zero, size: .init(width: 1280, height: 800))
		return droppedFrame(
			at: point,
			size: browserSize(in: visible),
			visible: visible
		)
	}

	/// Where a tab dropped outside every window opens (DEV-793): its toolbar under the pointer,
	/// centered on it, and the whole window inside the screen's usable area.
	internal static func droppedFrame(
		at point: CGPoint,
		size: NSSize,
		visible: NSRect,
		toolbarInset: CGFloat = 20
	) -> NSRect {
		let x = min(max(point.x - size.width / 2, visible.minX), max(visible.minX, visible.maxX - size.width))
		let top = min(max(point.y + toolbarInset, visible.minY + size.height), visible.maxY)
		return .init(x: x, y: top - size.height, width: size.width, height: size.height)
	}

	private static var launcherWidth: CGFloat {
		BrowserMetrics.LittleArx.Launcher.width + 2 * BrowserMetrics.LittleArx.Launcher.panelPadding
	}

	internal var minimumBrowserContentSize: NSSize {
		commandOnly ? BrowserWindowSize.commandMinimum : BrowserWindowSize.littleMinimum
	}

	internal func updatePresentation(commandOnly: Bool) {
		guard self.commandOnly != commandOnly else { return }
		self.commandOnly = commandOnly
		styleMask = commandOnly ? Self.commandStyle : Self.browserStyle

		// The launcher becoming a window stops following the person from Space to Space. Page PiP
		// and page full screen keep theirs until they end, and put this one back then.
		if !isPictureInPicture, !isPageFullScreen {
			collectionBehavior = browserBehavior
			level = browserLevel
		}
		titleVisibility = .hidden
		titlebarAppearsTransparent = true
		animationBehavior = Self.animationBehavior(commandOnly: commandOnly)
		contentMinSize = minimumBrowserContentSize
		(contentView as? any BrowserWindowContent)?.setMinimumSize(minimumBrowserContentSize)

		guard !commandOnly else { return }
		resizeContent(to: Self.browserSize(in: screen?.visibleFrame ?? frame))
	}

	internal func fitCommandBar(height: CGFloat) {
		// Closing, the window keeps its height while the results go back under the field, so
		// they aren't cut off as they go.
		guard commandOnly, !launcherEntrance.isClosing, height > 0 else { return }
		resizeContent(to: .init(width: frame.width, height: ceil(height)))
		showOnceFitted()
	}

	/// Shows the window once it's fitted to its launcher bar, so the bar opens at its size and
	/// doesn't move while it comes in (5 Dec). The bar measures itself as its window lays it out,
	/// a moment after the window gets it; if it hasn't by `fitWait`, the window shows anyway.
	/// Any other Little Arx shows at once.
	internal func present(whenFitted show: @escaping @MainActor () -> Void) {
		guard commandOnly else { return show() }
		if let height = contentView?.fittingSize.height, height > 0 {
			resizeContent(to: .init(width: frame.width, height: ceil(height)))
		}
		pendingShow = show
		contentView?.layoutSubtreeIfNeeded()
		Task { @MainActor [weak self] in
			try? await Task.sleep(for: Self.fitWait)
			self?.showOnceFitted()
		}
	}

	/// The longest a launcher waits to be fitted before it shows.
	private static let fitWait: Duration = .milliseconds(80)

	/// How the window shows once it's fitted, until it has.
	private var pendingShow: (@MainActor () -> Void)?

	private func showOnceFitted() {
		guard let show = pendingShow else { return }
		pendingShow = nil
		show()
	}

	private func resizeContent(to size: NSSize) {
		let frameSize = frameRect(forContentRect: .init(origin: .zero, size: size)).size
		guard frame.size != frameSize else { return }
		let available = screen?.visibleFrame ?? frame

		// Stays on screen when a bar in a corner expands into a browser window.
		let destination = NSRect(
			x: max(available.minX, min(frame.midX - frameSize.width / 2, available.maxX - frameSize.width)),
			y: max(available.minY, frame.maxY - frameSize.height),
			width: frameSize.width,
			height: frameSize.height
		)
		setFrame(destination, display: true, animate: false)
		invalidateShadow()
	}

	internal override var canBecomeKey: Bool { true }

	/// Lit while a sidebar tab dragged over it would move into it on drop.
	private var dropHighlight: NSView?

	internal func setDropHighlight(_ isOn: Bool) {
		guard isOn != (dropHighlight != nil) else { return }
		guard isOn, let content = contentView else {
			dropHighlight?.removeFromSuperview()
			dropHighlight = nil
			return
		}
		let highlight = NSView(frame: content.bounds)
		highlight.autoresizingMask = [.width, .height]
		highlight.wantsLayer = true
		highlight.layer?.cornerRadius = BrowserMetrics.LittleArx.cornerRadius
		highlight.layer?.borderWidth = 3
		highlight.layer?.borderColor = NSColor.controlAccentColor.cgColor
		highlight.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
		content.addSubview(highlight, positioned: .above, relativeTo: nil)
		dropHighlight = highlight
	}

	/// Makes the window an overlay or a regular window, in place (`LittleArxFeature.State.floatsOnTop`).
	/// The panel stays a non-activating one: AppKit doesn't carry that style's change to the window
	/// server for a live panel (see `enterPageFullScreen`). As a regular window it activates Arx
	/// itself when it takes the keyboard, and leaves the Window menu's list only as an overlay.
	/// Page PiP and page full screen keep their own level and Space behaviour; the mode applies
	/// when they end.
	internal func updateFloatsOnTop(_ floatsOnTop: Bool) {
		guard self.floatsOnTop != floatsOnTop else { return }
		self.floatsOnTop = floatsOnTop
		applyBrowserMode()
		guard !floatsOnTop, isKeyWindow, !commandOnly else { return }
		NSApplication.shared.activate()
	}

	private func applyBrowserMode() {
		isExcludedFromWindowsMenu = floatsOnTop || commandOnly
		isFloatingPanel = floatsOnTop || commandOnly
		guard !isPictureInPicture, !isPageFullScreen, !isPageFullScreenTransitioning else { return }
		collectionBehavior = browserBehavior
		level = browserLevel
	}

	internal override func becomeKey() {
		super.becomeKey()

		// A regular window brings Arx forward, as clicking any app's window does.
		if !floatsOnTop, !commandOnly, !isPictureInPicture, !NSApplication.shared.isActive {
			NSApplication.shared.activate()
		}
	}

	internal override func sendEvent(_ event: NSEvent) {
		if gestures.handle(
			event,
			in: self,
			mover: pictureInPictureMover,
			headerHeight: BrowserMetrics.LittleArx.toolbarHeight
		) { return }

		// The launcher bar is all header (DEV-1348): a press anywhere on it that turns into a drag
		// moves it, on a result, a floating control or the search field beside its text alike,
		// while a click still selects or places the caret and a drag on the typed text still
		// selects it. The bar's own background view covered only the strips between them, which
		// a person never found.
		let header: WindowControlDrag.Header = Self.dragHeader(
			commandOnly: commandOnly,
			contentHeight: contentView?.bounds.height ?? frame.height,
			isPageFullScreen: isPageFullScreen || isPageFullScreenTransitioning
		)
		let handles = controlDrag.filter(
			event,
			in: self,
			header: header,
			send: { super.sendEvent($0) },
			move: { event, start in

				// As Page PiP it moves and settles at a corner; otherwise it follows the mouse.
				if let mover = pictureInPictureMover {
					mover.track(event, from: start)
				} else {
					WindowControlDrag.follow(self, from: start)
				}
			}
		)
		if handles { super.sendEvent(event) }
	}

	/// Where a press can start a drag that moves the panel: the whole launcher bar, or a browser
	/// window's header unless a page is full screen.
	internal static func dragHeader(
		commandOnly: Bool,
		contentHeight: CGFloat,
		isPageFullScreen: Bool
	) -> WindowControlDrag.Header {
		commandOnly
		? .init(height: contentHeight, dragsFieldsBesideText: true)
		: .init(height: BrowserMetrics.LittleArx.toolbarHeight, isHidden: isPageFullScreen)
	}

	/// Closes the launcher bar the way it opened, in reverse: the results panel goes back under
	/// the search field, then the field fades out with the window, then `close` runs. It takes no
	/// clicks meanwhile. Any other Little Arx runs `close` at once.
	internal func closeLauncher(then close: @escaping @MainActor () -> Void) {
		guard commandOnly, isVisible, !launcherEntrance.isClosing else {
			close()
			return
		}
		launcherEntrance.isClosing = true
		ignoresMouseEvents = true
		Task { @MainActor [weak self] in
			try? await Task.sleep(for: CommandBarEntrance.retractDuration)
			guard let self else { return close() }
			await NSAnimationContext.runAnimationGroup { context in
				context.duration = LittleArxLauncherEntrance.fadeSeconds
				context.timingFunction = .init(name: .easeOut)
				self.animator().alphaValue = 0
			}
			close()
		}
	}

	internal override func close() {
		// Closing it as Page PiP keeps the size for the site, as Page PiP's own window does.
		if let restoration = pictureInPictureRestoration {
			PagePictureInPictureSizes.remember(frame.size, for: restoration.siteKey)
		}
		pictureInPictureMover?.invalidate()
		pictureInPictureMover = nil
		if let launcherMoveObserver { NotificationCenter.default.removeObserver(launcherMoveObserver) }
		launcherMoveObserver = nil
		super.close()
	}
}

// MARK: - Page PiP

extension LittleArxPanel {
	fileprivate struct PictureInPictureRestoration {
		internal let frame: NSRect
		internal let siteKey: String?
	}

	/// Whether the window is Page PiP now (DEV-1112).
	internal var isPictureInPicture: Bool { pictureInPictureRestoration != nil }

	/// Turns the window into Page PiP or back into Little Arx (DEV-1112), keeping its page view
	/// and the engine's page: only the window changes. As Page PiP it's borderless, on every
	/// Space and over full-screen apps, at the corner Page PiP last rested at and the size it last
	/// had for the site; back in Little Arx it takes its own frame again.
	internal func updatePictureInPicture(
		_ isPictureInPicture: Bool,
		siteKey: String?
	) {
		pendingPictureInPicture = nil
		if isPictureInPicture, pictureInPictureRestoration == nil {
			guard !commandOnly else { return }
			guard !isPageFullScreen, !isPageFullScreenTransitioning else {
				pendingPictureInPicture = .some(siteKey)
				return
			}

			// Automatic PiP floats a call whose minimised window left the screen (DEV-1246).
			if isMiniaturized { deminiaturize(nil) }
			pictureInPictureRestoration = .init(frame: frame, siteKey: siteKey)
			styleMask = [.borderless, .resizable, .nonactivatingPanel]
			collectionBehavior = PagePictureInPicturePanel.collectionBehavior

			// A regular Little Arx floats while it's Page PiP.
			level = .floating
			setMinimumContentSize(PagePictureInPicturePanel.minimumSize)
			let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
			let size = PagePictureInPicturePanel.fitted(
				PagePictureInPictureSizes.size(for: siteKey) ?? PagePictureInPicturePanel.defaultSize,
				in: visible
			)
			let corner = PagePictureInPictureMotion.rememberedCorner()
			setFrame(
				.init(origin: PagePictureInPictureMotion.origin(of: corner, size: size, in: visible), size: size),
				display: true
			)
			hasShadow = true
			invalidateShadow()
			pictureInPictureMover = .init(window: self, corner: corner)
			if !isVisible { orderFrontRegardless() }

		} else if !isPictureInPicture, let restoration = pictureInPictureRestoration {
			PagePictureInPictureSizes.remember(frame.size, for: restoration.siteKey)
			pictureInPictureMover?.invalidate()
			pictureInPictureMover = nil
			pictureInPictureRestoration = nil
			styleMask = Self.browserStyle
			titleVisibility = .hidden
			titlebarAppearsTransparent = true

			// Back in Little Arx, it stays on the Space it's on now (DEV-1227), in its own mode.
			collectionBehavior = browserBehavior
			level = browserLevel
			setMinimumContentSize(minimumBrowserContentSize)
			setFrame(restoration.frame, display: true)
			invalidateShadow()
		}
	}

	private func setMinimumContentSize(_ size: NSSize) {
		contentMinSize = size
		(contentView as? any BrowserWindowContent)?.setMinimumSize(size)
	}
}

// MARK: - Page full screen

extension LittleArxPanel {
	fileprivate struct PageFullScreenRestoration {
		internal let level: NSWindow.Level
		internal let collectionBehavior: NSWindow.CollectionBehavior
	}

	/// DEV-949. Whether a page in HTML full screen has (or is taking) the panel's own macOS
	/// full-screen Space.
	internal var isPageFullScreen: Bool { pageFullScreenRestoration != nil }

	/// Gives the panel a macOS full-screen Space of its own, as a browser window gets, with only
	/// its page. That brings Arx forward and switches Spaces: for its duration the panel is a
	/// full-screen primary window at the normal level. It stays non-activating, since AppKit
	/// doesn't carry that style's change to the window server for a live panel, and a panel
	/// already takes the keyboard without activating Arx. Waits while a transition is in
	/// progress; the panel's delegate reports its end (`pageFullScreenTransitionEnded`).
	internal func enterPageFullScreen() {
		guard
			!commandOnly,
			// Page PiP floats instead (DEV-1112).
			pictureInPictureRestoration == nil,
			pageFullScreenRestoration == nil,
			!isPageFullScreenTransitioning,
			!styleMask.contains(.fullScreen)
		else { return }

		pageFullScreenRestoration = .init(
			level: level,
			collectionBehavior: collectionBehavior
		)
		collectionBehavior = [.managed, .fullScreenPrimary]
		level = .normal
		NSApplication.shared.activate(ignoringOtherApps: true)
		makeKeyAndOrderFront(nil)
		isPageFullScreenTransitioning = true
		toggleFullScreen(nil)
	}

	/// Leaves the panel's full-screen Space; it becomes the panel it was once the exit ends.
	internal func exitPageFullScreen() {
		guard pageFullScreenRestoration != nil, !isPageFullScreenTransitioning else { return }
		guard styleMask.contains(.fullScreen) else { return restorePageFullScreen() }

		isPageFullScreenTransitioning = true
		toggleFullScreen(nil)
	}

	/// The panel's delegate saw a full-screen transition end, or fail. Out of full screen, the
	/// panel is put back as it was.
	internal func pageFullScreenTransitionEnded() {
		isPageFullScreenTransitioning = false
		if pageFullScreenRestoration != nil, !styleMask.contains(.fullScreen) { restorePageFullScreen() }

		// Page PiP asked for while full screen ended starts now (DEV-1112).
		if let siteKey = pendingPictureInPicture, !isPageFullScreen {
			updatePictureInPicture(true, siteKey: siteKey)
		}
	}

	private func restorePageFullScreen() {
		guard let restoration = pageFullScreenRestoration else { return }

		pageFullScreenRestoration = nil
		collectionBehavior = restoration.collectionBehavior
		level = restoration.level

		// The mode may have changed while the page filled the screen.
		applyBrowserMode()
		invalidateShadow()
	}
}

/// Whether a launcher bar is closing, for its view: the bar passes it on as its
/// `CommandBarEntrance`.
@MainActor
@Observable
internal final class LittleArxLauncherEntrance {
	internal var isClosing: Bool = false

	/// `CommandBarEntrance.fadeDuration`, for AppKit's animation.
	internal static var fadeSeconds: TimeInterval {
		let (seconds, attoseconds) = CommandBarEntrance.fadeDuration.components
		return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
	}

	internal var commandBarEntrance: CommandBarEntrance {
		isClosing ? .closing : .revealed
	}
}

/// The launcher's content with its entrance: the results come out from under the field, and go
/// back under it while the panel closes.
internal struct LittleArxLauncherEntranceReader<Content: View>: View {
	internal let entrance: LittleArxLauncherEntrance
	internal let content: Content

	internal var body: some View {
		content.environment(\.commandBarEntrance, entrance.commandBarEntrance)
	}
}
