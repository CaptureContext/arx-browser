import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import QuartzCore
import SwiftUI
import _ComposableArchitecture

/// Moves a window's page area with its sidebar when the space changes (DEV-1433), in the style
/// Settings › Appearance › Space transition chooses: Scroll, Lightweight or Magnetic. Instant
/// never makes one.
///
/// The sidebar's track drives it (`SidebarPageTransition`), so the fingers, a key and the
/// switcher's buttons move the page area on the same frames as the sidebar: under the fingers a
/// transform for each gesture event, with implicit animations off, and a landing handed to the
/// render server as one animation.
///
/// The real pages move. Each page's own view, the host of each pane the window shows
/// (`BrowserSurfacePages`) and the stage holding the page of the space coming in
/// (`MainPageStaging`), takes the transition's transform on its layer, about the page card's
/// centre: never a new frame, and never out of the window and back, which would hide the page and
/// show it again. The page coming in is the live staged page, in the window before the transition
/// starts and still not the active tab until it lands; at rest it's in place, so nothing is
/// swapped for it. The page card's SwiftUI parts hide meanwhile and its clips let go
/// (`BrowserPageAreaMotion`), so a page moves past the card's place. A Peek follows the page area
/// of the tab that opened it from the same motion. An empty page, which no page view draws, is a
/// card of the transition's own, moved the same way. No click, scroll or plain key reaches a page
/// while the page area moves.
@MainActor
@Observable
internal final class MainSpaceTransition {
	/// What the sidebar's track moves. Handed to the pager only while a style other than Instant
	/// is on.
	@ObservationIgnored
	internal let pageTransition: SidebarPageTransition

	/// Whether page areas are moving, or standing in for the page coming in until the hand-off.
	internal private(set) var isActive: Bool

	@ObservationIgnored
	internal var style: SpaceTransitionStyle

	/// The window's page area motion, from its Peek host: what the page card's SwiftUI parts and
	/// the Peek read.
	@ObservationIgnored
	internal var pageAreaMotion: BrowserPageAreaMotion?

	@ObservationIgnored
	internal weak var view: MainSpaceTransitionView? {
		didSet { if view == nil { finish() } }
	}

	@ObservationIgnored
	private let store: StoreOf<MainFeature>

	@ObservationIgnored
	private let surface: BrowserSurfaceClient

	@ObservationIgnored
	private let stage: BrowserSurfaceStageController

	/// The transition being drawn, between these two spaces.
	@ObservationIgnored
	private var spaces: (from: UUID, to: UUID)?

	/// A transition that started after the window had already selected where it's going, as a
	/// tab chosen in another space does: the page leaving is gone, so nothing is drawn.
	@ObservationIgnored
	private var isSkipping: Bool

	/// Whether the stage's page is moving in as the page coming in.
	@ObservationIgnored
	private var hasIncomingPage: Bool

	/// Watches the stage for the page coming in, until the transition lands.
	@ObservationIgnored
	private var watch: Task<Void, Never>?

	/// Waits, at rest, for the window to show the space and its page.
	@ObservationIgnored
	private var handOffWait: Task<Void, Never>?

	@ObservationIgnored
	private var signpost: InteractionSignposts.SpaceTransition?

	/// The track has come to rest on the space coming in, which the window selects next.
	@ObservationIgnored
	private var hasLanded: Bool

	/// How long the window may take to select the space after landing.
	private static let longestHandOff: Duration = .seconds(1)

	/// The fade of the transition's own card coming in, an empty page's, over the window's own.
	internal static let revealDuration: TimeInterval = 0.08

	internal init(
		store: StoreOf<MainFeature>,
		surface: BrowserSurfaceClient,
		stage: BrowserSurfaceStageController
	) {
		self.pageTransition = .init()
		self.isActive = false
		self.style = .instant
		self.store = store
		self.surface = surface
		self.stage = stage
		self.isSkipping = false
		self.hasIncomingPage = false
		self.hasLanded = false
		pageTransition.renderer = self
	}

	isolated deinit {
		watch?.cancel()
		handOffWait?.cancel()
	}

	/// The style went to Instant, or Reduce Motion came on: everything goes back at once.
	internal func cancel() {
		guard spaces != nil || isActive || isSkipping else { return }
		finish()
	}

	/// The window selected a space, which ends a landing that waits for it: the pages that left go
	/// back to their places in this same update, as the window's hosts take the page coming in.
	internal func spaceSelected() {
		guard let spaces, hasLanded, store.sidebar.spaceID.rawValue == spaces.to else { return }
		handOver()
		handOff()
	}

	/// The pages that left, kept off to the side since the landing, go back to their places, and
	/// the page card's own parts show again, in the update that selects the space: putting them
	/// back as the track came to rest, a turn before the selection, showed the page leaving in its
	/// place for a frame wherever the stage didn't cover it (3 Dec 2026).
	private func handOver() {
		view?.handOver()
		if pageAreaMotion?.isMoving == true { pageAreaMotion?.isMoving = false }
	}

