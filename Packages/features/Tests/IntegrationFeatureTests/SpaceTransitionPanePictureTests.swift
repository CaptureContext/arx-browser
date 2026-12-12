import AppKit
import AppUI
import BrowserCore
import CustomDump
import Foundation
import SwiftUI
import Testing

@testable import MainFeature

/// DEV-1529 (Max, 12 Dec 2026): the headers hid as a transition set out, and a Split View coming
/// back to its space showed blank cards until its pages drew. A pane's header now travels as a
/// picture with its page, and a space keeps its panes' last pictures, header and page, for coming
/// back to it, until each page has drawn.
@MainActor
@Suite(.serialized)
internal struct SpaceTransitionPanePictureTests {
	private static let left: BrowserCore.Tab.ID = .init(rawValue: UUID(1))
	private static let right: BrowserCore.Tab.ID = .init(rawValue: UUID(2))

	/// Each pane is its page and the header over it, from the card's top-left, in the panes' order;
	/// only a pane with a header is pictured.
	@Test
	internal func aPaneIsItsPageAndTheHeaderOverIt() {
		// A view with y up: the pages are 8 from the card's bottom, under a 36 pt header.
		let card = CGRect(x: 300, y: 8, width: 892, height: 784)
		let pages: [(tabID: BrowserCore.Tab.ID, frame: CGRect)] = [
			(Self.right, CGRect(x: 750, y: 8, width: 442, height: 748)),
			(Self.left, CGRect(x: 300, y: 8, width: 442, height: 748)),
		]
		var pictured: [CGRect] = []
		let pictures = MainSpaceTransitionView.pictures(
			of: pages,
			order: [Self.left, Self.right],
			headerHeights: [Self.left: 36, Self.right: 0],
			card: card
		) { rect in
			pictured.append(rect)
			return Self.image()
		}
		expectNoDifference(pictures.map(\.tabID), [Self.left, Self.right])
		expectNoDifference(pictures[0].frame, CGRect(x: 0, y: 0, width: 442, height: 784))
		expectNoDifference(pictures[0].headerFrame, CGRect(x: 0, y: 0, width: 442, height: 36))
		#expect(pictures[0].header != nil)
		expectNoDifference(pictures[1].frame, CGRect(x: 450, y: 36, width: 442, height: 748))
		#expect(pictures[1].header == nil, "no header, nothing pictured")
		expectNoDifference(pictured, [CGRect(x: 300, y: 756, width: 442, height: 36)])
	}

	/// A space keeps its panes' pictures for the same tabs in the same panes only, gets each page's
	/// picture when the engine has taken it, and the window keeps a few spaces, the latest first.
	@Test
	internal func aSpaceKeepsItsPanesPicturesForTheSameTabs() {
		var cache = MainPanePictureCache()
		let space = UUID(10)
		let pictures: [MainPanePicture] = [
			.init(tabID: Self.left, frame: .init(x: 0, y: 0, width: 442, height: 784), headerHeight: 36),
			.init(tabID: Self.right, frame: .init(x: 450, y: 0, width: 442, height: 784), headerHeight: 36),
		]
		cache.keep(pictures, for: space)
		let page = Self.image()
		cache.setPage(page, of: Self.right, in: space)
		#expect(cache[space]?[1].page === page)
		#expect(cache[space]?[0].page == nil)

		#expect(MainPanePicture.matching(cache[space], tabs: [Self.left, Self.right]).count == 2)
		#expect(MainPanePicture.matching(cache[space], tabs: [Self.right, Self.left]).isEmpty, "other panes")
		#expect(MainPanePicture.matching(cache[space], tabs: [Self.left]).isEmpty)
		#expect(MainPanePicture.matching(nil, tabs: [Self.left]).isEmpty)

		for index in 0..<MainPanePictureCache.capacity {
			cache.keep([pictures[0]], for: UUID(100 + index))
		}
		#expect(cache[space] == nil, "the oldest space goes")
		#expect(cache[UUID(100 + MainPanePictureCache.capacity - 1)] != nil)
	}

	/// The headers leave as pictures over the real pages: only the pictures darken, and no card is
	/// drawn under them; a Split View comes in with its panes' pictures where the window lays its
	/// panes out now.
	@Test
	internal func headersLeaveAsPicturesAndASplitComesBackWithItsPanes() throws {
		let headers: [MainPanePicture] = [
			.init(tabID: Self.left, frame: .init(x: 0, y: 0, width: 442, height: 784), headerHeight: 36, header: Self.image()),
		]
		let card = MainSpaceTransitionCardView(frame: CGRect(x: 0, y: 0, width: 908, height: 800))
		card.prepare(
			in: CGRect(x: 8, y: 8, width: 892, height: 784),
			content: .panes,
			hairline: CGColor(gray: 0.5, alpha: 1),
			pictures: headers,
			drawsContent: false,
			environment: .init()
		)
		expectNoDifference(card.pictures, headers)
		#expect(!card.drawsOneHairline)

		let (_, content) = Self.window()
		let view = MainSpaceTransitionView()
		view.frame = CGRect(x: 292, y: 0, width: 908, height: 800)
		content.addSubview(view)
		let split = MainSpaceTransitionCardContent.split(.init(orientation: .horizontal, fractions: [0.5, 0.5]))
		let page = Self.image()
		let kept: [MainPanePicture] = [
			.init(tabID: Self.left, frame: .init(x: 0, y: 0, width: 400, height: 700), headerHeight: 36, header: Self.image(), page: page),
			.init(tabID: Self.right, frame: .init(x: 410, y: 0, width: 400, height: 700), headerHeight: 36, header: Self.image()),
		]
		view.begin(stage: nil, pages: [], outgoingContent: .page, incomingContent: split, incomingAppearance: nil, isRevealed: true, incomingPictures: kept)
		let incoming = view.incomingCardView.pictures
		#expect(incoming.count == 2)
		let frames = MainSpaceTransitionCardContent.SplitCards(orientation: .horizontal, fractions: [0.5, 0.5]).frames(in: view.cardFrame.size)
		expectNoDifference(incoming.map(\.frame), frames)
		#expect(incoming[0].page === page)

		// Pictures of other panes, or none, aren't drawn.
		view.retarget(incomingContent: split, incomingAppearance: nil, incomingPictures: [kept[0]])
		#expect(view.incomingCardView.pictures.isEmpty)
		view.end()
		#expect(view.incomingCardView.pictures.isEmpty)
	}

	private static func image() -> CGImage {
		let context = CGContext(
			data: nil,
			width: 4,
			height: 4,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)!
		return context.makeImage()!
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
