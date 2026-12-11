import AppKit
import BrowserCore
import SwiftUI

/// Keeps one sidebar mounted while switching between docked and edge-hover presentation.
public struct BrowserSidebarLayout<Sidebar: View, Page: View>: View {
	private let isPinned: Bool
	private let isSuspended: Bool
	private let keepsSidebarRevealed: Bool
	private let libraryFillsWindow: Bool
	private let chromeIsTranslucent: Bool

	/// The docked page's width follows the Library's slide on every frame, rather than changing
	/// at rest (`PageLiveResize`).
	private let pageFollowsLibrary: Bool

	private let onWidthCommitted: (Double) -> Void
	private let sidebar: Sidebar
	private let page: Page

	/// The Library's slide. This body reads only its `phase`; the frames between are drawn by
	/// `SidebarLibraryReveal` and `SidebarLibraryOffset`, which read its progress (29 Nov 2026).
	private let libraryMotion: SidebarLibraryMotion

	@Environment(\.sidebarInteraction)
	private var interaction

	/// The window side the sidebar sits on (DEV-913). Everything else mirrors.
	@Environment(\.sidebarEdge)
	private var edge

	@SwiftUI.State
	private var width: CGFloat

	@SwiftUI.State
	private var availableWidth: CGFloat

	@SwiftUI.State
	private var resizeOrigin: CGFloat?

	@SwiftUI.State
	private var resizeHovered: Bool

	@SwiftUI.State
	private var hoverRequested: Bool

	@SwiftUI.State
	private var isHoverRevealed: Bool

	/// Hover tracking ended during a drag; the reveal is decided when the drag finishes.
	@SwiftUI.State
	private var isAwaitingDragEnd: Bool

	/// A hover preview opened from the floating sidebar keeps it on screen while the pointer is in the preview.
	@SwiftUI.State
	private var isPreviewOpen: Bool

	/// The window is in full screen or entering it (DEV-912).
	@SwiftUI.State
	private var isFullScreen: Bool

	/// The page is drawn beside the docked sidebar. It follows `isPinned` with the slide's animation.
	@SwiftUI.State
	private var isPageDocked: Bool

	/// The page is laid out at the docked width. It changes only at rest, never during a slide.
	@SwiftUI.State
	private var isPageSizedForDock: Bool

	/// Counts pin changes, so a slide that was reversed doesn't resize the page when it ends.
	@SwiftUI.State
	private var pinSlide: Int

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	public init(
		isPinned: Bool,
		isSuspended: Bool = false,
		keepsSidebarRevealed: Bool = false,
		libraryMotion: SidebarLibraryMotion = .init(),
		libraryFillsWindow: Bool = false,
		chromeIsTranslucent: Bool = false,
		pageFollowsLibrary: Bool = PageLiveResize.isEnabled,
		width: Double = BrowserSidebarWidth.standard,
		onWidthCommitted: @escaping (Double) -> Void = { _ in },
		@ViewBuilder sidebar: () -> Sidebar,
		@ViewBuilder page: () -> Page
	) {
		self.isPinned = isPinned
		self.isSuspended = isSuspended
		self.keepsSidebarRevealed = keepsSidebarRevealed
		self.libraryMotion = libraryMotion
		self.libraryFillsWindow = libraryFillsWindow
		self.chromeIsTranslucent = chromeIsTranslucent
		self.pageFollowsLibrary = pageFollowsLibrary
		self.onWidthCommitted = onWidthCommitted
		self._width = .init(initialValue: width)
		self.sidebar = sidebar()
		self.page = page()
		self._hoverRequested = .init(initialValue: false)
		self._isHoverRevealed = .init(initialValue: false)
		self._isPreviewOpen = .init(initialValue: false)
		self._isFullScreen = .init(initialValue: false)
		self._isPageDocked = .init(initialValue: isPinned)
		self._isPageSizedForDock = .init(initialValue: isPinned)
		self._pinSlide = .init(initialValue: 0)
		self._isAwaitingDragEnd = .init(initialValue: false)
		self._availableWidth = .init(initialValue: 1120)
		self._resizeOrigin = .init(initialValue: nil)
		self._resizeHovered = .init(initialValue: false)
	}

