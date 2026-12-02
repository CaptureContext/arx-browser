import AppKit
import BrowserCore
import QuartzCore
import Testing

@testable import MainFeature

/// The space transitions (DEV-1433): what draws a window's page areas while they move.
///
/// 3 Dec 2026, Max in an installed build: Lightweight and Magnetic showed plain grey cards, the
/// page leaving as blank as the space coming in. Chromium's `CALayerHost` has no size
/// (`DisplayCALayerTree::GotCALayerFrame` sets only its anchor and context), and the mirrors took
/// that size-less layer for where the page is: it lay outside every page card, so no page was
/// mirrored. A space with no tab selected has no Chromium page at all: its empty page is SwiftUI,
/// which the card has to draw itself.
@MainActor
@Suite
internal struct SpaceTransitionMirrorTests {
	/// A page's view, sized, holding a size-less `CALayerHost` for `context`, as Chromium's does.
	private static func page(
		context: UInt32,
		frame: CGRect
	) throws -> (view: CALayer, host: CALayer) {
		let hostClass = try #require(NSClassFromString("CALayerHost") as? CALayer.Type)
		let view = CALayer()
		view.frame = frame
		let host = hostClass.init()
		host.anchorPoint = .zero
		host.setValue(NSNumber(value: context), forKey: "contextId")
		view.addSublayer(host)
		#expect(host.bounds.isEmpty)
		return (view, host)
	}

	@Test
	internal func aPageWhoseHostHasNoSizeIsMirroredWhereItsViewIs() throws {
		let window = CALayer()
		window.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
		let card = CALayer()
		card.frame = CGRect(x: 300, y: 8, width: 892, height: 784)
		window.addSublayer(card)
		let page = try Self.page(context: 42, frame: CGRect(x: 300, y: 8, width: 892, height: 784))
		window.addSublayer(page.view)

		// A page elsewhere in the window, such as a hover preview's, isn't the card's.
		let elsewhere = try Self.page(context: 7, frame: CGRect(x: 0, y: 0, width: 200, height: 120))
		window.addSublayer(elsewhere.view)

		let mirrors = MainLayerMirror.mirrors(
			under: window,
			in: card,
			region: true,
			excluding: [card],
			includesTransparent: false
		)
		#expect(mirrors.count == 1)
		let clip = try #require(mirrors.first)
		#expect(clip.frame == CGRect(x: 0, y: 0, width: 892, height: 784))
		let mirror = try #require(clip.sublayers?.first)
		#expect(NSStringFromClass(type(of: mirror)) == "CALayerHost")
		#expect((mirror.value(forKey: "contextId") as? NSNumber)?.uint32Value == 42)

		// The mirror draws its page's top-left corner at the clip's.
		#expect(CGPoint.zero.applying(mirror.affineTransform()) == .zero)
	}

	@Test
	internal func aStagedPageIsMirroredInTheCardComingIn() throws {
		let stage = CALayer()
		stage.frame = CGRect(x: 300, y: 8, width: 892, height: 784)
		stage.opacity = 0
		let page = try Self.page(context: 9, frame: stage.bounds)
		stage.addSublayer(page.view)
		let window = CALayer()
		window.addSublayer(stage)
		let card = CALayer()
		card.frame = stage.frame
		window.addSublayer(card)

		let mirrors = MainLayerMirror.mirrors(
			under: stage,
			in: card,
			region: false,
			excluding: [],
			includesTransparent: true
		)
		#expect(mirrors.map(\.frame) == [CGRect(x: 0, y: 0, width: 892, height: 784)])
	}

	/// A space with no tab selected comes in as its empty page, which the card draws; Split View's
	/// panes leave the window between them.
	@Test
	internal func aSpaceWithNothingSelectedShowsItsEmptyPage() {
		#expect(MainSpaceTransitionCardContent.of(selectedTab: nil, isSplit: false) == .emptyPage)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: false) == .page)
		#expect(MainSpaceTransitionCardContent.of(selectedTab: .init(rawValue: UUID()), isSplit: true) == .panes)
	}
}