	// MARK: - Steps

	private func begin(
		from: UUID,
		to: UUID
	) -> Bool {
		if isSkipping { return false }
		guard style != .instant, let view, view.window != nil else { return false }
		if let spaces, spaces.from == from {
			hasLanded = false
			handOffWait?.cancel()
			if spaces.to != to {
				self.spaces = (from, to)
				hasIncomingPage = false
				stage.isShownForTransition = false
				view.retarget(incomingContent: content(of: to), incomingAppearance: appearance(of: to))
				takeIncoming()
				watchIncoming()
			}
			return true
		}

		// Already gone where it's going: the page leaving has left the window.
		guard store.sidebar.spaceID.rawValue == from else {
			isSkipping = true
			return false
		}

		// One that hadn't handed off yet ends here, as the next one sets out from where it rests.
		if let signpost { InteractionSignposts.spaceTransitionEnded(signpost) }
		#if DEBUG
		if self.spaces != nil { MainSpaceTransitionProbe.update { $0.ended = true } }
		#endif
		watch?.cancel()
		handOffWait?.cancel()
		view.restore()
		spaces = (from, to)
		hasLanded = false
		hasIncomingPage = false
		stage.isShownForTransition = false
		stage.isHeldForTransition = true
		signpost = InteractionSignposts.spaceTransitionBegan(style.rawValue)
		view.begin(
			stage: stage.stageView,
			pages: Set(store.viewer.panes.compactMap(\.item.tab?.id)),
			outgoingContent: .of(selectedTab: store.viewer.item.tab?.id, isSplit: store.viewer.isSplit),
			incomingContent: content(of: to),
			incomingAppearance: appearance(of: to)
		)
		view.onOutgoingFrame = { [weak self] card in
			self?.pageAreaMotion?.outgoing = card
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.followedFrames += 1 }
			#endif
		}
		#if DEBUG
		MainSpaceTransitionProbe.began(style: style, from: from, to: to, cardSize: view.cardFrame.size, pages: view.outgoingFrames)
		#endif
		if let pageAreaMotion {
			pageAreaMotion.centre = view.cardCentreFromTop
			pageAreaMotion.outgoing = .resting
			if !pageAreaMotion.isMoving { pageAreaMotion.isMoving = true }
		}
		takeIncoming()
		if !isActive { isActive = true }
		watchIncoming()
		return true
	}

	/// What the page area of the space coming in shows until its page moves in: its empty page
	/// when it has no tab selected, else a blank card.
	private func content(of space: UUID) -> MainSpaceTransitionCardContent {
		.of(selectedTab: store.sidebar.organization.spaces[id: .init(rawValue: space)]?.selectedTabID, isSplit: false)
	}

	/// The appearance of the space coming in, which its card draws in: the window's environment
	/// has the selected space's.
	private func appearance(of space: UUID) -> AppearanceOverride? {
		store.sidebar.organization.appearance(ofSpace: .init(rawValue: space))
	}

	/// The tab the space coming in shows.
	private func incomingTab() -> BrowserCore.Tab.ID? {
		spaces.flatMap { store.sidebar.organization.spaces[id: .init(rawValue: $0.to)]?.selectedTabID }
	}

	/// The stage's page, once it's the selected tab of the space coming in and has drawn: it moves
	/// in from where the transition stands.
	private func takeIncoming() {
		guard
			!hasIncomingPage,
			!hasLanded,
			let view,
			let stageView = stage.stageView,
			let stagedTabID = stage.stagedTabID,
			incomingTab() == stagedTabID,

			// The engine may have declined to stage the page: only a page on the stage moves in,
			// and until then the card standing in for it stays (3 Dec 2026: a WebKit page, and a
			// page playing video, weren't staged, and the transition moved an empty stage).
			!stageView.subviews.isEmpty,
			surface.hasFrame(stagedTabID)
		else { return }

		view.takeIncoming(stage: stageView)
		stage.isShownForTransition = true
		hasIncomingPage = true
		InteractionSignposts.spaceTransitionIncomingDrawn()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.incomingDrawn = true }
		#endif
	}

	private func watchIncoming() {
		watch?.cancel()
		watch = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: BrowserPageFrames.pollInterval)
				guard !Task.isCancelled, let self, self.spaces != nil, !self.hasIncomingPage, !self.hasLanded
				else { return }
				self.takeIncoming()
			}
		}
	}

	/// At rest on `space`: every page is where it belongs, the page coming in on the stage over the
	/// card, until the window selects the space and its host takes the page.
	private func land(on space: UUID) {
		hasLanded = true
		watch?.cancel()
		InteractionSignposts.spaceTransitionLanded()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.landedOn = space }
		#endif
		view?.land()

		// At rest, a page that hasn't moved in shows in place as the stage presents it.
		stage.isHeldForTransition = false
		if store.sidebar.spaceID.rawValue == space {
			handOver()
			handOff()
			return
		}

		// The window selects the space once the landed frame is drawn (`spaceSelected`), or not
		// at all if something else chose first.
		handOffWait?.cancel()
		handOffWait = Task { @MainActor [weak self] in
			try? await Task.sleep(for: Self.longestHandOff)
			guard !Task.isCancelled, let self else { return }
			self.finish()
		}
	}

	private func handOff() {
		handOffWait?.cancel()
		let tabID: BrowserCore.Tab.ID? = store.viewer.item.tab?.id
		handOffWait = Task { @MainActor [weak self] in
			let start: ContinuousClock.Instant = .now
			while !Task.isCancelled, ContinuousClock.now - start < Self.longestHandOff {
				guard let self else { return }

				// A Split View's panes aren't one tab: they've had the landing to draw.
				if let tabID, !self.surface.hasFrame(tabID) {
					try? await Task.sleep(for: BrowserPageFrames.pollInterval)
					continue
				}
				break
			}

			// A frame for the selection's own update to reach the screen.
			try? await Task.sleep(for: BrowserPageFrames.pollInterval * 2)
			guard !Task.isCancelled, let self else { return }
			self.finish(fading: true)
		}
	}

	private func finish(fading: Bool = false) {
		watch?.cancel()
		watch = nil
		handOffWait?.cancel()
		handOffWait = nil
		if let signpost {
			InteractionSignposts.spaceTransitionEnded(signpost)
			self.signpost = nil
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.ended = true }
			#endif
		}
		spaces = nil
		isSkipping = false
		hasLanded = false
		hasIncomingPage = false
		stage.isShownForTransition = false
		stage.isHeldForTransition = false
		if let pageAreaMotion {
			if pageAreaMotion.isMoving { pageAreaMotion.isMoving = false }
			pageAreaMotion.outgoing = .resting
		}
		if isActive { isActive = false }
		view?.onOutgoingFrame = nil
		view?.end(fading: fading)
	}
}