	public var body: some View {
		let _ = RenderTrace.body("BrowserSidebarLayout")
		ZStack(alignment: edge == .leading ? .leading : .trailing) {
			page
				.frame(maxWidth: .infinity, maxHeight: .infinity)

				// Its width changes at rest, or with live resize by as much as it moves on the way,
				// so its far edge stays at the window's. Past that edge it's clipped.
				.modifier(SidebarLibraryNarrowing(
					motion: libraryMotion,
					edges: edge == .leading ? .trailing : .leading,
					base: pagePlacement.narrowing,
					travel: pageNarrowingTravel
				))

				// Slides with the sidebar, and out under the Spaces overview.
				.modifier(SidebarLibraryOffset(
					motion: libraryMotion,
					start: .init(width: direction * pagePlacement.offset, height: 0),
					travel: .init(width: pageTravel, height: 0)
				))

				// Once the overview covers it, the empty page stops moving (DEV-1248).
				.transformEnvironment(\.emptyPageMotionPaused) { $0 = $0 || isPageCovered }

				// Its card margin waits for rest too (`browserPageCardInset`).
				.environment(\.browserPageIsSizedForDock, isPageSizedForDock)

			sidebar

				// A hidden sidebar's rows stay mounted off the window's edge.
				.siteIconsShown(isVisible)

				// Docked over a see-through window, its scroll edges veil to match (25 Nov 2026).
				.environment(\.browserChromeIsSeeThrough, isPinned && chromeIsTranslucent)
				.environment(\.sidebarWidths, .init(base: width, expanded: expandedWidth))
				.environment(\.browserWindowIsFullScreen, isFullScreen)
				.onPreferenceChange(SidebarHoverPreviewOpen.self) { isPreviewOpen = $0 }
				// One width through the Library's slide, which shows as much of it as the slide has
				// reached: laid out again on every frame, it held the slide to about 15 frames a
				// second (29 Nov 2026).
				.frame(width: laidOutWidth)
				.frame(maxHeight: .infinity)
				.modifier(SidebarLibraryReveal(
					motion: libraryMotion,
					widths: .init(base: width, expanded: expandedWidth),
					laidOutWidth: laidOutWidth,
					edge: edge,
					cornerRadius: isPinned ? 0 : floating.cornerRadius,
					borderWidth: isPinned ? nil : floating.borderWidth
				) {
					// Docked over a translucent window's chrome (DEV-1286), the sidebar is that
					// chrome: a second layer would make it more solid than the window around it.
					// Floating over the page, it stays solid.
					if !isPinned || !chromeIsTranslucent { BrowserChromeBackground(textured: true) }
					if !isPinned { BrowserTheme.floatingSidebarOverlay }
				})
				.browserShadow(isPinned ? .none : floating.shadow)

				// Floating over the page, it says where, so a Peek moving with its page between
				// spaces goes under it as the page does (DEV-1508).
				.background {
					if !isPinned, isVisible {
						GeometryReader { proxy in
							Color.clear.preference(
								key: BrowserFloatingSidebarFrameKey.self,
								value: .init(rect: proxy.frame(in: .global), cornerRadius: floating.cornerRadius)
							)
						}
					}
				}
				.padding(.vertical, isPinned ? 0 : floating.inset)
				.offset(x: direction * (isVisible ? (isPinned ? 0 : floating.inset) : -laidOutWidth - 24))
				.allowsHitTesting(isVisible && !isSuspended)

				// A hidden sidebar is moved out past its window edge, with its next space over the page.
				.environment(\.sidebarAcceptsDrops, isVisible && !isSuspended)
				.disabled(!isVisible || isSuspended)
				.accessibilityHidden(!isVisible || isSuspended)

			if isVisible, !isSuspended, libraryMotion.phase == .shut {
				resizeHandle
					.offset(x: direction * (width + (isPinned ? 0 : floating.inset) - 6))
			}
		}
		.clipped()
		.background {
			BrowserFullScreenObserver { isFullScreen in
				guard self.isFullScreen != isFullScreen else { return }

				// macOS's own transition takes about half a second; the inset moves with it.
				withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) {
					self.isFullScreen = isFullScreen
				}
			}
		}
		.contentShape(.rect)
		.onContinuousHover(perform: pointerMoved)
		.onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
			availableWidth = $0
			clampWidth()
		}
		.task(id: [hoverRequested, isPreviewOpen]) { await hoverRequestChanged() }
		.task(id: isAwaitingDragEnd) { await awaitDragEnd() }
		.onChange(of: isPinned) { _, isPinned in
			resetHover()
			slidePage(isPinned: isPinned)
		}
		.onChange(of: isSuspended) { _, _ in
			if !keepsSidebarRevealed { resetHover() }
		}
		.animation(reduceMotion ? nil : Self.pinAnimation, value: isPinned)
		.animation(
			reduceMotion ? nil : .smooth(duration: BrowserMetrics.Library.transitionDuration),
			value: libraryFillsWindow
		)
		.animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isHoverRevealed)
	}

	/// The Library needs room for its rail, but never takes the page's minimum width.
	private var expandedWidth: CGFloat {
		libraryFillsWindow ? availableWidth : panelWidth
	}

	private var panelWidth: CGFloat {
		let wanted = max(width + BrowserMetrics.Library.minimumExpansion, BrowserMetrics.Library.minimumWidth)
		return min(wanted, max(width, availableWidth - 360))
	}

	/// The sidebar's width as it's laid out: its own with the Library shut, and the Library's
	/// from when a slide sets out until it's shut again.
	private var laidOutWidth: CGFloat {
		libraryMotion.phase == .shut ? width : expandedWidth
	}

	/// The Library's progress as far as this body follows it: 1 open, and 0 shut or on the way.
	private var restingProgress: CGFloat {
		libraryMotion.phase == .open ? 1 : 0
	}

	/// The sidebar's width as drawn, for event handlers, which don't follow the slide.
	private var currentWidth: CGFloat {
		width + (expandedWidth - width) * libraryMotion.untrackedProgress
	}

	/// How far the docked page moves for each unit of the Library's progress, from where it sits
	/// at `restingProgress`: with the sidebar's edge on the way, and not at all once open.
	private var pageTravel: CGFloat {
		guard isPageDocked, libraryMotion.phase != .open else { return 0 }
		return direction * (expandedWidth - width)
	}

	/// How much narrower the page gets for each unit of the Library's progress, on the way: as
	/// much as it moves, with live resize on and the Library opening beside a page sized for the
	/// dock. A pin or unpin mid-slide resizes it as it does without live resize. The Spaces
	/// overview covers the page, which slides out under it at one size.
	private var pageNarrowingTravel: CGFloat {
		guard
			pageFollowsLibrary,
			!libraryFillsWindow,
			isPageSizedForDock,
			libraryMotion.phase != .open
		else { return 0 }

		return expandedWidth - width
	}

	/// The page's inset beside the docked sidebar. It changes only at rest: the sidebar's width
	/// with the Library shut, the Library panel's once it's fully open. While the Library slides,
	/// the page keeps this inset and moves (drawn at `currentWidth`), so the page isn't resized
	/// and laid out again on every frame of the slide, which held it to about 8 frames a second
	/// on a real site (26 Nov 2026); with live resize on, `SidebarLibraryNarrowing` narrows it on
	/// purpose. Past the window's edge it's clipped.
	internal nonisolated static func pageInset(
		libraryProgress: CGFloat,
		sidebarWidth: CGFloat,
		panelWidth: CGFloat,
		currentWidth: CGFloat
	) -> CGFloat {
		guard libraryProgress >= 1 else { return sidebarWidth }
		return min(currentWidth, panelWidth)
	}

	/// Where the page sits with the Library shut, or open; on the way, `pageTravel` moves it
	/// with the sidebar's edge.
	private var pagePlacement: SidebarPagePlacement {
		Self.pagePlacement(
			isDocked: isPageDocked,
			isSizedForDock: isPageSizedForDock,
			libraryProgress: restingProgress,
			sidebarWidth: width,
			panelWidth: panelWidth,
			currentWidth: width + (expandedWidth - width) * restingProgress
		)
	}

	/// Where the page sits beside the sidebar. It's drawn from the docked sidebar's edge, or the
	/// window's with the sidebar hidden, and laid out narrower by the docked inset only once the
	/// page is sized for the dock. Its width and its position change apart: the position slides,
	/// the width waits for rest.
	internal nonisolated static func pagePlacement(
		isDocked: Bool,
		isSizedForDock: Bool,
		libraryProgress: CGFloat,
		sidebarWidth: CGFloat,
		panelWidth: CGFloat,
		currentWidth: CGFloat
	) -> SidebarPagePlacement {
		let narrowing = isSizedForDock
			? pageInset(
				libraryProgress: libraryProgress,
				sidebarWidth: sidebarWidth,
				panelWidth: panelWidth,
				currentWidth: currentWidth
			)
			: 0
		return .init(
			narrowing: narrowing,
			offset: isDocked ? currentWidth : 0
		)
	}

	/// Whether the page is sized for the dock as soon as the sidebar pins or unpins, or `nil` when
	/// that waits for the slide to end. Unpinning, the page grows first and slides out from where it
	/// was; pinning, it slides aside at its width, clipped at the window's edge, and narrows at rest
	/// (28 Nov 2026). Resizing a live page on every frame of the slide sends it through a layout
	/// each frame. Without motion, it switches at once.
	internal nonisolated static func isPageSizedForDock(
		whenPinnedChangesTo isPinned: Bool,
		animated: Bool
	) -> Bool? {
		guard isPinned, animated else { return isPinned }
		return nil
	}

	private static var pinAnimation: Animation { .smooth(duration: 0.24) }

	private func slidePage(isPinned: Bool) {
		pinSlide += 1
		let slide = pinSlide
		let sizedNow = Self.isPageSizedForDock(whenPinnedChangesTo: isPinned, animated: !reduceMotion)
		if let sizedNow { withoutAnimation { isPageSizedForDock = sizedNow } }

		guard !reduceMotion else { return withoutAnimation { isPageDocked = isPinned } }

		// Started from the same update as the sidebar's slide, with the same curve.
		withAnimation(Self.pinAnimation, completionCriteria: .removed) {
			isPageDocked = isPinned
		} completion: {
			guard sizedNow == nil, pinSlide == slide else { return }
			withoutAnimation { isPageSizedForDock = true }
		}
	}

	private func withoutAnimation(_ body: () -> Void) {
		var transaction = Transaction(animation: nil)
		transaction.disablesAnimations = true
		withTransaction(transaction, body)
	}

	/// The Spaces overview has opened over the whole window and is in view: a floating sidebar
	/// that slid away, as the pointer leaves or the command bar opens, uncovers the page.
	internal static func isPageCovered(
		libraryFillsWindow: Bool,
		libraryProgress: CGFloat,
		isSidebarVisible: Bool
	) -> Bool {
		isSidebarVisible && libraryFillsWindow && libraryProgress >= 1
	}

	private var isPageCovered: Bool {
		Self.isPageCovered(
			libraryFillsWindow: libraryFillsWindow,
			libraryProgress: restingProgress,
			isSidebarVisible: isVisible
		)
	}

	private var floating: BrowserMetrics.FloatingSidebar.Type { BrowserMetrics.FloatingSidebar.self }

	/// 1 when the sidebar is on the left, -1 on the right: offsets away from its edge flip.
	private var direction: CGFloat { edge == .leading ? 1 : -1 }

	private var isVisible: Bool {
		isPinned || (isHoverRevealed && (!isSuspended || keepsSidebarRevealed))
	}

	private var resizeHandle: some View {
		Capsule(style: .continuous)
			.fill(BrowserTheme.accent.opacity(resizeHovered || resizeOrigin != nil ? 0.65 : 0))
			.frame(width: 2)
			.padding(.vertical, 24)
			.frame(width: 6)
			.contentShape(.rect)
			.onHover(perform: resizeHoverChanged)
			.gesture(resizeGesture)
			.onTapGesture(count: 2) {
				width = BrowserSidebarWidth.standard
				clampWidth()
				onWidthCommitted(width)
			}
			.accessibilityLabel(String.localized(.appUI.sidebar.width))
			.accessibilityValue(String.localized(.appUI.sidebar.widthValue(Int(width))))
			.accessibilityAdjustableAction { direction in
				width += direction == .increment ? 20 : -20
				clampWidth()
				onWidthCommitted(width)
			}
			.help(String.localized(.appUI.sidebar.resizeHelp))
	}

	private var resizeGesture: some Gesture {
		DragGesture(minimumDistance: 0, coordinateSpace: .global)
			.onChanged(resizeChanged)
			.onEnded { _ in
				resizeOrigin = nil
				onWidthCommitted(width)
			}
	}

	private func resizeChanged(_ value: DragGesture.Value) {
		if resizeOrigin == nil { resizeOrigin = width }
		width = (resizeOrigin ?? width) + direction * value.translation.width
		clampWidth()
	}

	private func clampWidth() {
		let range = BrowserSidebarWidth.range
		let upperBound = min(range.upperBound, max(range.lowerBound, availableWidth - 360))
		width = min(max(width, range.lowerBound), upperBound)
	}

	private func resizeHoverChanged(_ hovered: Bool) {
		resizeHovered = hovered
		if hovered {
			NSCursor.resizeLeftRight.set()
		} else {
			NSCursor.arrow.set()
		}
	}

	private func pointerMoved(_ phase: HoverPhase) {
		guard !isPinned, !isSuspended, resizeOrigin == nil else { return }
		switch phase {
		case let .active(location):
			isAwaitingDragEnd = false

			// Measured from the sidebar's own edge of the window.
			let x = edge == .leading ? location.x : availableWidth - location.x
			hoverRequested = revealRegion.contains(x: x, isRevealed: isHoverRevealed)

		case .ended:
			// A drag out of a Library page (a tab from a Spaces column) can end hover tracking mid-drag,
			// with the pointer still over the page: decide once the button is up.
			if libraryMotion.untrackedProgress > 0, NSEvent.pressedMouseButtons != 0 {
				isAwaitingDragEnd = true
				return
			}
			hoverRequested = false
		}
	}

	/// Hides the sidebar after a drag that ended hover tracking, unless the pointer came back over the window.
	private func awaitDragEnd() async {
		guard isAwaitingDragEnd else { return }
		do {
			while NSEvent.pressedMouseButtons != 0 {
				try await Task.sleep(for: .milliseconds(50))
			}

			// A release inside the window delivers a hover event, which settles it first.
			try await Task.sleep(for: .milliseconds(100))
		} catch {
			return
		}
		guard isAwaitingDragEnd else { return }
		isAwaitingDragEnd = false
		hoverRequested = false
	}

	/// What keeps the floating sidebar on screen: the whole visible sidebar, the Library and its page included.
	private var revealRegion: SidebarRevealRegion {
		.init(visibleWidth: currentWidth, inset: floating.inset)
	}

	private func hoverRequestChanged() async {
		let requested = hoverRequested || isPreviewOpen
		do {
			// Debounce edge crossings and allow a brief excursion outside the revealed sidebar.
			try await Task.sleep(for: requested ? interaction.edgeRevealDelay : interaction.edgeHideDelay)
		} catch {
			// A new pointer event or removal of this view cancels the pending transition.
			return
		}
		guard !Task.isCancelled, !isPinned, !isSuspended else { return }
		isHoverRevealed = requested
	}

	private func resetHover() {
		isAwaitingDragEnd = false
		hoverRequested = false
		isHoverRevealed = false
	}
}

