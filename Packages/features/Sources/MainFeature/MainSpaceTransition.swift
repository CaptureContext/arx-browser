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
				view.clearIncoming()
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
		view.begin(stage: stage.stageView)
		#if DEBUG
		MainSpaceTransitionProbe.began(style: style, from: from, to: to, card: view.cardFrame, pages: view.outgoingPages)
		#endif
		incomingSignature = []
		mirrorIncoming()
		if !isActive { isActive = true }

		// After the mirror was taken: a hidden Peek isn't mirrored.
		if pageAreaMotion?.isMoving == false { pageAreaMotion?.isMoving = true }
		watchIncoming()
		return true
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

/// Where a window's page areas are drawn during a space transition: over the page card, a little
/// wider so the card's margins are covered, and clipped there, so the page areas slide in and out
/// under the window's edges and the sidebar.
internal final class MainSpaceTransitionView: NSView {
	private static let playKey: String = "spaceTransition"

	private let outgoing: MainSpaceTransitionCardLayer
	private let incoming: MainSpaceTransitionCardLayer

	/// The page card, in this view's layer, from the stage that lies over it.
	private var cardRect: CGRect = .zero

	/// Counts transitions, so a fade that ends after the next one began leaves it alone.
	private var generation: Int = 0

	/// The page card, where the page areas rest.
	internal var cardFrame: CGRect { cardRect }

	/// Where each page mirrored as the page area leaving clips, in this view's layer.
	internal var outgoingPages: [CGRect] { outgoing.pageFrames }