extension MainSpaceTransition: SidebarPageTransitionRenderer {
	internal func pageTransition(_ step: SidebarPageTransitionStep) {
		switch step {
		case let .show(from, to, direction, progress):
			guard begin(from: from, to: to) else { return }
			view?.show(style: style, direction: direction, progress: progress)
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.shownFrames += 1 }
			#endif

		case let .play(from, to, direction, progresses, interval):
			guard begin(from: from, to: to) else { return }
			view?.play(style: style, direction: direction, progresses: progresses, every: interval)
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.landings += 1 }
			#endif

		case let .rest(from, space):
			guard !isSkipping, spaces != nil else {
				isSkipping = false
				return
			}
			if space == from {
				#if DEBUG
				MainSpaceTransitionProbe.update { $0.landedOn = space }
				#endif
				finish()
			} else {
				land(on: space)
			}
		}
	}
}

// MARK: - The view

/// What a page area of the transition's own shows (DEV-1433).
internal enum MainSpaceTransitionCardContent: Equatable, Sendable {
	/// A page: its own view moves, and the card only stands in, blank, until it can.
	case page

	/// The space's empty page, which no page view draws: the card draws it.
	case emptyPage

	/// Split View's panes, which move themselves.
	case panes

	/// What the page area of a space shows: its pane's page, Split View's panes, or the empty
	/// page when nothing is selected.
	internal static func of(
		selectedTab: BrowserCore.Tab.ID?,
		isSplit: Bool
	) -> Self {
		if isSplit { return .panes }
		return selectedTab == nil ? .emptyPage : .page
	}
}

/// Over the page card, a page card's margin wider and clipped there: the cards of the
/// transition's own (an empty page, or a blank stand-in for a page coming in that hasn't drawn),
/// and, while the page area moves, the one thing a click or a scroll over it reaches. It moves the
/// real pages' views by their layers (`MainPageMover`).
internal final class MainSpaceTransitionView: NSView {
	private static let fadeKey: String = "spaceTransitionFade"

	private let outgoing: MainSpaceTransitionCardView
	private let incoming: MainSpaceTransitionCardView

	/// The pages leaving, and the stage's page coming in once it has drawn.
	private var outgoingPages: [MainPageMover] = []
	private var incomingPage: MainPageMover?

	/// What the page area coming in shows of its own until its page moves in.
	private var incomingContent: MainSpaceTransitionCardContent = .page

	/// Where the page area coming in stands now, for a page that joins it mid-way.
	private var incomingCard: SpaceTransitionCard = .resting

	/// The space coming in's appearance, which its page's ground takes.
	private var incomingAppearance: AppearanceOverride?

	/// The page card, in this view, from the stage that lies over it.
	private var cardRect: CGRect = .zero

	/// Counts transitions, so a fade that ends after the next one began leaves it alone.
	private var generation: Int = 0