/// The page's place beside the sidebar: laid out `narrowing` short of the window on the side away from
/// the sidebar, and drawn `offset` in from the sidebar's edge of the window.
internal struct SidebarPagePlacement: Equatable {
	internal var narrowing: CGFloat
	internal var offset: CGFloat

	internal init(
		narrowing: CGFloat,
		offset: CGFloat
	) {
		self.narrowing = narrowing
		self.offset = offset
	}
}

/// Narrows what it wraps on `edges` by `base`, plus `travel` for each unit of the Library's
/// progress, read here so that a frame of the slide renders this modifier alone: the page it wraps
/// is laid out again at each width, which is the point (`PageLiveResize`). Without
/// `travel` it doesn't read the progress, and the slide doesn't render it.
///
/// `base` and `travel` animate as one, as `SidebarLibraryOffset`'s do: as a close sets out, one
/// takes from the other what it gives, so the width stays where it was whatever the transaction.
internal struct SidebarLibraryNarrowing: ViewModifier, Animatable {
	private let motion: SidebarLibraryMotion
	private let edges: Edge.Set
	private var base: CGFloat
	private var travel: CGFloat

	internal nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
		get { .init(base, travel) }
		set {
			base = newValue.first
			travel = newValue.second
		}
	}

	internal init(
		motion: SidebarLibraryMotion,
		edges: Edge.Set,
		base: CGFloat,
		travel: CGFloat
	) {
		self.motion = motion
		self.edges = edges
		self.base = base
		self.travel = travel
	}

	internal func body(content: Content) -> some View {
		let _ = RenderTrace.body("SidebarLibraryMotion")
		let narrowing: CGFloat = travel == 0 ? base : base + travel * motion.progress
		content.padding(edges, narrowing)
	}
}

