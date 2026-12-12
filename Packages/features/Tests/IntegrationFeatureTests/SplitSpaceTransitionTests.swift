import AppKit
import AppUI
import BrowserCore
import QuartzCore
import SwiftUI
import Testing
import CustomDump

@testable import MainFeature

/// Space transitions with a Split View (DEV-1537).
///
/// 12 Dec 2026, Max: leaving a space showing a split, something of the split stayed in place until
/// the transition ended; coming back to it, the page coming in showed one of its tabs, which
/// snapped to the split at the end.
@MainActor
@Suite
internal struct SplitSpaceTransitionTests {
	private static let space = Space.ID(rawValue: UUID(20))
	private static let otherSpace = Space.ID(rawValue: UUID(21))
	private static let left = BrowserCore.Tab.ID(rawValue: UUID(10))
	private static let right = BrowserCore.Tab.ID(rawValue: UUID(11))
	private static let alone = BrowserCore.Tab.ID(rawValue: UUID(12))

	private static func organization(
		members: [BrowserCore.Tab.ID] = [left, right],
		groupSpace: Space.ID = space
	) -> BrowserOrganization {
		let profile = Profile.ID(rawValue: UUID(1))
		let tabs: [BrowserCore.Tab] = [left, right, alone].map { id in
			.init(id: id, profileID: profile, restoration: .init(title: "", url: URL(string: "https://example.com")!))
		}
		var organization = BrowserOrganization(
			profiles: [.init(id: profile, name: "Personal")],
			spaces: [
				.init(id: space, profileID: profile, name: "A", unpinnedTabs: [left, right, alone], selectedTabID: left),
				.init(id: otherSpace, profileID: profile, name: "B"),
			],
			tabs: tabs
		)
		organization.splits = [.init(
			id: .init(rawValue: UUID(50)),
			spaceID: groupSpace,
			tabIDs: members,
			orientation: .horizontal,
			fractions: [0.7, 0.3]
		)]
		return organization
	}

	/// The split a space shows once selected, as the window lays it out: the group holding its
	/// selected tab, in that space, with every member there.
	@Test
	internal func aSpaceShowsTheSplitOfItsSelectedTab() throws {
		let organization = Self.organization()
		let group = try #require(organization.splitShown(selecting: Self.left, in: Self.space))
		#expect(group.tabIDs == [Self.left, Self.right])
		#expect(organization.splitShown(selecting: Self.right, in: Self.space) == group)
		#expect(organization.splitShown(selecting: Self.alone, in: Self.space) == nil)
		#expect(organization.splitShown(selecting: nil, in: Self.space) == nil)
		#expect(organization.splitShown(selecting: Self.left, in: Self.otherSpace) == nil)

		// A member that's gone, or a group of another space, isn't laid out as a split.
		let missing = BrowserCore.Tab.ID(rawValue: UUID(99))
		#expect(Self.organization(members: [Self.left, missing]).splitShown(selecting: Self.left, in: Self.space) == nil)
		#expect(Self.organization(groupSpace: Self.otherSpace).splitShown(selecting: Self.left, in: Self.space) == nil)
	}

	/// Coming in, a split is its panes' cards, laid out as the window lays out the group, and the
	/// stage's one page never moves in alone.
	@Test
	internal func aSplitComesInAsAllItsPanes() throws {
		let group = try #require(Self.organization().splits.first)
		let content = MainSpaceTransitionCardContent.incoming(selectedTab: Self.left, split: group)
		#expect(content == .split(.init(orientation: .horizontal, fractions: [0.7, 0.3])))
		#expect(!content.takesStagedPage)
		#expect(!content.hasOneHairline)

		// Without a split, as before.
		#expect(MainSpaceTransitionCardContent.incoming(selectedTab: Self.alone, split: nil) == .page)
		#expect(MainSpaceTransitionCardContent.incoming(selectedTab: nil, split: nil) == .emptyPage)
		#expect(MainSpaceTransitionCardContent.page.takesStagedPage)
		#expect(MainSpaceTransitionCardContent.page.hasOneHairline)

		// Every pane, where `ViewerView` puts it: its extent, the divider's gap between.
		let size = CGSize(width: 1_008, height: 700)
		let frames = MainSpaceTransitionCardContent.SplitCards(orientation: .horizontal, fractions: [0.7, 0.3]).frames(in: size)
		let extents = SplitLayout.extents([0.7, 0.3], length: 1_008).map { CGFloat($0) }
		#expect(frames.count == 2)
		#expect(frames[0] == CGRect(x: 0, y: 0, width: extents[0], height: 700))
		#expect(frames[1] == CGRect(x: extents[0] + CGFloat(SplitLayout.dividerLength), y: 0, width: extents[1], height: 700))
		#expect(abs(frames[1].maxX - size.width) < 0.001)

		let vertical = MainSpaceTransitionCardContent.SplitCards(orientation: .vertical, fractions: [0.5, 0.5]).frames(in: size)
		#expect(vertical.map(\.width) == [1_008, 1_008])
		#expect(abs(vertical[1].maxY - size.height) < 0.001)
		#expect(abs(vertical[1].minY - vertical[0].maxY - CGFloat(SplitLayout.dividerLength)) < 0.001)
	}