	/// Whether clicks, scrolls and plain keys stop here.
	private var intercepts: Bool = false
	private var keyMonitor: Any?

	/// Publishes the page area leaving's place on every frame of a landing, for the Peek.
	private var landing: (link: CADisplayLink, start: CFTimeInterval, interval: TimeInterval, cards: [SpaceTransitionCard])?

	/// The landing of the page area coming in, for a page that joins it mid-way.
	private var incomingLanding: (start: CFTimeInterval, interval: TimeInterval, cards: [SpaceTransitionCard])?

	/// The window's environment, which the cards' SwiftUI content draws with.
	internal var environment: EnvironmentValues = .init()

	/// Hears the page area leaving's place, under the fingers and on each frame of a landing.
	internal var onOutgoingFrame: ((SpaceTransitionCard) -> Void)?

	/// The page card, where the page areas rest.
	internal var cardFrame: CGRect { cardRect }

	/// The page card's centre, from the window content's top-left.
	internal var cardCentreFromTop: CGPoint {
		guard let contentView = window?.contentView else { return .zero }
		let centre = contentView.convert(CGPoint(x: cardRect.midX, y: cardRect.midY), from: self)
		return .init(x: centre.x, y: contentView.isFlipped ? centre.y : contentView.bounds.height - centre.y)
	}

	/// Where each page leaving is, in the card's coordinates.
	internal var outgoingFrames: [CGRect] {
		outgoingPages.compactMap { $0.frame(in: self) }.map { $0.offsetBy(dx: -cardRect.minX, dy: -cardRect.minY) }
	}

	/// Whether the stage's page is moving in.
	internal var hasIncomingPage: Bool { incomingPage != nil }

	/// The views of the pages moving now.
	private var movingViews: [NSView] {
		(outgoingPages + [incomingPage].compactMap { $0 }).compactMap(\.movingView)
	}

	internal init() {
		self.outgoing = .init(frame: .zero)
		self.incoming = .init(frame: .zero)
		super.init(frame: .zero)
		wantsLayer = true
		layer?.masksToBounds = true
		for card in [outgoing, incoming] {
			card.frame = bounds
			card.autoresizingMask = [.width, .height]
			card.isHidden = true
			addSubview(card)
		}
		setAccessibilityElement(false)
		setAccessibilityHidden(true)
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	isolated deinit {
		if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
		landing?.link.invalidate()
	}

	// MARK: Input

	/// While the page area moves, every click and scroll over it stops here; at rest, none does.
	internal override func hitTest(_ point: NSPoint) -> NSView? {
		intercepts && frame.contains(point) ? self : nil
	}

	internal override func mouseDown(with event: NSEvent) {}
	internal override func mouseUp(with event: NSEvent) {}
	internal override func mouseDragged(with event: NSEvent) {}
	internal override func rightMouseDown(with event: NSEvent) {}
	internal override func otherMouseDown(with event: NSEvent) {}
	internal override func scrollWheel(with event: NSEvent) {}
	internal override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

	private func intercept(_ on: Bool) {
		guard intercepts != on else { return }
		intercepts = on
		if on {
			// Keys without ⌘, ⌥ or ⌃ go to the focused page: they stop while it moves. Shortcuts
			// still work, so ⌥⌘→ pressed again goes on to the next space.
			// Only a key for a moving page stops: one for the address or the command bar, opened
			// by a shortcut meanwhile, goes on.
			keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
				guard
					let self,
					event.window === self.window,
					event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
					let responder = self.window?.firstResponder as? NSView,
					self.movingViews.contains(where: { responder.isDescendant(of: $0) })
				else { return event }
				return nil
			}
		} else if let keyMonitor {
			NSEvent.removeMonitor(keyMonitor)
			self.keyMonitor = nil
		}
	}