/// Shows as much of the sidebar as the Library's slide has reached, the sidebar being laid out at
/// one width for the whole slide (29 Nov 2026): it clips the sidebar to the width it's drawn at,
/// strokes the floating sidebar's border around that, and takes the pointer only there. On the
/// window's trailing edge it also moves the sidebar's content to where that width puts it.
///
/// The background is laid out at the width drawn, as it was when the whole sidebar was, so its
/// gradient stretches with the slide rather than jumping as the slide sets out. It's the only
/// thing laid out on a frame of the slide; nothing else above this modifier renders.
internal struct SidebarLibraryReveal<Background: View>: ViewModifier {
	private let motion: SidebarLibraryMotion
	private let widths: SidebarWidths
	private let laidOutWidth: CGFloat
	private let edge: HorizontalEdge
	private let cornerRadius: CGFloat

	/// The floating sidebar's border, or `nil` for none.
	private let borderWidth: CGFloat?
	private let background: Background

	internal init(
		motion: SidebarLibraryMotion,
		widths: SidebarWidths,
		laidOutWidth: CGFloat,
		edge: HorizontalEdge,
		cornerRadius: CGFloat,
		borderWidth: CGFloat?,
		@ViewBuilder background: () -> Background
	) {
		self.motion = motion
		self.widths = widths
		self.laidOutWidth = laidOutWidth
		self.edge = edge
		self.cornerRadius = cornerRadius
		self.borderWidth = borderWidth
		self.background = background()
	}

