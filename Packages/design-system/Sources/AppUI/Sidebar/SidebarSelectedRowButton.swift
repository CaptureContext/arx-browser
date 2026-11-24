import SwiftUI

/// Where a space's selected row lies against the part of its list on screen: in view, or
/// scrolled past above or below.
internal enum SidebarSelectedRowSide: Equatable, Sendable {
	case visible
	case above
	case below

	/// `frame` is the row's, in the list's content coordinates; `visible` the content on screen.
	/// A row with no frame, not in the list at all, counts as in view.
	internal static func side(
		of frame: CGRect?,
		visible: ClosedRange<CGFloat>
	) -> Self {
		guard let frame else { return .visible }
		if frame.midY < visible.lowerBound { return .above }
		if frame.midY > visible.upperBound { return .below }
		return .visible
	}
}

/// The selected row's side, and how far the list's pinned header reaches down over it, so a
/// button at the top sits under the header.
internal struct SidebarSelectedRowPlacement: Equatable, Sendable {
	internal var side: SidebarSelectedRowSide = .visible
	internal var topInset: CGFloat = 0
}

/// The selected row's last frame in its list, kept while the lazy stack has it built.
internal struct SidebarSelectedRowFrame: Equatable, Sendable {
	internal var id: SidebarItem.ID
	internal var frame: CGRect
}

/// Where a space's selected row is: its last frame, written as the row lays out and read only
/// when the list scrolls, and its place against the visible part, which only the button reads. So
/// neither runs the sidebar's body.
@Observable
@MainActor
internal final class SidebarSelectedRowTracker {
	internal var placement: SidebarSelectedRowPlacement = .init()

	@ObservationIgnored
	internal var frame: SidebarSelectedRowFrame?

	internal init() {}
}

/// The button at one edge of the list, shown while the selected row lies past it.
internal struct SidebarSelectedRowOverlay: View {
	internal let tracker: SidebarSelectedRowTracker
	internal let side: SidebarSelectedRowSide
	internal let action: () -> Void

	internal var body: some View {
		let placement = tracker.placement
		if placement.side == side {
			SidebarSelectedRowButton(side: side, action: action)
				.padding(.top, side == .above ? placement.topInset + SidebarSelectedRowButton.margin : 0)
				.padding(.bottom, side == .below ? SidebarSelectedRowButton.margin : 0)
				.transition(SidebarSelectedRowButton.transition(side))
		}
	}
}

/// The round button over a space's list while its selected tab is scrolled out of view, at the
/// edge the tab lies past; pressing it scrolls back to the tab.
internal struct SidebarSelectedRowButton: View {
	private let side: SidebarSelectedRowSide
	private let action: () -> Void

	internal init(
		side: SidebarSelectedRowSide,
		action: @escaping () -> Void
	) {
		self.side = side
		self.action = action
	}

	internal var body: some View {
		Button(action: action) {
			Image(systemName: side == .above ? "arrow.up" : "arrow.down")
				.font(.system(size: 15, weight: .semibold))
				.foregroundStyle(.black.opacity(0.85))
				.frame(width: Self.size, height: Self.size)
				.background(.white, in: .circle)
				.browserShadow(.init(opacity: 0.25, radius: 6, y: 2))
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.help(String.localized(.appUI.sidebar.showSelectedTab))
		.accessibilityLabel(Text(localized: .appUI.sidebar.showSelectedTab))
	}

	internal static let size: CGFloat = 32

	/// Clear of the list's edge, and of the pinned header or the footer beside it.
	internal static let margin: CGFloat = 8

	/// It grows out of the edge it points past with a bounce, and goes at once.
	internal static func transition(_ side: SidebarSelectedRowSide) -> AnyTransition {
		.asymmetric(
			insertion: .scale(scale: 0.4, anchor: side == .above ? .top : .bottom)
				.combined(with: .move(edge: side == .above ? .top : .bottom))
				.combined(with: .opacity),
			removal: .identity
		)
	}

	internal static let appearance: Animation = .bouncy(duration: 0.45, extraBounce: 0.2)
}

extension SidebarItem {
	/// Whether this row shows `id`: it is that item, or a Split View row with it as a member.
	internal func contains(_ id: SidebarItem.ID) -> Bool {
		self.id == id || split?.memberIDs.contains(id) == true
	}
}