	private func withoutActions(_ change: () -> Void) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		change()
		CATransaction.commit()
	}

	/// The page card's ground at `size`, in the window's environment and `appearance`, the space's
	/// own when it isn't the selected one's: the same SwiftUI view the card draws, drawn once, so
	/// it matches in light, dark and every space's theme and costs nothing on a frame.
	private func ground(
		size: CGSize,
		appearance: AppearanceOverride?
	) -> CGImage? {
		guard size.width > 0, size.height > 0 else { return nil }
		let environment = environment
		let renderer = ImageRenderer(content:
			BrowserPageGround(opacity: 1)
				.frame(width: size.width, height: size.height)
				.spaceAppearance(appearance)
				.transformEnvironment(\.self) { $0 = environment }
		)
		renderer.scale = window?.backingScaleFactor ?? 2
		return renderer.cgImage
	}

	/// The page card's centre, in the window.
	private var cardCentreInWindow: CGPoint {
		convert(CGPoint(x: cardRect.midX, y: cardRect.midY), to: nil)
	}

	// MARK: Transition

	/// Sets out: the hosts showing `pages` over the page card move from here as the page area
	/// leaving, or `outgoingContent`'s card for an empty page; the page area coming in shows
	/// `incomingContent` until its page moves in.
	internal func begin(
		stage: NSView?,
		pages: Set<BrowserCore.Tab.ID>,
		outgoingContent: MainSpaceTransitionCardContent,
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?
	) {
		guard let layer, let contentView = window?.contentView else { return }
		if let stage {
			cardRect = stage.convert(stage.bounds, to: self)
		} else {
			cardRect = bounds.insetBy(dx: BrowserMetrics.PageCard.inset, dy: BrowserMetrics.PageCard.inset)
		}
		generation += 1
		self.incomingContent = incomingContent
		self.incomingAppearance = incomingAppearance
		let centre: CGPoint = cardCentreInWindow
		withoutActions {
			layer.opacity = 1
			layer.removeAnimation(forKey: Self.fadeKey)
			outgoing.prepare(in: cardRect, content: outgoingContent, environment: environment)
			outgoing.isHidden = outgoingContent != .emptyPage
			outgoing.place(.resting)
			incoming.prepare(in: cardRect, content: incomingContent, appearance: incomingAppearance, environment: environment)
			incoming.isHidden = false
			incomingCard = .init(translation: bounds.width * 2, scale: 1, dim: 0)
			incoming.place(incomingCard)
			takeOutgoing(
				BrowserSurfacePages.pages(under: contentView, in: self)
					.filter { pages.contains($0.tabID) && $0.frame.intersects(cardRect) }
					.compactMap(\.view),
				centre: centre
			)

			// A tab with no page view of its own, a chat, leaves as a blank card: what it shows
			// hides while the page area moves.
			if outgoingContent == .page, outgoingPages.isEmpty { outgoing.isHidden = false }
		}
		intercept(true)
	}

	/// The pages' views leaving, which move from here over the page card's ground.
	internal func takeOutgoing(
		_ views: [NSView],
		centre: CGPoint
	) {
		outgoingPages = views.compactMap { view in
			MainPageMover(view, centre: centre, ground: ground(size: view.bounds.size, appearance: nil))
		}
	}

	/// The space coming in changed: its card starts over with `content`.
	internal func retarget(
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?
	) {
		self.incomingContent = incomingContent
		self.incomingAppearance = incomingAppearance
		withoutActions {
			incomingPage?.restore()
			incomingPage = nil
			incoming.prepare(in: cardRect, content: incomingContent, appearance: incomingAppearance, environment: environment)
			incoming.isHidden = false
			incoming.place(incomingCard)
		}
	}

	/// The stage's page moves in from where the page area coming in stands; the card standing in
	/// for it goes.
	internal func takeIncoming(stage: NSView) {
		let centre: CGPoint = cardCentreInWindow
		withoutActions {
			incomingPage?.restore()
			incomingPage = MainPageMover(stage, centre: centre, ground: ground(size: stage.bounds.size, appearance: incomingAppearance))
			incomingPage?.place(incomingCard)

			// Mid-landing, it goes on from where the landing is now.
			if let incomingLanding {
				let elapsed: CFTimeInterval = CACurrentMediaTime() - incomingLanding.start
				let index: Int = min(max(Int(elapsed / incomingLanding.interval), 0), incomingLanding.cards.count - 1)
				let remaining = Array(incomingLanding.cards[index...])
				if remaining.count > 1 {
					incomingPage?.play(remaining, duration: incomingLanding.interval * Double(remaining.count - 1))
				}
			}
			if incomingContent == .page { incoming.isHidden = true }
		}
	}

	internal func show(
		style: SpaceTransitionStyle,
		direction: CGFloat,
		progress: CGFloat
	) {
		stopLanding()
		incomingLanding = nil
		let cards = SpaceTransitionLayout.cards(style: style, progress: progress, direction: direction, width: cardRect.width)
		incomingCard = cards.incoming
		withoutActions {
			for page in outgoingPages { page.place(cards.outgoing) }
			incomingPage?.place(cards.incoming)
			outgoing.place(cards.outgoing)
			incoming.place(cards.incoming)
		}
		onOutgoingFrame?(cards.outgoing)
	}

	/// Hands the landing to the render server, as the sidebar's pages are (`SidebarSlidLayerView`).
	internal func play(
		style: SpaceTransitionStyle,
		direction: CGFloat,
		progresses: [CGFloat],
		every interval: TimeInterval
	) {
		guard let last = progresses.last else { return }
		guard progresses.count > 1 else {
			show(style: style, direction: direction, progress: last)
			return
		}
		let frames = progresses.map {
			SpaceTransitionLayout.cards(style: style, progress: $0, direction: direction, width: cardRect.width)
		}
		let duration: TimeInterval = interval * Double(progresses.count - 1)
		let outgoingCards = frames.map(\.outgoing)
		let incomingCards = frames.map(\.incoming)
		incomingCard = incomingCards[incomingCards.count - 1]
		incomingLanding = (CACurrentMediaTime(), interval, incomingCards)
		withoutActions {
			for page in outgoingPages { page.play(outgoingCards, duration: duration) }
			incomingPage?.play(incomingCards, duration: duration)
			outgoing.play(outgoingCards, duration: duration)
			incoming.play(incomingCards, duration: duration)
		}
		startLanding(outgoingCards, every: interval)
	}

	/// The Peek follows the landing on the main thread, a frame at a time, from the same cards.
	private func startLanding(
		_ cards: [SpaceTransitionCard],
		every interval: TimeInterval
	) {
		stopLanding()
		guard onOutgoingFrame != nil else { return }
		let link = displayLink(target: self, selector: #selector(landingFrame(_:)))
		link.add(to: .main, forMode: .common)
		landing = (link, CACurrentMediaTime(), interval, cards)
	}

	@objc
	private func landingFrame(_ link: CADisplayLink) {
		guard let landing else { return }
		let index = Int(((link.targetTimestamp - landing.start) / landing.interval).rounded())
		let card = landing.cards[min(max(index, 0), landing.cards.count - 1)]
		onOutgoingFrame?(card)
		if index >= landing.cards.count - 1 { stopLanding() }
	}

	private func stopLanding() {
		landing?.link.invalidate()
		landing = nil
	}

	/// Landed: the page coming in is in place, on the stage over the card until the window's host
	/// takes it, and the transition's own card coming in stands until the hand-off. The pages
	/// leaving stay off to the side until `handOver()`.
	internal func land() {
		stopLanding()
		incomingLanding = nil
		withoutActions {
			incomingPage?.place(.resting)
			outgoing.isHidden = true
			outgoing.clear()
			incoming.place(.resting)
		}
		intercept(false)
	}

	/// The pages leaving go back to their places, in the update that selects the space.
	internal func handOver() {
		withoutActions {
			for page in outgoingPages { page.restore() }
			outgoingPages = []
		}
	}

	/// Every page's layer as it was, now.
	internal func restore() {
		stopLanding()
		incomingLanding = nil
		withoutActions {
			for page in outgoingPages { page.restore() }
			outgoingPages = []
			incomingPage?.restore()
			incomingPage = nil
		}
		intercept(false)
	}

	internal func end(fading: Bool) {
		guard let layer else { return }
		restore()
		let clear: () -> Void = { [outgoing, incoming] in
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			for card in [outgoing, incoming] {
				card.clear()
				card.isHidden = true
			}
			layer.removeAnimation(forKey: Self.fadeKey)
			layer.opacity = 1
			CATransaction.commit()
		}

		// Only a card of the transition's own fades, with the live page under it.
		guard fading, !incoming.isHidden else { return clear() }
		let generation: Int = generation
		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self] in
			MainActor.assumeIsolated {
				// Unless another transition has begun meanwhile.
				if self?.generation == generation { clear() }
			}
		}
		let fade = CABasicAnimation(keyPath: "opacity")
		fade.fromValue = 1
		fade.toValue = 0
		fade.duration = MainSpaceTransition.revealDuration
		layer.opacity = 0
		layer.add(fade, forKey: Self.fadeKey)
		CATransaction.commit()
	}
}