	internal func body(content: Content) -> some View {
		let _ = RenderTrace.body("SidebarLibraryMotion")
		let shape: SidebarRevealShape = .init(
			reveal: Self.reveal(
				progress: motion.progress,
				widths: widths,
				laidOutWidth: laidOutWidth,
				edge: edge
			),
			cornerRadius: cornerRadius
		)
		content
			.offset(x: shape.reveal.minX)
			.background(alignment: .topLeading) {
				ZStack { background }
					.frame(width: shape.reveal.width)
					.offset(x: shape.reveal.minX)
			}
			.clipShape(shape)
			.overlay {
				if let borderWidth {
					shape
						.strokeBorder(BrowserTheme.pageBorder, lineWidth: borderWidth)
						.allowsHitTesting(false)
				}
			}
			.contentShape(shape)
	}

	/// The part of the laid-out sidebar that shows, along it: as wide as the sidebar is drawn at
	/// `progress`, from the edge of the sidebar's that's away from the window's edge.
	internal nonisolated static func reveal(
		progress: CGFloat,
		widths: SidebarWidths,
		laidOutWidth: CGFloat,
		edge: HorizontalEdge
	) -> SidebarReveal {
		let base: CGFloat = widths.base ?? laidOutWidth
		let expanded: CGFloat = widths.expanded ?? base
		let width: CGFloat = min(base + (expanded - base) * progress, laidOutWidth)
		return .init(
			minX: edge == .leading ? 0 : laidOutWidth - width,
			width: width
		)
	}
}

