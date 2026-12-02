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
/// switcher's buttons move the page area on the same frames as the sidebar, and a landing is
/// handed to the render server whole.
///
/// The live pages are never moved or scaled: a scale on a page's ancestors changes the size
/// Chromium reads for the page (DEV-1424), and moving them would lay them out again. Each page
/// area is drawn instead from mirrors of its pages' layers: a `CALayerHost` for each context
/// Chromium draws a page into, so the mirror is the page as it is now, video and all, at no cost
/// to the page. The page area leaving is every page drawn over the page card as the transition
/// starts, split panes and a Peek over its tab included, so the Peek moves and scales with the
/// tab that opened it. The page area coming in is the page the stage is keeping drawing for the
/// space the sidebar is uncovering (`MainPageStaging`), mirrored as soon as it has drawn; until
/// then, and for a space showing a Split View, whose panes aren't staged, it's an empty card.
///
/// At rest on another space the card coming in stays over the window until the window has
/// selected that space and its page has drawn, then fades out over the live page.
@MainActor
@Observable
internal final class MainSpaceTransition {
	/// What the sidebar's track moves. Handed to the pager only while a style other than Instant
	/// is on.
	@ObservationIgnored
	internal let pageTransition: SidebarPageTransition

	/// Whether page areas are being drawn over the window, so the backdrop behind them shows.
	internal private(set) var isActive: Bool

	@ObservationIgnored
	internal var style: SpaceTransitionStyle

	/// Told while page areas move, so the window's Peek hides and its mirror moves instead.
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

	/// The page coming in, mirrored from the stage, and the contexts it was mirrored from.
	@ObservationIgnored
	private var incomingSignature: Set<UInt64>

	/// Watches the stage for the page coming in to draw, until the transition ends.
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

	/// How long the card coming in may wait over the window for the live page after landing.
	private static let longestHandOff: Duration = .seconds(1)