/// A real page's view moving with its page area (DEV-1433): its layer takes the transition's
/// transform about the page card's centre, a dim over it, and the card's corners, which its
/// SwiftUI clip doesn't give it while it moves. Nothing of the view's frame or its place in the
/// window changes; `restore()` puts its layer back as it was.
@MainActor
internal final class MainPageMover {
	private static let playKey: String = "spaceTransition"

	private weak var view: NSView?
	private let dim: CALayer

	/// The page card's centre from the point the layer's transform turns about, its anchor, in
	/// the layer's superlayer.
	internal let about: CGPoint
	private let cornerRadius: CGFloat
	private let cornerCurve: CALayerCornerCurve
	private let masksToBounds: Bool

	/// The page card's ground under the page, which moves with it.
	private let ground: CALayer

	/// - Parameters:
	///   - centre: The page card's centre, in the window.
	///   - ground: A picture of the page card's ground at the view's size, drawn under the page.
	internal init?(
		_ view: NSView,
		centre: CGPoint,
		ground image: CGImage? = nil
	) {
		guard let layer = view.layer, let superview = view.superview else { return nil }
		self.view = view
		self.dim = .init()
		self.ground = .init()
		let inSuperview: CGPoint = superview.convert(centre, from: nil)
		let inSuperlayer: CGPoint = superview.layer == nil ? inSuperview : superview.convertToLayer(inSuperview)
		self.about = .init(x: inSuperlayer.x - layer.position.x, y: inSuperlayer.y - layer.position.y)
		self.cornerRadius = layer.cornerRadius
		self.cornerCurve = layer.cornerCurve
		self.masksToBounds = layer.masksToBounds
		dim.backgroundColor = .black
		dim.opacity = 0
		dim.zPosition = 10_000
		dim.frame = layer.bounds
		layer.addSublayer(dim)
		if let image {
			ground.contents = image
			ground.contentsGravity = .resize
			ground.zPosition = -10_000
			ground.frame = layer.bounds
			layer.insertSublayer(ground, at: 0)
		}
		layer.cornerRadius = BrowserMetrics.PageCard.cornerRadius
		layer.cornerCurve = .continuous
		layer.masksToBounds = true
	}

