import AppKit
import AppUI
import BrowserCore
import QuartzCore
import Testing

@testable import MainFeature

/// The space transitions (DEV-1433): the real pages move.
///
/// 3 Dec 2026, Max: mirrors of a page's layer and pictures of it left the cards blank or stale, so
/// a transition moves each page's own view by its layer instead: never a new frame, never out of
/// the window and back.
@MainActor
@Suite
internal struct SpaceTransitionPageMoveTests {
	/// A window that's never shown, with a page's view in its content.
	private static func window() -> (window: NSWindow, content: NSView, page: NSView) {
		let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: true)
		let content = NSView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
		content.wantsLayer = true
		window.contentView = content
		let page = NSView(frame: CGRect(x: 300, y: 8, width: 892, height: 784))
		page.wantsLayer = true
		content.addSubview(page)
		content.layoutSubtreeIfNeeded()
		return (window, content, page)
	}

	/// The page's layer takes the transform about the page card's centre, with a dim and the
	/// card's corners; its frame never changes; restoring puts the layer back as it was.
	@Test
	internal func aPageMovesByItsLayerAndComesBackAsItWas() throws {
		let (window, content, page) = Self.window()
		_ = window
		let layer = try #require(page.layer)
		let frame = page.frame
		let centre = CGPoint(x: page.frame.midX, y: page.frame.midY)
		let corner = layer.convert(CGPoint.zero, to: content.layer)

		let mover = try #require(MainPageMover(page, centre: content.convert(centre, to: nil)))
		mover.place(.init(translation: 30, scale: 0.5, dim: 0.2))
		let moved = layer.convert(CGPoint.zero, to: content.layer)
		#expect(abs(moved.x - (centre.x + (corner.x - centre.x) * 0.5 + 30)) < 0.001)
		#expect(abs(moved.y - (centre.y + (corner.y - centre.y) * 0.5)) < 0.001)
		#expect(page.frame == frame)
		#expect(layer.masksToBounds)
		#expect(layer.cornerRadius == BrowserMetrics.PageCard.cornerRadius)
		#expect(layer.sublayers?.contains { $0.opacity == 0.2 } == true)

		mover.restore()
		#expect(CATransform3DIsIdentity(layer.transform))
		#expect(!layer.masksToBounds)
		#expect(layer.cornerRadius == 0)
		#expect(layer.sublayers?.contains { $0.opacity == 0.2 } != true)
		#expect(page.frame == frame)
		#expect(page.superview === content)
	}

	/// 3 Dec 2026, Max: the page card's ground moves with the page, under it, in the same
	/// transform, and goes with it.
	@Test
	internal func theGroundMovesUnderThePage() throws {
		let (_, content, page) = Self.window()
		let layer = try #require(page.layer)
		let image = try #require(CGContext(
			data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)?.makeImage())
		let centre = content.convert(CGPoint(x: page.frame.midX, y: page.frame.midY), to: nil)
		let mover = try #require(MainPageMover(page, centre: centre, ground: image))
		let ground = try #require(layer.sublayers?.first { $0.contents != nil })
		#expect(ground.zPosition < 0)
		#expect(ground.frame == layer.bounds)
		mover.place(.init(translation: -200, scale: 0.9, dim: 0))
		#expect(ground.superlayer === layer)
		mover.restore()
		#expect(ground.superlayer == nil)
	}

	/// A landing goes to the render server: one animation of the layer's transform and one of the
	/// dim, ending where the last frame is.
	@Test
	internal func aLandingIsOneAnimation() throws {
		let (_, content, page) = Self.window()
		let mover = try #require(MainPageMover(page, centre: content.convert(CGPoint(x: page.frame.midX, y: page.frame.midY), to: nil)))
		let cards: [SpaceTransitionCard] = [.resting, .init(translation: -400, scale: 0.9, dim: 0.1), .init(translation: -900, scale: 0.8, dim: 0.3)]
		mover.play(cards, duration: 0.3)
		let layer = try #require(page.layer)
		let animation = try #require(layer.animation(forKey: "spaceTransition") as? CAKeyframeAnimation)
		#expect(animation.keyPath == "transform")
		#expect(animation.values?.count == 3)
		#expect(CATransform3DEqualToTransform(layer.transform, cards[2].transform(about: mover.about)))
		mover.restore()
		#expect(layer.animation(forKey: "spaceTransition") == nil)
	}

	/// While the page area moves, clicks and scrolls over it stop at the transition, and none at rest.
	@Test
	internal func noClickReachesAPageWhileItMoves() {
		let (_, content, _) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		let inside = CGPoint(x: 600, y: 400)
		#expect(view.hitTest(inside) == nil)
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil)
		#expect(view.hitTest(inside) === view)
		#expect(view.hitTest(CGPoint(x: 100, y: 400)) == nil)
		view.land()
		#expect(view.hitTest(inside) == nil)
		view.end(fading: false)
	}

	/// Codex review: a page coming in that has drawn only once the landing set out joins it where it
	/// stands, with the frames left, instead of jumping to rest.
	@Test
	internal func aPageComingInMidLandingJoinsIt() throws {
		let (_, content, page) = Self.window()
		let stage = NSView(frame: page.frame)
		stage.wantsLayer = true
		content.addSubview(stage)
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: stage, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil)
		view.play(style: .scroll, direction: 1, progresses: (0...20).map { CGFloat($0) / 20 }, every: 1.0 / 120)
		view.takeIncoming(stage: stage)
		let animation = try #require(stage.layer?.animation(forKey: "spaceTransition") as? CAKeyframeAnimation)
		#expect((animation.values?.count ?? 0) > 1)
		view.end(fading: false)
		#expect(stage.layer?.animation(forKey: "spaceTransition") == nil)
		#expect(CATransform3DIsIdentity(stage.layer?.transform ?? CATransform3DIdentity))
	}

	/// 3 Dec 2026, the flash as a transition ends: the page leaving stays off to the side after
	/// the landing, and goes back only in the update that selects the space, with the window's
	/// hosts taking the page coming in. Put back as the track came to rest, a turn and some 130 ms
	/// of selection before, it showed in its place wherever the stage didn't cover it.
	@Test
	internal func thePageLeavingGoesBackOnlyAtTheHandOver() throws {
		let (_, content, page) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil)
		view.takeOutgoing([page], centre: content.convert(CGPoint(x: page.frame.midX, y: page.frame.midY), to: nil))
		view.show(style: .scroll, direction: 1, progress: 1)
		let layer = try #require(page.layer)
		#expect(!CATransform3DIsIdentity(layer.transform))

		view.land()
		#expect(!CATransform3DIsIdentity(layer.transform))
		view.handOver()
		#expect(CATransform3DIsIdentity(layer.transform))
		view.end(fading: false)
	}

	/// A space with no tab selected comes in as its empty page, which the transition's own card
	/// draws; Split View's panes move themselves.
	@Test
	internal func aSpaceWithNothingSelectedShowsItsEmptyPage() {
		#expect(MainSpaceTransitionCardContent.of(selectedTab: nil, isSplit: false) == .emptyPage)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: false) == .page)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: true) == .panes)
	}
}
