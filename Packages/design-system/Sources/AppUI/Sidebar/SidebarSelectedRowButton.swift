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

	/// The content between the list's header and its bottom edge. `visibleRect` is the scroll
	/// view's whole frame in content coordinates, the part under the header included, and
	/// `insets` what the header and anything like it cover.
	///
	/// A scroll geometry's `containerSize` already leaves those insets out while its offset
	/// starts above them, so a bottom edge taken from the two counted the header twice and
	/// called the rows in the last header's height of the list scrolled past (DEV-1413).
	internal static func visibleRows(
		in visibleRect: CGRect,
		insets: EdgeInsets
	) -> ClosedRange<CGFloat> {
		let top: CGFloat = visibleRect.minY + insets.top
		return top ... max(top, visibleRect.maxY - insets.bottom)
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

extension EnvironmentValues {
	/// A tracker a sidebar uses in place of its own, so a test that hosts the sidebar can read
	/// back where it measured the selected row and which button it shows.
	@Entry
	internal var sidebarSelectedRowTracker: SidebarSelectedRowTracker?
}

/// The button at one edge of the list, shown while the selected row lies past it.
internal struct SidebarSelectedRowOverlay: View {
	internal let tracker: SidebarSelectedRowTracker
	internal let side: SidebarSelectedRowSide
	internal let action: () -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal var body: some View {
		let placement = tracker.placement

		// The button's place stays laid out while it is away, and the padding that puts it
		// under the header is outside what comes and goes: the button grows where it stands,
		// not from the top of the padding, which is the top of the sidebar.
		ZStack {
			if placement.side == side {
				SidebarSelectedRowButton(side: side, action: action)
					.transition(SidebarSelectedRowButton.Entrance(reduceMotion: reduceMotion).transition)
			}
		}
		.frame(width: SidebarSelectedRowButton.size, height: SidebarSelectedRowButton.size)
		.padding(.top, side == .above ? placement.topInset + SidebarSelectedRowButton.margin : 0)
		.padding(.bottom, side == .below ? SidebarSelectedRowButton.margin : 0)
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

	/// How the button comes in: in place, never moved in from an edge.
	internal enum Entrance: Equatable, Sendable {
		/// Growing from its own middle as it fades in.
		case scaleAndFade

		/// Fading in alone, with Reduce Motion.
		case fade

		internal init(reduceMotion: Bool) {
			self = reduceMotion ? .fade : .scaleAndFade
		}

		/// It goes at once either way.
		internal var transition: AnyTransition {
			switch self {
			case .scaleAndFade:
				.asymmetric(
					insertion: .scale(scale: Self.startScale).combined(with: .opacity),
					removal: .identity
				)

			case .fade:
				.asymmetric(insertion: .opacity, removal: .identity)
			}
		}

		internal var animation: Animation {
			switch self {
			case .scaleAndFade: .bouncy(duration: 0.45, extraBounce: 0.2)
			case .fade: .easeOut(duration: 0.15)
			}
		}

		internal static let startScale: CGFloat = 0.4
	}

	internal static func appearance(reduceMotion: Bool) -> Animation {
		Entrance(reduceMotion: reduceMotion).animation
	}
}

extension SidebarItem {
	/// Whether this row shows `id`: it is that item, or a Split View row with it as a member.
	internal func contains(_ id: SidebarItem.ID) -> Bool {
		self.id == id || split?.memberIDs.contains(id) == true
	}
}