	/// The page's view, while it's there.
	internal var movingView: NSView? { view }

	/// Where the view is, in `space`, as it rests.
	internal func frame(in space: NSView) -> CGRect? {
		view.map { $0.convert($0.bounds, to: space) }
	}

	internal func place(_ card: SpaceTransitionCard) {
		guard let layer = view?.layer else { return }
		layer.removeAnimation(forKey: Self.playKey)
		dim.removeAnimation(forKey: Self.playKey)
		layer.transform = card.transform(about: about)
		dim.opacity = Float(card.dim)
	}

	internal func play(
		_ cards: [SpaceTransitionCard],
		duration: TimeInterval
	) {
		guard let layer = view?.layer, let last = cards.last else { return }
		let move = CAKeyframeAnimation(keyPath: "transform")
		move.values = cards.map { NSValue(caTransform3D: $0.transform(about: about)) }
		let dimming = CAKeyframeAnimation(keyPath: "opacity")
		dimming.values = cards.map { Float($0.dim) }
		for animation in [move, dimming] {
			animation.calculationMode = .linear
			animation.duration = duration
			animation.fillMode = .both
			animation.isRemovedOnCompletion = false
		}
		place(last)
		layer.add(move, forKey: Self.playKey)
		dim.add(dimming, forKey: Self.playKey)
	}

	internal func restore() {
		dim.removeFromSuperlayer()
		ground.removeFromSuperlayer()
		guard let layer = view?.layer else { return }
		layer.removeAnimation(forKey: Self.playKey)
		layer.transform = CATransform3DIdentity
		layer.cornerRadius = cornerRadius
		layer.cornerCurve = cornerCurve
		layer.masksToBounds = masksToBounds
	}
}

/// A page area of the transition's own, as wide as the transition's view: the page card's SwiftUI
/// content (a blank ground, or the space's empty page) and a dim over it. It moves by its layer's
/// `sublayerTransform`, about the page card's centre, so nothing in it is laid out again on a
/// frame, as the sidebar's slid layers move (`SidebarSlidLayerView`).
internal final class MainSpaceTransitionCardView: NSView {
	private static let playKey: String = "spaceTransition"

	private let host: NSHostingView<AnyView>
	private let dimView: MainLayerHostingView

	/// The page card's centre, in this view's layer.
	private var centre: CGPoint = .zero

	internal override init(frame: NSRect) {
		self.host = .init(rootView: AnyView(EmptyView()))
		self.dimView = .init()
		super.init(frame: frame)
		wantsLayer = true
		host.sizingOptions = []
		host.safeAreaRegions = []
		addSubview(host)
		addSubview(dimView)
		dimView.hostedLayer.backgroundColor = .black
		dimView.hostedLayer.opacity = 0
		dimView.hostedLayer.cornerCurve = .continuous
		dimView.hostedLayer.cornerRadius = BrowserMetrics.PageCard.cornerRadius
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

	/// - Parameter appearance: The card's space's appearance, when it isn't the selected one's,
	///   which the window's environment already has.
	internal func prepare(
		in rect: CGRect,
		content: MainSpaceTransitionCardContent,
		appearance: AppearanceOverride? = nil,
		environment: EnvironmentValues
	) {
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		layer?.sublayerTransform = CATransform3DIdentity
		for child in [host, dimView] as [NSView] where child.frame != rect {
			child.frame = rect
		}
		centre = convertToLayer(.init(x: rect.midX, y: rect.midY))
		host.rootView = AnyView(
			MainSpaceTransitionCard(content: content)
				.spaceAppearance(appearance)

				// The card moves whole: its ground and its clip stay, as they would at rest.
				.environment(\.browserPageAreaMotion, nil)
				.transformEnvironment(\.self) { $0 = environment }
		)
		host.layoutSubtreeIfNeeded()
	}

	internal func place(_ card: SpaceTransitionCard) {
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		layer?.sublayerTransform = card.transform(about: pivot)
		dimView.hostedLayer.opacity = Float(card.dim)
	}

	internal func play(
		_ cards: [SpaceTransitionCard],
		duration: TimeInterval
	) {
		guard let layer, let last = cards.last else { return }
		let pivot: CGPoint = pivot
		let move = CAKeyframeAnimation(keyPath: "sublayerTransform")
		move.values = cards.map { NSValue(caTransform3D: $0.transform(about: pivot)) }
		let dim = CAKeyframeAnimation(keyPath: "opacity")
		dim.values = cards.map { Float($0.dim) }
		for animation in [move, dim] {
			animation.calculationMode = .linear
			animation.duration = duration
			animation.fillMode = .both
			animation.isRemovedOnCompletion = false
		}
		place(last)
		layer.add(move, forKey: Self.playKey)
		dimView.hostedLayer.add(dim, forKey: Self.playKey)
	}

	/// Lets the SwiftUI content go, so nothing draws at rest.
	internal func clear() {
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		host.rootView = AnyView(EmptyView())
	}

	/// The page card's centre from the point a `sublayerTransform` turns about, the layer's anchor.
	private var pivot: CGPoint {
		guard let layer else { return centre }
		let anchor = CGPoint(
			x: layer.bounds.minX + layer.anchorPoint.x * layer.bounds.width,
			y: layer.bounds.minY + layer.anchorPoint.y * layer.bounds.height
		)
		return .init(x: centre.x - anchor.x, y: centre.y - anchor.y)
	}
}

/// A view whose layer is its own, for a layer added by hand: the dim.
internal final class MainLayerHostingView: NSView {
	internal let hostedLayer: CALayer

