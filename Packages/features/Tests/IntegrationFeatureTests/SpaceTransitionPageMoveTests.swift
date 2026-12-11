import AppKit
import CustomDump
import AppUI
import BrowserCore
import QuartzCore
import SwiftUI
import SidebarFeature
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

	/// The page's layer takes the transform about the page card's centre, as a card of its own: a
	/// dim, the card's rounded corners by a mask and its hairline, opaque. Its frame never
	/// changes; restoring puts the layer back as it was.
	@Test
	internal func aPageMovesByItsLayerAndComesBackAsItWas() throws {
		let (window, content, page) = Self.window()
		_ = window
		let layer = try #require(page.layer)
		let frame = page.frame
		let centre = CGPoint(x: page.frame.midX, y: page.frame.midY)
		let corner = layer.convert(CGPoint.zero, to: content.layer)

		let hairline = CGColor(srgbRed: 0.3, green: 0.3, blue: 0.3, alpha: 1)
		let mover = try #require(MainPageMover(page, centre: content.convert(centre, to: nil), hairline: hairline))
		mover.place(.init(translation: 30, scale: 0.5, dim: 0.2))
		let moved = layer.convert(CGPoint.zero, to: content.layer)
		#expect(abs(moved.x - (centre.x + (corner.x - centre.x) * 0.5 + 30)) < 0.001)
		#expect(abs(moved.y - (centre.y + (corner.y - centre.y) * 0.5)) < 0.001)
		#expect(page.frame == frame)
		#expect(layer.sublayers?.contains { $0.opacity == 0.2 } == true)

		// 3 Dec 2026, Max: each page its own card, with the card's corners and hairline. A mask,
		// as AppKit sets a host's corner radius back.
		let mask = try #require(layer.mask as? CAShapeLayer)
		#expect(mask === mover.cardMask)
		#expect(mask.path?.boundingBox == layer.bounds)
		#expect(mask.path?.contains(CGPoint(x: 0.5, y: 0.5)) == false)
		let border = try #require(layer.sublayers?.first { $0.borderWidth > 0 })
		#expect(border.borderColor == hairline)
		#expect(border.borderColor?.alpha == 1)
		#expect(border.cornerRadius == BrowserMetrics.PageCard.cornerRadius)

		// Only once the page card's own hairline has hidden.
		#expect(!mover.isRevealed)
		mover.isRevealed = true
		#expect(mover.isRevealed)

		mover.restore()
		#expect(layer.mask == nil)
		#expect(layer.sublayers?.contains { $0.borderWidth > 0 } != true)
		#expect(CATransform3DIsIdentity(layer.transform))
		#expect(layer.sublayers?.contains { $0.opacity == 0.2 } != true)
		#expect(page.frame == frame)
		#expect(page.superview === content)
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
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil, isRevealed: false)
		#expect(view.hitTest(inside) === view)
		#expect(view.hitTest(CGPoint(x: 100, y: 400)) == nil)
		view.land()
		#expect(view.hitTest(inside) == nil)
		view.end()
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
		view.begin(stage: stage, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil, isRevealed: false)
		view.play(style: .scroll, direction: 1, progresses: (0...20).map { CGFloat($0) / 20 }, every: 1.0 / 120)
		view.takeIncoming(stage: stage)
		let animation = try #require(stage.layer?.animation(forKey: "spaceTransition") as? CAKeyframeAnimation)
		#expect((animation.values?.count ?? 0) > 1)
		view.end()
		#expect(stage.layer?.animation(forKey: "spaceTransition") == nil)
		#expect(CATransform3DIsIdentity(stage.layer?.transform ?? CATransform3DIdentity))
	}

	/// DEV-1517: what follows the page areas hears both, under the fingers and on every frame of
	/// a landing, between keyframes as the render server draws them: the Peek leaving moves with
	/// the page area leaving, and the one coming back with the page area coming in.
	@Test
	internal func bothPageAreasArePublishedForWhatFollowsThem() throws {
		let (_, content, _) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil, isRevealed: false)

		// Before the first frame the page area coming in stands off to the side.
		#expect(view.incomingPlace.translation > view.bounds.width)
		let card = try #require(view.cardFromTop)
		#expect(card.width == view.cardFrame.width)
		#expect(card.height == view.cardFrame.height)

		var heard: [(outgoing: SpaceTransitionCard, incoming: SpaceTransitionCard)] = []
		view.onFrame = { heard.append(($0, $1)) }
		let width: CGFloat = view.cardFrame.width
		view.show(style: .scroll, direction: 1, progress: 0.25)
		let expected = SpaceTransitionLayout.cards(style: .scroll, progress: 0.25, direction: 1, width: width)
		expectNoDifference(heard.last?.outgoing, expected.outgoing)
		expectNoDifference(heard.last?.incoming, expected.incoming)
		expectNoDifference(view.incomingPlace, expected.incoming)

		// Scroll darkens both as they're off the middle, the Peeks with them.
		#expect((heard.last?.outgoing.dim ?? 0) > 0)
		#expect((heard.last?.incoming.dim ?? 0) > 0)

		let progresses: [CGFloat] = [0.25, 0.5, 0.75, 1]
		view.play(style: .scroll, direction: 1, progresses: progresses, every: 0.1)
		view.followLanding(elapsed: 0.15)
		let between = progresses.map { SpaceTransitionLayout.cards(style: .scroll, progress: $0, direction: 1, width: width) }
		expectNoDifference(heard.last?.outgoing, SpaceTransitionCard.interpolated(between.map(\.outgoing), elapsed: 0.15, every: 0.1))
		expectNoDifference(heard.last?.incoming, SpaceTransitionCard.interpolated(between.map(\.incoming), elapsed: 0.15, every: 0.1))

		// Landed, the page area coming in is where it rests, undarkened.
		view.followLanding(elapsed: 1)
		let landed = try #require(heard.last?.incoming)
		#expect(abs(landed.translation) < 0.001)
		#expect(abs(landed.dim) < 0.001)
		view.end()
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
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil, isRevealed: false)
		view.takeOutgoing([page], centre: content.convert(CGPoint(x: page.frame.midX, y: page.frame.midY), to: nil))
		view.show(style: .scroll, direction: 1, progress: 1)
		let layer = try #require(page.layer)
		#expect(!CATransform3DIsIdentity(layer.transform))

		view.land()
		#expect(!CATransform3DIsIdentity(layer.transform))
		view.handOver()
		#expect(CATransform3DIsIdentity(layer.transform))
		view.end()
	}

	/// 3 Dec 2026, the colour artifact after a transition: the transition's own empty page goes in
	/// the update that shows the window's own again, not after it, so the two see-through cards
	/// never lie one over the other.
	@Test
	internal func theTransitionsOwnCardGoesAsTheWindowsComesBack() {
		let (_, content, _) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: false)
		#expect(view.showsOwnCards)
		view.land()
		#expect(view.showsOwnCards)
		view.dropOwnCards()
		#expect(!view.showsOwnCards)
		view.end()
	}

	/// 3 Dec 2026, Max: the empty page's card changed colour as a transition set out. The cards of
	/// the transition's own show only in the update that hides the window's, so the see-through
	/// card is never drawn twice; a transition setting out while the window's are hidden already
	/// shows them at once.
	@Test
	internal func theTransitionsOwnCardsShowOnlyOnceTheWindowsHide() {
		let (_, content, _) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [], outgoingContent: .emptyPage, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: false)
		#expect(view.showsOwnCards)
		#expect(!view.isRevealed)
		view.reveal()
		#expect(view.isRevealed)
		view.end()
		#expect(!view.isRevealed)

		view.begin(stage: nil, pages: [], outgoingContent: .emptyPage, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: true)
		#expect(view.isRevealed)
		view.end()
	}

	/// 3 Dec 2026, Max: a moving card's hairline is opaque, the see-through one composited once over
	/// the window's background, and drawn from the window's own views, so it follows the
	/// appearance.
	@Test
	internal func theHairlineIsOpaqueAndFollowsTheAppearance() throws {
		var light = EnvironmentValues()
		light.colorScheme = .light
		var dark = EnvironmentValues()
		dark.colorScheme = .dark
		let onLight = try #require(MainSpaceTransitionView.hairline(environment: light, appearance: nil))
		let onDark = try #require(MainSpaceTransitionView.hairline(environment: dark, appearance: nil))
		#expect(onLight.alpha == 1)
		#expect(onDark.alpha == 1)
		#expect(onLight != onDark)
		let lightRed = onLight.components?.first ?? 0
		let darkRed = onDark.components?.first ?? 0
		#expect(lightRed > darkRed)
	}

	/// A space with no tab selected comes in as its empty page, which the transition's own card
	/// draws; Split View's panes move themselves.
	@Test
	internal func aSpaceWithNothingSelectedShowsItsEmptyPage() {
		#expect(MainSpaceTransitionCardContent.of(selectedTab: nil, isSplit: false) == .emptyPage)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: false) == .page)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: true) == .panes)
	}

	/// 3 Dec 2026, Max: "if favorite tab is selected and switch is to the space of the same
	/// profile - no need to animate it at all". A Favorite selected stays selected in a space of
	/// its profile, so the page area would show the same tab: only the sidebar moves. Another
	/// profile's space, or a space after a tab of its own, shows its own tab and moves.
	@Test
	internal func aSpaceShowingTheSameTabDoesntMoveThePageArea() {
		func tab(_ id: Int, _ profile: Profile.ID) -> BrowserCore.Tab {
			.init(
				id: .init(rawValue: UUID(id)),
				profileID: profile,
				restoration: .init(title: "\(id)", url: URL(string: "https://example.com/\(id)")!)
			)
		}
		let personal = Profile.ID(rawValue: UUID(1))
		let work = Profile.ID(rawValue: UUID(2))
		let favorite = tab(10, personal)
		let own = tab(11, personal)
		let other = tab(12, work)
		let organization = BrowserOrganization(
			profiles: [.init(id: personal, name: "Personal", favorites: [favorite.id]), .init(id: work, name: "Work")],
			spaces: [
				.init(id: .init(rawValue: UUID(20)), profileID: personal, name: "A", selectedTabID: favorite.id),
				.init(id: .init(rawValue: UUID(21)), profileID: personal, name: "B", unpinnedTabs: [own.id], selectedTabID: own.id),
				.init(id: .init(rawValue: UUID(22)), profileID: work, name: "C", unpinnedTabs: [other.id], selectedTabID: other.id),
			],
			tabs: [favorite, own, other]
		)
		let a = Space.ID(rawValue: UUID(20))
		let b = Space.ID(rawValue: UUID(21))
		let c = Space.ID(rawValue: UUID(22))
		#expect(organization.selectedTab(switchingFrom: a, to: b) == favorite.id)
		#expect(organization.selectedTab(switchingFrom: a, to: c) == other.id)
		#expect(organization.selectedTab(switchingFrom: b, to: a) == favorite.id)
		#expect(organization.selectedTab(switchingFrom: b, to: c) == other.id)

		let fromFavorite = organization.selectedTab(switchingFrom: a, to: b)
		#expect(MainSpaceTransition.showsSameTab(shown: favorite.id, isSplit: false, incoming: fromFavorite))
		#expect(!MainSpaceTransition.showsSameTab(shown: favorite.id, isSplit: true, incoming: fromFavorite))
		#expect(!MainSpaceTransition.showsSameTab(shown: own.id, isSplit: false, incoming: other.id))
		#expect(!MainSpaceTransition.showsSameTab(shown: nil, isSplit: false, incoming: nil))

		// The selection the window makes agrees.
		var selected = organization
		selected.preserveFavoriteSelection(from: a, to: b)
		#expect(selected.spaces[id: b]?.selectedTabID == fromFavorite)
	}

	/// 3 Dec 2026, Max: a tab whose page floats in Page PiP disappeared in a transition, both
	/// ways. Its placeholder travels on a card of its own, as the window draws it, and the card
	/// leaving shows it.
	@Test
	internal func aTabInPagePictureInPictureTravelsAsItsPlaceholder() {
		let tab = BrowserCore.Tab.ID(rawValue: UUID())
		let content = MainSpaceTransitionCardContent.of(selectedTab: tab, isSplit: false, placeholds: { $0 == tab })
		#expect(content == .placeholder(tab))
		#expect(content.drawsItself)
		#expect(MainSpaceTransitionCardContent.emptyPage.drawsItself)
		#expect(!MainSpaceTransitionCardContent.page.drawsItself)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: tab, isSplit: true, placeholds: { _ in true }) == .panes)
	}
}
