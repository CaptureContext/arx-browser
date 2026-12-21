import AppKit
import AppUI
import BrowserCore
import SwiftUI

/// A pane as a space transition last saw it (DEV-1529): its header, pictured the moment the
/// transition set out, and its page, captured by the engine a moment later. The headers hide
/// while the page area moves, so the pane's header travels as this picture with its page; a
/// Split View coming back to its space shows each pane's last picture until its page has drawn,
/// instead of a blank card (Max, 12 Dec 2026: "better than displaying empty stuff").
internal struct MainPanePicture: Equatable, @unchecked Sendable {
	internal var tabID: BrowserCore.Tab.ID

	/// The pane, header and page, in the page card from its top-left.
	internal var frame: CGRect
	internal var headerHeight: CGFloat
	internal var header: CGImage?
	internal var page: CGImage?

	/// Whether the pane was behind a Peek (DEV-1536): its header is pictured as it was drawn,
	/// scaled back and dimmed. The pane's frame is its full size.
	internal var isReceded: Bool

	internal init(
		tabID: BrowserCore.Tab.ID,
		frame: CGRect,
		headerHeight: CGFloat,
		header: CGImage? = nil,
		page: CGImage? = nil,
		isReceded: Bool = false
	) {
		self.tabID = tabID
		self.frame = frame
		self.headerHeight = headerHeight
		self.header = header
		self.page = page
		self.isReceded = isReceded
	}

	internal static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.tabID == rhs.tabID
		&& lhs.frame == rhs.frame
		&& lhs.headerHeight == rhs.headerHeight
		&& lhs.header === rhs.header
		&& lhs.page === rhs.page
		&& lhs.isReceded == rhs.isReceded
	}

	/// Where its header is, in the page card from its top-left.
	internal var headerFrame: CGRect {
		.init(x: frame.minX, y: frame.minY, width: frame.width, height: min(headerHeight, frame.height))
	}

	/// The same picture with only its header, for a pane whose own page moves with it.
	internal var headerOnly: Self {
		var picture = self
		picture.page = nil
		return picture
	}

	/// What the pictures of `space`'s panes are for: the same tabs in the same order, the panes of
	/// the Split View, or the one page, coming in.
	internal static func matching(
		_ pictures: [Self]?,
		tabs: [BrowserCore.Tab.ID]
	) -> [Self] {
		guard let pictures, !tabs.isEmpty, pictures.map(\.tabID) == tabs else { return [] }
		return pictures
	}
}

/// The pictures of the panes a space transition saw, by space, for as long as the window is
/// open: a few spaces, the most recently left first.
internal struct MainPanePictureCache {
	internal static let capacity: Int = 6

	private var spaces: [(space: UUID, pictures: [MainPanePicture])] = []

	internal subscript(space: UUID) -> [MainPanePicture]? {
		spaces.first { $0.space == space }?.pictures
	}

	/// Keeps `pictures` as `space`'s, the most recent.
	internal mutating func keep(
		_ pictures: [MainPanePicture],
		for space: UUID
	) {
		spaces.removeAll { $0.space == space }
		guard !pictures.isEmpty else { return }
		spaces.insert((space, pictures), at: 0)
		if spaces.count > Self.capacity { spaces.removeLast(spaces.count - Self.capacity) }
	}

	/// Gives `tab`'s pane in `space` its page's picture, if the pane still shows it.
	internal mutating func setPage(
		_ image: CGImage?,
		of tab: BrowserCore.Tab.ID,
		in space: UUID
	) {
		guard
			let image,
			let index = spaces.firstIndex(where: { $0.space == space }),
			let pane = spaces[index].pictures.firstIndex(where: { $0.tabID == tab })
		else { return }
		spaces[index].pictures[pane].page = image
	}
}

/// The panes' pictures on a transition's own card, each in its pane's rounded shape: the header
/// at the top and the page under it, where there's a picture of it.
internal struct MainPanePicturesView: View {
	internal let pictures: [MainPanePicture]

	internal var body: some View {
		ZStack(alignment: .topLeading) {
			ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
				let shape = RoundedRectangle(cornerRadius: BrowserMetrics.PageCard.cornerRadius, style: .continuous)
				VStack(spacing: 0) {
					if let header = picture.header, picture.headerHeight > 0 {
						Image(decorative: header, scale: 1)
							.resizable()
							.frame(height: min(picture.headerHeight, picture.frame.height))
					} else if picture.header == nil, picture.page != nil {
						Color.clear
							.frame(height: min(picture.headerHeight, picture.frame.height))
					}
					if let page = picture.page {
						Image(decorative: page, scale: 1)
							.resizable()
					} else {
						Color.clear
					}
				}
				.frame(width: picture.frame.width, height: picture.page == nil ? picture.headerFrame.height : picture.frame.height, alignment: .top)
				.clipShape(UnevenRoundedRectangle(
					topLeadingRadius: BrowserMetrics.PageCard.cornerRadius,
					bottomLeadingRadius: picture.page == nil ? 0 : BrowserMetrics.PageCard.cornerRadius,
					bottomTrailingRadius: picture.page == nil ? 0 : BrowserMetrics.PageCard.cornerRadius,
					topTrailingRadius: BrowserMetrics.PageCard.cornerRadius,
					style: .continuous
				))
				.overlay {
					if picture.page != nil {
						shape.strokeBorder(BrowserTheme.pageBorder, lineWidth: BrowserMetrics.PageCard.borderWidth)
					}
				}
				.recededPane(picture.isReceded)
				.offset(x: picture.frame.minX, y: picture.frame.minY)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.allowsHitTesting(false)
	}
}