	internal init() {
		self.hostedLayer = .init()
		super.init(frame: .zero)
		layer = hostedLayer
		wantsLayer = true
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A page area's own content during a transition: a blank page card standing in for a page that
/// can't move yet, or the space's empty page.
private struct MainSpaceTransitionCard: View {
	let content: MainSpaceTransitionCardContent

	var body: some View {
		switch content {
		case .page:
			BrowserPageGround()
				.browserPageCard()

		case .emptyPage:
			ZStack {
				BrowserPageGround()
				BrowserEmptyPage()
			}
			.browserPageCard()

		case .panes:
			Color.clear
		}
	}
}

// MARK: - SwiftUI

/// Over the page card while a space transition is on: the transition's own cards, and nothing at
/// rest. It takes clicks only while the page area moves, so none reaches a moving page.
internal struct MainSpaceTransitionOverlay: View {
	internal let transition: MainSpaceTransition

	internal var body: some View {
		MainSpaceTransitionLayers(transition: transition)
			.padding(-BrowserMetrics.PageCard.inset)
			.clipped()
			.allowsHitTesting(transition.isActive)
			.accessibilityHidden(true)
	}
}

private struct MainSpaceTransitionLayers: NSViewRepresentable {
	let transition: MainSpaceTransition

	func makeCoordinator() -> MainSpaceTransition { transition }

	func makeNSView(context: Context) -> MainSpaceTransitionView {
		let view = MainSpaceTransitionView()
		transition.view = view
		return view
	}

	func updateNSView(
		_ view: MainSpaceTransitionView,
		context: Context
	) {
		view.environment = context.environment
		if transition.view !== view { transition.view = view }
	}

	/// Taken away mid-transition, as turning the style to Instant does: every page goes back first.
	static func dismantleNSView(
		_ view: MainSpaceTransitionView,
		coordinator transition: MainSpaceTransition
	) {
		view.end(fading: false)
		if transition.view === view { transition.view = nil }
	}
}

#if DEBUG
/// What the space transitions moved, for the overnight smoke (DEV-1433): a debug build's record,
/// read by AppFeature's `SpaceTransitionSmoke`.
@MainActor
public enum MainSpaceTransitionProbe {
	public struct Record: Equatable, Sendable {
		public var style: SpaceTransitionStyle
		public var from: UUID
		public var to: UUID

		/// The page card's size, and each page view that moved as the page area leaving, in the
		/// card's coordinates: the page, or each Split View pane.
		public var cardSize: CGSize
		public var outgoingPages: [CGRect]

		/// Whether the stage's page moved in before the transition ended.
		public var incomingDrawn: Bool

		/// Frames moved under the fingers, and landings handed to the render server.
		public var shownFrames: Int
		public var landings: Int

		/// Frames of the motion a Peek over the page leaving follows (`BrowserPageAreaMotion`).
		public var followedFrames: Int

		/// Where the track came to rest, and whether the live page took over.
		public var landedOn: UUID?
		public var ended: Bool
	}

	public private(set) static var records: [Record] = []

	internal static func began(
		style: SpaceTransitionStyle,
		from: UUID,
		to: UUID,
		cardSize: CGSize,
		pages: [CGRect]
	) {
		records.append(.init(
			style: style,
			from: from,
			to: to,
			cardSize: cardSize,
			outgoingPages: pages,
			incomingDrawn: false,
			shownFrames: 0,
			landings: 0,
			followedFrames: 0,
			landedOn: nil,
			ended: false
		))
	}

	internal static func update(_ change: (inout Record) -> Void) {
		guard !records.isEmpty else { return }
		change(&records[records.count - 1])
	}
}
#endif