	internal init() {
		self.outgoing = .init()
		self.incoming = .init()
		super.init(frame: .zero)
		wantsLayer = true
		layer?.masksToBounds = true
		layer?.addSublayer(outgoing)
		layer?.addSublayer(incoming)
		outgoing.isHidden = true
		incoming.isHidden = true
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
	/// leaving.
	internal func begin(stage: NSView?) {
		guard let layer, let root = window?.contentView?.layer else { return }
		if let stageLayer = stage?.layer {
			cardRect = stageLayer.convert(stageLayer.bounds, to: layer)
		} else {
			cardRect = layer.bounds.insetBy(dx: BrowserMetrics.PageCard.inset, dy: BrowserMetrics.PageCard.inset)
		}
		let background: CGColor = NSColor.textBackgroundColor.resolvedCGColor(in: effectiveAppearance)
		generation += 1
		withoutActions {
			layer.opacity = 1
			layer.removeAnimation(forKey: "opacity")
			for card in [outgoing, incoming] {
				card.removeAnimation(forKey: Self.playKey)
				card.dimLayer.removeAnimation(forKey: Self.playKey)
				card.prepare(in: cardRect, background: background)
				card.isHidden = false
			}
			let excluded: [CALayer] = [layer, stage?.layer].compactMap { $0 }
			let mirrors: [CALayer] = MainLayerMirror.mirrors(
				under: root,
				in: cardRect.insetBy(dx: -1, dy: -1),
				of: layer,
				excluding: excluded,
				includesTransparent: false
			)
			outgoing.setMirrors(mirrors)
			outgoing.transform = CATransform3DIdentity
			incoming.transform = SpaceTransitionCard(translation: bounds.width * 2, scale: 1, dim: 0).transform
		}
	}

	internal func clearIncoming() {
		withoutActions { incoming.setMirrors([]) }
	}

	/// Mirrors the page on the stage, transparent as it is, as the page area coming in.
	internal func mirrorIncoming(from stage: NSView) {
		guard let layer, let stageLayer = stage.layer else { return }
		withoutActions {
			incoming.setMirrors(MainLayerMirror.mirrors(
				under: stageLayer,
				in: nil,
				of: layer,
				excluding: [],
				includesTransparent: true,
				fallbackClip: stageLayer.convert(stageLayer.bounds, to: layer)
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
			outgoing.removeAnimation(forKey: Self.playKey)
			outgoing.dimLayer.removeAnimation(forKey: Self.playKey)
			incoming.removeAnimation(forKey: Self.playKey)
			incoming.dimLayer.removeAnimation(forKey: Self.playKey)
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
			for (card, cards) in [(outgoing, frames.map(\.outgoing)), (incoming, frames.map(\.incoming))] {
				let move = CAKeyframeAnimation(keyPath: "transform")
				move.values = cards.map { NSValue(caTransform3D: $0.transform) }
				let dim = CAKeyframeAnimation(keyPath: "opacity")
				dim.values = cards.map { Float($0.dim) }
				for animation in [move, dim] {
					animation.calculationMode = .linear
					animation.duration = duration
					animation.fillMode = .both
					animation.isRemovedOnCompletion = false
				}
				card.place(cards[cards.count - 1])
				card.add(move, forKey: Self.playKey)
				card.dimLayer.add(dim, forKey: Self.playKey)
			}
		}
	}

	/// Landed: the card coming in stands where the page card is, and the one leaving goes.
	internal func land() {
		withoutActions {
			incoming.removeAnimation(forKey: Self.playKey)
			incoming.dimLayer.removeAnimation(forKey: Self.playKey)
			incoming.place(.resting)
			outgoing.isHidden = true
			outgoing.setMirrors([])
		}
	}

	internal func end(fading: Bool) {
		guard let layer else { return }
		let clear: () -> Void = { [outgoing, incoming] in
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			for card in [outgoing, incoming] {
				card.removeAnimation(forKey: Self.playKey)
				card.dimLayer.removeAnimation(forKey: Self.playKey)
				card.setMirrors([])
				card.isHidden = true
			}
			layer.removeAnimation(forKey: "opacity")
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
		layer.add(fade, forKey: "opacity")
		CATransaction.commit()
	}
}

/// One page area during a transition: the page card's place, its pages' mirrors, and a dim over
/// them. Its bounds are the page card's rectangle in the view, so the mirrors sit at the places
/// they were found and the card scales about its centre.
internal final class MainSpaceTransitionCardLayer: CALayer {
	internal let dimLayer: CALayer
	private let pages: CALayer

	/// The ground of a card with no pages to show: a blank page.
	private var blank: CGColor?

	internal override init() {
		self.dimLayer = .init()
		self.pages = .init()
		super.init()
		addSublayer(pages)
		addSublayer(dimLayer)
		dimLayer.backgroundColor = .black
		dimLayer.opacity = 0
		cornerCurve = .continuous
		dimLayer.cornerCurve = .continuous
	}

	internal override init(layer: Any) {
		let other = layer as? Self
		self.dimLayer = other?.dimLayer ?? .init()
		self.pages = other?.pages ?? .init()
		self.blank = other?.blank
		super.init(layer: layer)
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal func prepare(
		in rect: CGRect,
		background: CGColor
	) {
		bounds = rect
		position = .init(x: rect.midX, y: rect.midY)
		cornerRadius = BrowserMetrics.PageCard.cornerRadius
		blank = background
		backgroundColor = background
		pages.frame = rect
		pages.bounds = rect
		dimLayer.frame = rect
		dimLayer.cornerRadius = BrowserMetrics.PageCard.cornerRadius
	}

	/// The pages' mirrors, in the view's coordinates. A card with pages draws no ground of its
	/// own, so split panes keep the window between them; an empty one is a blank page.
	internal func setMirrors(_ mirrors: [CALayer]) {
		pages.sublayers = mirrors
		backgroundColor = mirrors.isEmpty ? blank : nil
	}

	/// Where each page mirrored clips, in the view's coordinates.
	internal var pageFrames: [CGRect] {
		(pages.sublayers ?? []).map(\.frame)
	}

	internal func place(_ card: SpaceTransitionCard) {
		transform = card.transform
		dimLayer.opacity = Float(card.dim)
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
	/// only the pages that draw inside it.
	internal static func mirrors(
		under root: CALayer,
		in region: CGRect?,
		of space: CALayer,
		excluding excluded: [CALayer],
		includesTransparent: Bool,
		fallbackClip: CGRect? = nil
	) -> [CALayer] {
		var mirrors: [CALayer] = []
		visit(root, includesTransparent: includesTransparent, excluding: excluded) { source, ancestors in
			let frame: CGRect = source.convert(source.bounds, to: space)
			if let region, !region.intersects(frame) { return }
			guard let mirror = mirror(of: source, in: space) else { return }

			// Clipped where the page is: by the nearest layer that clips it.
			let clip = CALayer()
			clip.masksToBounds = true
			clip.cornerCurve = .continuous
			if let clipping = ancestors.last(where: { $0.masksToBounds || $0.mask != nil }) {
				clip.frame = clipping.convert(clipping.bounds, to: space)

				// SwiftUI's clip shapes are masks, which don't say their radius: a page's card's.
				clip.cornerRadius = clipping.cornerRadius > 0 ? clipping.cornerRadius : BrowserMetrics.PageCard.cornerRadius
			} else {
				clip.frame = fallbackClip ?? frame
				clip.cornerRadius = BrowserMetrics.PageCard.cornerRadius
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

extension NSColor {
	fileprivate func resolvedCGColor(in appearance: NSAppearance) -> CGColor {
		var color: CGColor = cgColor
		appearance.performAsCurrentDrawingAppearance { color = self.cgColor }
		return color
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
		card: CGRect,
		pages: [CGRect]
	) {
		records.append(.init(
			style: style,
			from: from,
			to: to,
			cardSize: card.size,
			outgoingPages: pages.map { $0.offsetBy(dx: -card.minX, dy: -card.minY) },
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