/// The part of the laid-out sidebar that shows (`SidebarLibraryReveal`).
internal struct SidebarReveal: Equatable {
	internal var minX: CGFloat
	internal var width: CGFloat

	internal init(
		minX: CGFloat,
		width: CGFloat
	) {
		self.minX = minX
		self.width = width
	}
}

/// A rounded rectangle over the part of its frame that the Library's slide shows.
internal struct SidebarRevealShape: InsettableShape {
	internal var reveal: SidebarReveal
	internal var cornerRadius: CGFloat
	internal var inset: CGFloat

	internal init(
		reveal: SidebarReveal,
		cornerRadius: CGFloat,
		inset: CGFloat = 0
	) {
		self.reveal = reveal
		self.cornerRadius = cornerRadius
		self.inset = inset
	}

	internal nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
		get { .init(reveal.minX, reveal.width) }
		set {
			reveal.minX = newValue.first
			reveal.width = newValue.second
		}
	}

	internal nonisolated func path(in rect: CGRect) -> Path {
		let frame: CGRect = .init(
			x: rect.minX + reveal.minX,
			y: rect.minY,
			width: reveal.width,
			height: rect.height
		)
		.insetBy(dx: inset, dy: inset)
		guard cornerRadius > 0 else { return Path(frame) }

		return Path(
			roundedRect: frame,
			cornerRadius: max(cornerRadius - inset, 0),
			style: .continuous
		)
	}

	internal nonisolated func inset(by amount: CGFloat) -> SidebarRevealShape {
		var shape: SidebarRevealShape = self
		shape.inset += amount
		return shape
	}
}