	/// The fade from the card coming in to the live page under it, as Interspace's reveal.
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
		self.incomingSignature = []
		self.hasLanded = false
		pageTransition.renderer = self
	}

	isolated deinit {
		watch?.cancel()
		handOffWait?.cancel()
	}

	/// The style went to Instant, or Reduce Motion came on: whatever is drawn goes at once.
	internal func cancel() {
		guard spaces != nil || isActive || isSkipping else { return }
		finish()
	}

	/// The window selected a space, which ends a landing that waits for it.
	internal func spaceSelected() {
		guard let spaces, hasLanded, store.sidebar.spaceID.rawValue == spaces.to else { return }
		handOff()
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
				view.retarget(incomingContent: content(of: to), incomingAppearance: appearance(of: to))
				incomingSignature = []
				mirrorIncoming()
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
		spaces = (from, to)
		hasLanded = false
		signpost = InteractionSignposts.spaceTransitionBegan(style.rawValue)
		view.begin(
			stage: stage.stageView,
			outgoingContent: .of(selectedTab: store.viewer.item.tab?.id, isSplit: store.viewer.isSplit),
			incomingContent: content(of: to),
			incomingAppearance: appearance(of: to)
		)
		#if DEBUG
		MainSpaceTransitionProbe.began(style: style, from: from, to: to, cardSize: view.cardFrame.size, pages: view.outgoingPages)
		#endif
		incomingSignature = []
		mirrorIncoming()
		if !isActive { isActive = true }

		// After the mirror was taken: a hidden Peek isn't mirrored.
		if pageAreaMotion?.isMoving == false { pageAreaMotion?.isMoving = true }
		watchIncoming()
		return true
	}

	/// What the page area of the space coming in shows before its page is mirrored: its empty page
	/// when it has no tab selected. A Split View's panes aren't staged, so it shows a blank card.
	private func content(of space: UUID) -> MainSpaceTransitionCardContent {
		.of(selectedTab: store.sidebar.organization.spaces[id: .init(rawValue: space)]?.selectedTabID, isSplit: false)
	}

	/// The appearance of the space coming in, which its card draws in: the window's environment
	/// has the selected space's.
	private func appearance(of space: UUID) -> AppearanceOverride? {
		store.sidebar.organization.appearance(ofSpace: .init(rawValue: space))
	}

	/// The page the stage holds, when it's the selected tab of the space coming in.
	private func mirrorIncoming() {
		guard
			let spaces,
			let view,
			let stageView = stage.stageView,
			let stagedTabID = stage.stagedTabID,
			store.sidebar.organization.spaces[id: .init(rawValue: spaces.to)]?.selectedTabID == stagedTabID
		else { return }

		let signature: Set<UInt64> = MainLayerMirror.signature(in: stageView)
		guard !signature.isEmpty, signature != incomingSignature, surface.hasFrame(stagedTabID) else { return }
		incomingSignature = signature
		view.mirrorIncoming(from: stageView)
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
				guard !Task.isCancelled, let self, self.spaces != nil else { return }
				self.mirrorIncoming()
			}
		}
	}

	/// At rest on `space`: the card coming in waits over the window until the window shows it.
	private func land(on space: UUID) {
		hasLanded = true
		InteractionSignposts.spaceTransitionLanded()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.landedOn = space }
		#endif
		view?.land()
		if store.sidebar.spaceID.rawValue == space {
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

			// A frame for the selection's own update to reach the screen under the card.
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
		incomingSignature = []

		// The backdrop is SwiftUI's and the page areas are layers: both go in the same update, so
		// neither shows without the other.
		if isActive {
			withAnimation(fading ? .linear(duration: Self.revealDuration) : nil) { isActive = false }
		}
		if pageAreaMotion?.isMoving == true { pageAreaMotion?.isMoving = false }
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

/// What a page area shows under its pages' mirrors (DEV-1433).
internal enum MainSpaceTransitionCardContent: Equatable, Sendable {
	/// A page card's ground, with the page's mirror over it, or blank until the page has drawn.
	case page

	/// The space's empty page, which no Chromium page draws: the card draws it itself.
	case emptyPage

	/// Split View's panes, each a card of its own: nothing between them but the window.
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

/// Where a window's page areas are drawn during a space transition: over the page card, a little
/// wider so the card's margins are covered, and clipped there, so the page areas slide in and out
/// under the window's edges and the sidebar.
internal final class MainSpaceTransitionView: NSView {
	private static let fadeKey: String = "spaceTransitionFade"

	private let outgoing: MainSpaceTransitionCardView
	private let incoming: MainSpaceTransitionCardView

	/// The page card, in this view, from the stage that lies over it.
	private var cardRect: CGRect = .zero

	/// Counts transitions, so a fade that ends after the next one began leaves it alone.
	private var generation: Int = 0

	/// The window's environment, which the cards' SwiftUI content draws with.
	internal var environment: EnvironmentValues = .init()

	/// The page card, where the page areas rest.
	internal var cardFrame: CGRect { cardRect }

	/// Where each page mirrored as the page area leaving clips, in the card's coordinates.
	internal var outgoingPages: [CGRect] { outgoing.pageFrames }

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

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

	private func withoutActions(_ change: () -> Void) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		change()
		CATransaction.commit()
	}

	/// Mirrors what the window draws over the page card now, the stage left out, as the page area
	/// leaving, over `outgoingContent`; the page area coming in shows `incomingContent` until its
	/// page is mirrored.
	internal func begin(
		stage: NSView?,
		outgoingContent: MainSpaceTransitionCardContent,
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?
	) {
		guard let layer, let root = window?.contentView?.layer else { return }
		if let stage {
			cardRect = stage.convert(stage.bounds, to: self)
		} else {
			cardRect = bounds.insetBy(dx: BrowserMetrics.PageCard.inset, dy: BrowserMetrics.PageCard.inset)
		}
		generation += 1
		withoutActions {
			layer.opacity = 1
			layer.removeAnimation(forKey: Self.fadeKey)
			outgoing.prepare(in: cardRect, content: outgoingContent, environment: environment)
			incoming.prepare(in: cardRect, content: incomingContent, appearance: incomingAppearance, environment: environment)
			outgoing.isHidden = false
			incoming.isHidden = false
			outgoing.place(.resting)
			outgoing.setMirrors(MainLayerMirror.mirrors(
				under: root,
				in: outgoing.pagesLayer,
				region: true,
				excluding: [layer, stage?.layer].compactMap { $0 },
				includesTransparent: false
			))

			// Out of sight until the first frame places it.
			incoming.place(.init(translation: bounds.width * 2, scale: 1, dim: 0))
		}
	}

	/// The space coming in changed: its card starts over with `content`.
	internal func retarget(
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?
	) {
		withoutActions {
			incoming.prepare(in: cardRect, content: incomingContent, appearance: incomingAppearance, environment: environment)
			incoming.setMirrors([])
		}
	}

	/// Mirrors the page on the stage, transparent as it is, as the page area coming in.
	internal func mirrorIncoming(from stage: NSView) {
		guard let stageLayer = stage.layer else { return }
		withoutActions {
			incoming.setMirrors(MainLayerMirror.mirrors(
				under: stageLayer,
				in: incoming.pagesLayer,
				region: false,
				excluding: [],
				includesTransparent: true
			))
		}
	}

	internal func show(
		style: SpaceTransitionStyle,
		direction: CGFloat,
		progress: CGFloat
	) {
		let cards = SpaceTransitionLayout.cards(style: style, progress: progress, direction: direction, width: cardRect.width)
		withoutActions {
			outgoing.place(cards.outgoing)
			incoming.place(cards.incoming)
		}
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
		withoutActions {
			outgoing.play(frames.map(\.outgoing), duration: duration)
			incoming.play(frames.map(\.incoming), duration: duration)
		}
	}

	/// Landed: the card coming in stands where the page card is, and the one leaving goes.
	internal func land() {
		withoutActions {
			incoming.place(.resting)
			outgoing.isHidden = true
			outgoing.clear()
		}
	}

	internal func end(fading: Bool) {
		guard let layer else { return }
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
		guard fading else { return clear() }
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

/// One page area during a transition, as wide as the transition's view: the page card's SwiftUI
/// content (its ground, or the space's empty page), its pages' mirrors over it, and a dim over
/// both. It moves by its layer's `sublayerTransform`, about the page card's centre, so nothing in
/// it is laid out again on a frame, as the sidebar's slid layers move (`SidebarSlidLayerView`).
internal final class MainSpaceTransitionCardView: NSView {
	private static let playKey: String = "spaceTransition"

	private let host: NSHostingView<AnyView>
	private let pagesView: MainLayerHostingView
	private let dimView: MainLayerHostingView

	/// Where the pages' mirrors go, in the page card's coordinates.
	internal var pagesLayer: CALayer { pagesView.hostedLayer }

	/// The page card's centre, in this view's layer.
	private var centre: CGPoint = .zero

	internal override init(frame: NSRect) {
		self.host = .init(rootView: AnyView(EmptyView()))
		self.pagesView = .init()
		self.dimView = .init()
		super.init(frame: frame)
		wantsLayer = true
		host.sizingOptions = []
		host.safeAreaRegions = []
		for child in [host, pagesView, dimView] as [NSView] {
			addSubview(child)
		}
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
		for child in [host, pagesView, dimView] as [NSView] where child.frame != rect {
			child.frame = rect
		}
		centre = convertToLayer(.init(x: rect.midX, y: rect.midY))
		host.rootView = AnyView(
			MainSpaceTransitionCard(content: content)
				.spaceAppearance(appearance)
				.transformEnvironment(\.self) { $0 = environment }
		)
		host.layoutSubtreeIfNeeded()
	}

	/// The pages' mirrors. Measured with the card where it rests, so a card that has moved takes
	/// them at the places they belong.
	internal func setMirrors(_ mirrors: @autoclosure () -> [CALayer]) {
		let moved: CATransform3D? = layer?.sublayerTransform
		layer?.sublayerTransform = CATransform3DIdentity
		pagesLayer.sublayers = mirrors()
		if let moved { layer?.sublayerTransform = moved }
	}

	/// Where each page mirrored clips, in the page card's coordinates.
	internal var pageFrames: [CGRect] {
		(pagesLayer.sublayers ?? []).map(\.frame)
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

	/// Lets the mirrors and the SwiftUI content go, so nothing draws at rest.
	internal func clear() {
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		pagesLayer.sublayers = nil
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

/// A view whose layer is its own, for layers added by hand: the mirrors and the dim.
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

/// A page area's own content during a transition: the page card with its ground, the space's
/// empty page, or, for Split View's panes, nothing but the window.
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

// MARK: - Mirrors

/// Mirrors of the layers Chromium draws pages into (DEV-1433).
///
/// A page's view holds a `CALayerHost` for the Core Animation context the engine draws the page
/// into (`BrowserPageFrames`). Another `CALayerHost` for the same context draws the same page,
/// wherever it is put, so a transition can move and scale a page's picture while the page stays
/// where it is. Software compositing draws into a layer's `contents` instead, which a layer can
/// share. A mirror is clipped as its page is, and keeps the filters over it, such as the blur
/// behind a Peek.
///
/// Chromium makes its `CALayerHost` with no size (`DisplayCALayerTree::GotCALayerFrame` sets only
/// its anchor and context): the page draws past its bounds. So where a page is, and what clips its
/// mirror, is the nearest layer above it that has a size, its view's. Taking the size-less layer
/// itself put every page outside the page card, and none was mirrored (3 Dec 2026).
@MainActor
internal enum MainLayerMirror {
	private static let hostClass: CALayer.Type? = NSClassFromString("CALayerHost") as? CALayer.Type

	/// What the view's pages draw, the contexts and software surfaces, which changes when a page
	/// that came into the window draws for the first time (as `BrowserPageFrames.signature`).
	internal static func signature(in view: NSView) -> Set<UInt64> {
		guard let layer = view.layer else { return [] }
		var signature: Set<UInt64> = []
		visit(layer, includesTransparent: true, excluding: []) { page, _ in
			if let context = context(of: page) {
				signature.insert(UInt64(context))
			} else if let contents = page.contents {
				// The high bit keeps a surface apart from a context with the same number.
				let address = UInt(bitPattern: Unmanaged.passUnretained(contents as AnyObject).toOpaque())
				signature.insert(UInt64(address) | 1 << 63)
			}
		}
		return signature
	}

	/// A mirror of each page under `root`, in `space`'s coordinates, back to front. With `region`,
	/// only the pages whose view overlaps `space`.
	internal static func mirrors(
		under root: CALayer,
		in space: CALayer,
		region: Bool,
		excluding excluded: [CALayer],
		includesTransparent: Bool
	) -> [CALayer] {
		var mirrors: [CALayer] = []
		visit(root, includesTransparent: includesTransparent, excluding: excluded) { source, ancestors in
			// Where the page is: its own bounds, or its view's when it has none.
			let sized: CALayer = source.bounds.isEmpty ? (ancestors.last { !$0.bounds.isEmpty } ?? source) : source
			let frame: CGRect = sized.convert(sized.bounds, to: space)
			if region, !space.bounds.intersects(frame) { return }
			guard let mirror = mirror(of: source, in: space) else { return }

			// Clipped to the page's view, and by the nearest layer with a size that clips it.
			let clip = CALayer()
			clip.masksToBounds = true
			clip.cornerCurve = .continuous
			clip.cornerRadius = BrowserMetrics.PageCard.cornerRadius
			clip.frame = frame
			if let clipping = ancestors.last(where: { ($0.masksToBounds || $0.mask != nil) && !$0.bounds.isEmpty }) {
				let clipped: CGRect = clipping.convert(clipping.bounds, to: space).intersection(frame)
				if !clipped.isNull, !clipped.isEmpty { clip.frame = clipped }

				// SwiftUI's clip shapes are masks, which don't say their radius: a page's card's.
				if clipping.cornerRadius > 0 { clip.cornerRadius = clipping.cornerRadius }
			}
			if let filters = ancestors.last(where: { !($0.filters ?? []).isEmpty })?.filters {
				clip.filters = filters
			}
			let origin: CGPoint = clip.frame.origin
			mirror.setAffineTransform(mirror.affineTransform().concatenating(.init(translationX: -origin.x, y: -origin.y)))
			clip.addSublayer(mirror)
			mirrors.append(clip)
		}
		return mirrors
	}

	/// The transform that draws a layer with `bounds`, anchored at its bounds' origin and placed at
	/// zero, where `origin`, `x` and `y` say its points (0, 0), (1, 0) and (0, 1) are.
	internal static func placement(
		origin: CGPoint,
		x: CGPoint,
		y: CGPoint,
		bounds: CGRect
	) -> CGAffineTransform {
		let a: CGFloat = x.x - origin.x
		let b: CGFloat = x.y - origin.y
		let c: CGFloat = y.x - origin.x
		let d: CGFloat = y.y - origin.y
		return .init(
			a: a,
			b: b,
			c: c,
			d: d,
			tx: origin.x + bounds.minX * a + bounds.minY * c,
			ty: origin.y + bounds.minX * b + bounds.minY * d
		)
	}

	/// Calls `body` with each page's layer under `layer`, back to front, and the layers above it.
	private static func visit(
		_ layer: CALayer,
		includesTransparent: Bool,
		excluding excluded: [CALayer],
		ancestors: [CALayer] = [],
		body: (CALayer, [CALayer]) -> Void
	) {
		if excluded.contains(where: { $0 === layer }) { return }
		if !includesTransparent, layer.isHidden || layer.opacity <= 0.01 { return }
		if context(of: layer) != nil || (isPageContents(layer) && ancestors.contains(where: isPageView)) {
			body(layer, ancestors)
			return
		}
		let ancestors = ancestors + [layer]
		for sublayer in layer.sublayers ?? [] {
			visit(sublayer, includesTransparent: includesTransparent, excluding: excluded, ancestors: ancestors, body: body)
		}
	}

	private static func context(of layer: CALayer) -> UInt32? {
		guard
			NSStringFromClass(type(of: layer)) == "CALayerHost",
			let number = layer.value(forKey: "contextId") as? NSNumber,
			number.uint32Value != 0
		else { return nil }
		return number.uint32Value
	}

	/// A layer whose contents are an `IOSurface`, as software compositing draws a page.
	private static func isPageContents(_ layer: CALayer) -> Bool {
		guard let contents = layer.contents else { return false }
		return CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID()
	}

	/// Chromium's view for a page, whose class is the engine's own.
	private static func isPageView(_ layer: CALayer) -> Bool {
		guard let view = layer.delegate as? NSView else { return false }
		return NSStringFromClass(type(of: view)).contains("RenderWidgetHostView")
	}

	/// A layer drawing what `source` draws, placed where `source` is in `space`.
	private static func mirror(
		of source: CALayer,
		in space: CALayer
	) -> CALayer? {
		let mirror: CALayer
		if let context = context(of: source) {
			guard let hostClass else { return nil }
			mirror = hostClass.init()
			mirror.setValue(NSNumber(value: context), forKey: "contextId")
		} else {
			mirror = CALayer()
			mirror.contents = source.contents
			mirror.contentsGravity = source.contentsGravity
			mirror.contentsScale = source.contentsScale
			mirror.contentsRect = source.contentsRect
		}

		// Whatever flips, scales or moves `source` on the way to `space`, from three points.
		let origin: CGPoint = source.convert(CGPoint.zero, to: space)
		let x: CGPoint = source.convert(CGPoint(x: 1, y: 0), to: space)
		let y: CGPoint = source.convert(CGPoint(x: 0, y: 1), to: space)
		mirror.anchorPoint = .zero
		mirror.bounds = source.bounds
		mirror.position = .zero
		mirror.setAffineTransform(MainLayerMirror.placement(origin: origin, x: x, y: y, bounds: source.bounds))
		return mirror
	}
}

// MARK: - SwiftUI

/// Over the page card while a space transition is on: the window's background behind the page
/// areas while they move, and nothing at rest.
internal struct MainSpaceTransitionOverlay: View {
	internal let transition: MainSpaceTransition

	internal var body: some View {
		ZStack {
			// Plain, never see-through: the live page is under it. Only while page areas move, so
			// a window at rest draws nothing more.
			if transition.isActive {
				BrowserChromeBackground(textured: true, isTranslucent: false)
					.transition(.opacity)
			}
			MainSpaceTransitionLayers(transition: transition)
		}
		.padding(-BrowserMetrics.PageCard.inset)
		.clipped()
		.allowsHitTesting(false)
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

	/// Taken away mid-transition, as turning the style to Instant does: the transition ends.
	static func dismantleNSView(
		_ view: MainSpaceTransitionView,
		coordinator transition: MainSpaceTransition
	) {
		if transition.view === view { transition.view = nil }
	}
}

#if DEBUG
/// What the space transitions drew, for the overnight smoke (DEV-1433): a debug build's record,
/// read by AppFeature's `SpaceTransitionSmoke`.
@MainActor
public enum MainSpaceTransitionProbe {
	public struct Record: Equatable, Sendable {
		public var style: SpaceTransitionStyle
		public var from: UUID
		public var to: UUID

		/// The page card's size, and each page mirrored as the page area leaving, in the card's
		/// coordinates: the page, a pane or a Peek over its tab.
		public var cardSize: CGSize
		public var outgoingPages: [CGRect]

		/// Whether the page coming in was mirrored before the transition ended.
		public var incomingDrawn: Bool

		/// Frames drawn under the fingers, and landings handed to the render server.
		public var shownFrames: Int
		public var landings: Int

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