	/// The transition's view: a split coming in is its panes' card, with no hairline round the
	/// whole card, and the stage's page doesn't move in.
	@Test
	internal func theSplitsCardStandsInUntilTheHandOff() {
		let (_, content) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		let split = MainSpaceTransitionCardContent.split(.init(orientation: .horizontal, fractions: [0.5, 0.5]))
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: split, incomingAppearance: nil, isRevealed: true)
		#expect(!view.movesIncomingPage)
		#expect(view.incomingCardView.content == split)
		#expect(!view.incomingCardView.isHidden)
		#expect(!view.incomingCardView.drawsOneHairline)
		view.land()
		#expect(view.showsOwnCards)
		view.end()

		// Retargeted to a space with one page, the stage's page may move in again.
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: split, incomingAppearance: nil, isRevealed: true)
		view.retarget(incomingContent: .page, incomingAppearance: nil)
		#expect(view.movesIncomingPage)
		view.end()
	}

	/// Leaving, every pane's page moves as a card of its own, and the card coming in brings its
	/// own ground: a split leaves no place behind it.
	@Test
	internal func everyPaneOfASplitLeavesAndLeavesNothingBehind() throws {
		let (_, content) = Self.window()
		let leftPage = NSView(frame: CGRect(x: 300, y: 8, width: 442, height: 784))
		let rightPage = NSView(frame: CGRect(x: 750, y: 8, width: 442, height: 784))
		for page in [leftPage, rightPage] {
			page.wantsLayer = true
			content.addSubview(page)
		}
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [], outgoingContent: .panes, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: true)
		#expect(view.incomingDrawsGround)
		#expect(view.incomingCardView.drawsGround)
		view.takeOutgoing([leftPage, rightPage], centre: content.convert(CGPoint(x: 746, y: 400), to: nil))
		#expect(view.outgoingFrames.count == 2)

		view.show(style: .scroll, direction: 1, progress: 0.5)
		let leftLayer = try #require(leftPage.layer)
		let rightLayer = try #require(rightPage.layer)
		#expect(!CATransform3DIsIdentity(leftLayer.transform))
		#expect(CATransform3DEqualToTransform(leftLayer.transform.translationOnly, rightLayer.transform.translationOnly))
		#expect(leftLayer.mask != nil)
		#expect(rightLayer.mask != nil)

		view.land()
		view.handOver()
		view.end()
		for layer in [leftLayer, rightLayer] {
			#expect(CATransform3DIsIdentity(layer.transform))
			#expect(layer.mask == nil)
		}

		// A page alone keeps its place under the card coming in, as before.
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: true)
		#expect(!view.incomingDrawsGround)
		#expect(!view.incomingCardView.drawsGround)
		view.end()
	}

	/// A landing space showing a split never shows its selected tab alone over the card: its panes
	/// are staged on stages of their own instead (DEV-1529), so the one-page stage holds nothing for
	/// it, and a pressed tab still is.
	@Test
	internal func aLandingSplitsPageIsntStagedAlone() {
		let landing = BrowserCore.Tab.ID(rawValue: UUID(30))
		let shown = BrowserCore.Tab.ID(rawValue: UUID(31))
		let pressed = BrowserCore.Tab.ID(rawValue: UUID(32))
		let split = MainPageStaging.stagedTab(isSplit: false, revealed: landing, revealedShowsSplit: true, isLanding: true, pressed: nil, shown: shown)
		#expect(split == (nil, false))
		let pressing = MainPageStaging.stagedTab(isSplit: false, revealed: landing, revealedShowsSplit: true, isLanding: false, pressed: pressed, shown: shown)
		#expect(pressing == (pressed, false))
		let page = MainPageStaging.stagedTab(isSplit: false, revealed: landing, revealedShowsSplit: false, isLanding: true, pressed: nil, shown: shown)
		#expect(page == (landing, true))
	}

	/// DEV-1529: every pane of a split coming in is staged, in the group's order, until the window
	/// shows the split.
	@Test
	internal func everyPaneOfASplitComingInIsStaged() throws {
		let group = try #require(Self.organization().splits.first)
		let split = try #require(MainPageStaging.stagedSplit(group, revealed: Self.left, shown: Self.alone))
		#expect(split.tabIDs == [Self.left, Self.right])
		#expect(split.cards == .init(orientation: .horizontal, fractions: [0.7, 0.3]))

		// Shown already, or showing one of its panes, nothing is staged for it.
		#expect(MainPageStaging.stagedSplit(group, revealed: Self.left, shown: Self.left) == nil)
		#expect(MainPageStaging.stagedSplit(group, revealed: Self.left, shown: Self.right) == nil)
		#expect(MainPageStaging.stagedSplit(nil, revealed: Self.left, shown: Self.alone) == nil)
		#expect(MainPageStaging.stagedSplit(group, revealed: nil, shown: Self.alone) == nil)

		// Built for four panes: a group of more stages its first four.
		let five = (0..<5).map { BrowserCore.Tab.ID(rawValue: UUID(60 + $0)) }
		let wide = SplitGroup(id: .init(rawValue: UUID(51)), spaceID: Self.space, tabIDs: five)
		let staged = try #require(MainPageStaging.stagedSplit(wide, revealed: five[0], shown: nil))
		#expect(staged.tabIDs == Array(five.prefix(4)))
		#expect(staged.pageFrames(in: CGSize(width: 1_000, height: 600)).count == 4)
	}

	/// DEV-1529: each pane's stage is at its pane's page, below the header the pane draws, so its
	/// host takes the page at the same size and Chromium doesn't resize it at the hand-off.
	@Test
	internal func eachPanesStageIsAtItsPanesPage() throws {
		let group = try #require(Self.organization().splits.first)
		let local = URL(string: "http://localhost:3000")!
		let split = MainIncomingSplit(
			group: group,
			headers: .init(showsDeveloperHeaders: true, isSplit: true),
			url: { $0 == Self.right ? local : URL(string: "https://example.com") }
		)
		#expect(split.headerHeights == [BrowserMetrics.PaneHeader.height, BrowserMetrics.PaneHeader.developerHeight])

		let size = CGSize(width: 1_008, height: 700)
		let panes = split.cards.frames(in: size)
		let pages = split.pageFrames(in: size)
		#expect(pages[0] == CGRect(x: panes[0].minX, y: BrowserMetrics.PaneHeader.height, width: panes[0].width, height: 700 - BrowserMetrics.PaneHeader.height))
		#expect(pages[1].minY == BrowserMetrics.PaneHeader.developerHeight)
		#expect(pages[1].maxY == 700)
		#expect(pages[1].minX == panes[1].minX)

		// The container lays its stages out there, from its top-left, and the ones it doesn't use
		// at nothing.
		let stages = (0..<MainIncomingSplit.maximumPanes).map { _ in NSView() }
		let container = MainSplitStageView(stages: stages)
		container.frame = CGRect(origin: .zero, size: size)
		container.split = split
		#expect(stages[0].frame == pages[0])
		#expect(stages[1].frame == pages[1])
		#expect(stages[2].frame == .zero)
		#expect(stages[3].frame == .zero)
		container.split = nil
		#expect(stages.allSatisfy { $0.frame == .zero })
	}

	/// DEV-1529: coming in, each pane's stage moves with the page area coming in, as one, once its
	/// page has drawn; every layer is back as it was at the end.
	@Test
	internal func everyPaneOfASplitMovesInFromItsStage() throws {
		let (_, content) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		let stages = [CGRect(x: 300, y: 8, width: 442, height: 756), CGRect(x: 750, y: 8, width: 442, height: 756)].map { frame in
			let stage = NSView(frame: frame)
			stage.wantsLayer = true
			content.addSubview(stage)
			return stage
		}
		let split = MainSpaceTransitionCardContent.split(.init(orientation: .horizontal, fractions: [0.5, 0.5]))
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: split, incomingAppearance: nil, isRevealed: true)
		view.takeIncomingPane(stage: stages[0])
		view.takeIncomingPane(stage: stages[0])
		#expect(view.incomingPageCount == 1, "a pane joins once")
		#expect(!view.incomingCardView.isHidden, "the other pane's card still stands in")
		view.takeIncomingPane(stage: stages[1])
		#expect(view.incomingPageCount == 2)
		#expect(view.movesIncoming(stage: stages[1]))

		view.show(style: .scroll, direction: 1, progress: 0.5)
		let layers = try stages.map { try #require($0.layer) }
		#expect(!CATransform3DIsIdentity(layers[0].transform))
		#expect(CATransform3DEqualToTransform(layers[0].transform.translationOnly, layers[1].transform.translationOnly))

		view.land()
		for layer in layers { #expect(CATransform3DIsIdentity(layer.transform), "at rest in place") }
		view.end()
		for layer in layers {
			#expect(CATransform3DIsIdentity(layer.transform))
			#expect(layer.mask == nil)
		}
		#expect(!view.hasIncomingPage)
	}

	/// DEV-1529: a Split View coming in names each pane's tab with its pane's card, from the window
	/// content's top-left, so a Peek parked over any pane, not only the selected tab's, comes in
	/// over its own pane.
	@Test
	internal func aSplitsArrivalNamesEachPaneAndItsFrame() throws {
		let group = try #require(Self.organization().splits.first)
		let card = CGRect(x: 300, y: 8, width: 1_008, height: 700)
		let arrival = MainSpaceTransition.arrival(at: Self.space.rawValue, tab: Self.left, split: group, card: card)
		let frames = MainSpaceTransitionCardContent.SplitCards(orientation: .horizontal, fractions: [0.7, 0.3]).frames(in: card.size)
		expectNoDifference(arrival.panes.map(\.tabID), [Self.left.rawValue, Self.right.rawValue])
		expectNoDifference(arrival.paneFrame(showing: Self.right.rawValue), frames[1].offsetBy(dx: 300, dy: 8))
		#expect(arrival.shows(Self.right.rawValue))
		#expect(arrival.shows(Self.left.rawValue))
		#expect(!arrival.shows(Self.alone.rawValue))

		// A page alone is the page card: no panes.
		let page = MainSpaceTransition.arrival(at: Self.space.rawValue, tab: Self.alone, split: nil, card: card)
		#expect(page.panes.isEmpty)
		#expect(page.shows(Self.alone.rawValue))
		#expect(page.paneFrame(showing: Self.alone.rawValue) == nil)
	}

	/// DEV-1529: a Peek in the tab content of a page leaving moves with it by its own layer, and only
	/// its card's page darkens; a Peek over a tab the window doesn't show, or one with nothing in it,
	/// stays. Every layer is back as it was at the hand-off.
	@Test
	internal func aPeekLeavesWithItsPageByItsLayer() throws {
		let (_, content) = Self.window()
		let card = CGRect(x: 60, y: 0, width: 760, height: 784)
		let shade = CGRect(x: 60, y: 0, width: 714, height: 784)
		let peek = BrowserLayerHostView(tabID: Self.left, card: card, shade: shade, shadeCornerRadius: 12, isActive: true)
		let other = BrowserLayerHostView(tabID: Self.alone, card: card, isActive: true)
		let empty = BrowserLayerHostView(tabID: Self.left, card: card, isActive: false)
		for host in [peek, other, empty] {
			host.frame = CGRect(x: 300, y: 8, width: 892, height: 784)
			content.addSubview(host)
		}
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [Self.left], outgoingContent: .page, incomingContent: .emptyPage, incomingAppearance: nil, isRevealed: true)
		#expect(view.outgoingLayerCount == 1)

		view.show(style: .scroll, direction: 1, progress: 0.5)
		let layer = try #require(peek.layer)
		#expect(!CATransform3DIsIdentity(layer.transform))
		#expect(CATransform3DIsIdentity(try #require(other.layer).transform), "another tab's Peek stays")
		#expect(layer.mask == nil, "nothing clips it")
		let dim = try #require(layer.sublayers?.first { $0.zPosition == 10_000 })
		#expect(dim.frame == peek.convertToLayer(shade))
		#expect(dim.cornerRadius == 12)

		view.land()
		view.handOver()
		#expect(CATransform3DIsIdentity(layer.transform))
		#expect(layer.sublayers?.contains { $0.zPosition == 10_000 } != true)
		#expect(view.outgoingLayerCount == 0)
		view.end()
	}

	/// DEV-1529: a Peek coming back with its space is drawn in the tab content coming in, out of
	/// sight until the transition moves it in with its page; it shows from where the page area
	/// coming in stands, and goes back out of sight at the end.
	@Test
	internal func aPeekComesInWithItsPageByItsLayer() throws {
		let (_, content) = Self.window()
		let card = CGRect(x: 60, y: 0, width: 760, height: 784)
		let peek = BrowserLayerHostView(tabID: Self.left, card: card, isActive: true, isArriving: true)
		peek.frame = CGRect(x: 300, y: 8, width: 892, height: 784)
		content.addSubview(peek)
		#expect(peek.alphaValue == 0, "out of sight until it moves")
		#expect(peek.hitTest(CGPoint(x: 500, y: 400)) == nil, "no click reaches it")

		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		view.begin(stage: nil, pages: [Self.left], outgoingContent: .page, incomingContent: .page, incomingAppearance: nil, isRevealed: true)
		#expect(view.outgoingLayerCount == 0, "a layer coming in never leaves")
		view.takeIncomingLayer(peek)
		view.takeIncomingLayer(peek)
		#expect(view.incomingLayerCount == 1)
		#expect(peek.alphaValue == 1)
		let layer = try #require(peek.layer)
		#expect(!CATransform3DIsIdentity(layer.transform), "where the page area coming in stands")

		view.show(style: .scroll, direction: 1, progress: 0.5)
		view.land()
		#expect(CATransform3DIsIdentity(layer.transform), "at rest in place")
		view.end()
		#expect(view.incomingLayerCount == 0)
		#expect(peek.alphaValue == 0)
	}

	/// DEV-1529: the tab content coming in stands over each pane coming in: a Split View's, or the
	/// page card for a page alone.
	@Test
	internal func theTabContentComingInIsOverEachPane() {
		let card = CGRect(x: 300, y: 8, width: 900, height: 784)
		let page = BrowserPageAreaArrival(spaceID: Self.space.rawValue, tabID: Self.alone.rawValue)
		expectNoDifference(MainIncomingTabContent.panes(of: page, card: card), [.init(tabID: Self.alone.rawValue, frame: card)])
		expectNoDifference(MainIncomingTabContent.panes(of: page, card: nil), [])
		let empty = BrowserPageAreaArrival(spaceID: Self.space.rawValue, tabID: nil)
		expectNoDifference(MainIncomingTabContent.panes(of: empty, card: card), [])
		let panes: [BrowserPageAreaArrival.Pane] = [.init(tabID: Self.left.rawValue, frame: .init(x: 300, y: 8, width: 440, height: 784))]
		let split = BrowserPageAreaArrival(spaceID: Self.space.rawValue, tabID: Self.left.rawValue, panes: panes)
		expectNoDifference(MainIncomingTabContent.panes(of: split, card: card), panes)
	}

	/// A window that's never shown.
	private static func window() -> (window: NSWindow, content: NSView) {
		let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: true)
		let content = NSView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
		content.wantsLayer = true
		window.contentView = content
		return (window, content)
	}
}

extension CATransform3D {
	/// The transform's translation, which the two panes share in a scroll: they move as one.
	fileprivate var translationOnly: CATransform3D {
		CATransform3DMakeTranslation(m41, m42, m43)
	}
}