/// Where the pointer reveals a collapsed sidebar, and where it keeps it revealed.
///
/// While revealed, the region spans the sidebar as drawn: when the Library opens, that includes its rail and
/// page, and with the Spaces page that's the whole window. Leaving it, by more than `margin`, hides the sidebar.
internal struct SidebarRevealRegion: Equatable {
	/// The width of the edge strip that reveals the sidebar.
	internal static let edgeWidth: CGFloat = 8

	/// The slack beyond the sidebar's edge before the pointer counts as having left.
	internal static let margin: CGFloat = 12

	/// The sidebar's width as drawn, the Library's expansion included.
	internal var visibleWidth: CGFloat

	/// The floating sidebar's gap to the window edge.
	internal var inset: CGFloat

	internal init(
		visibleWidth: CGFloat,
		inset: CGFloat
	) {
		self.visibleWidth = visibleWidth
		self.inset = inset
	}

	/// The trailing edge, from the window's leading edge, of the area that keeps the sidebar revealed.
	internal var keepWidth: CGFloat {
		inset + visibleWidth + Self.margin
	}

	internal func contains(
		x: CGFloat,
		isRevealed: Bool
	) -> Bool {
		x <= (isRevealed ? keepWidth : Self.edgeWidth)
	}
}

extension EnvironmentValues {
	/// The window side the sidebar sits on, from Settings › Appearance (DEV-913).
	@Entry
	public var sidebarEdge: HorizontalEdge = .leading
}
