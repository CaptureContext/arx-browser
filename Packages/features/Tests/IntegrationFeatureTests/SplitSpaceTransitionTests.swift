import AppKit
import AppUI
import BrowserCore
import QuartzCore
import SwiftUI
import Testing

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

	/// A landing space showing a split stages its selected tab, so it draws ahead of the hand-off,
	/// but never shows it over the card alone.
	@Test
	internal func aLandingSplitsPageIsStagedButNotShownAlone() {
		let landing = BrowserCore.Tab.ID(rawValue: UUID(30))
		let shown = BrowserCore.Tab.ID(rawValue: UUID(31))
		let split = MainPageStaging.stagedTab(isSplit: false, revealed: landing, revealedShowsSplit: true, isLanding: true, pressed: nil, shown: shown)
		#expect(split == (landing, false))
		let page = MainPageStaging.stagedTab(isSplit: false, revealed: landing, revealedShowsSplit: false, isLanding: true, pressed: nil, shown: shown)
		#expect(page == (landing, true))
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
