import SwiftUI

extension EnvironmentValues {
	/// Set by `BrowserSidebarLayout` on its page: the page is laid out beside the docked sidebar.
	/// Unlike the sidebar's pin, it changes only at rest, never during the pin or unpin slide
	/// (28 Nov 2026). Nil outside the layout.
	@Entry
	public var browserPageIsSizedForDock: Bool? = nil
}

extension View {
	/// The page card's margin beside the docked sidebar, on the top, bottom and trailing edges.
	/// During the pin or unpin slide it moves and clips the page instead of padding it, so the page
	/// keeps one size; it pads once the page is sized for the dock, at rest.
	///
	/// `edges` leaves out the trailing edge when something sits beside the page there, such as
	/// the chat panel, which runs the window's full height (DEV-1463).
	public func browserPageCardInset(
		isDocked: Bool,
		edges: Edge.Set = [.top, .bottom, .trailing]
	) -> some View {
		modifier(BrowserPageCardInset(isDocked: isDocked, edges: edges))
	}
}

/// How the page card's margin is drawn: `padding` is laid out, and changes only at rest;
/// `visibleInset` follows the sidebar's pin and slides. The page is shifted down by
/// `visibleInset - padding`, in two offsets that each follow one of them, and clipped to
/// `visibleInset` on its bottom and trailing edges unless the padding already holds it.
internal struct BrowserPageCardInsetLayers: Equatable {
	internal var padding: CGFloat
	internal var visibleInset: CGFloat
	internal var isClippedToVisibleInset: Bool

	internal init(
		padding: CGFloat,
		visibleInset: CGFloat,
		isClippedToVisibleInset: Bool
	) {
		self.padding = padding
		self.visibleInset = visibleInset
		self.isClippedToVisibleInset = isClippedToVisibleInset
	}

	/// The clip's corner, the card's at the full margin and square with none.
	internal var visibleCornerRadius: CGFloat {
		let inset = BrowserMetrics.PageCard.inset
		return BrowserMetrics.PageCard.cornerRadius * min(1, visibleInset / inset)
	}

	/// `isSizedForDock` is nil outside a sidebar layout: the margin then follows `isDocked`, as a
	/// plain padding.
	internal static func layers(
		isDocked: Bool,
		isSizedForDock: Bool?,
		inset: CGFloat
	) -> Self {
		let isSized = isSizedForDock ?? isDocked
		return .init(
			padding: isSized ? inset : 0,
			visibleInset: isDocked ? inset : 0,
			isClippedToVisibleInset: !isSized
		)
	}
}

private struct BrowserPageCardInset: ViewModifier {
	private let isDocked: Bool
	private let edges: Edge.Set

	@Environment(\.browserPageIsSizedForDock)
	private var isSizedForDock

	fileprivate init(
		isDocked: Bool,
		edges: Edge.Set
	) {
		self.isDocked = isDocked
		self.edges = edges
	}

	fileprivate func body(content: Content) -> some View {
		let layers = BrowserPageCardInsetLayers.layers(
			isDocked: isDocked,
			isSizedForDock: isSizedForDock,
			inset: BrowserMetrics.PageCard.inset
		)
		content
			.padding(edges, layers.padding)

			// Each offset follows one value, so the slide's half animates and the rest's doesn't.
			.offset(y: -layers.padding)
			.offset(y: layers.visibleInset)
			.mask {
				ZStack {
					// At rest the padding holds the margin, and the card's shadow stays whole.
					Rectangle()
						.opacity(layers.isClippedToVisibleInset ? 0 : 1)
					// Square with no margin, so edge to edge at rest it clips nothing.
					RoundedRectangle(cornerRadius: layers.visibleCornerRadius, style: .continuous)
						.padding(edges, layers.visibleInset)
				}
			}
	}
}
