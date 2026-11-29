import BrowserCore
import SwiftUI

/// Every media item of the window at the bottom of the sidebar (DEV-1245). At rest it shows one,
/// `restingID`; hovering expands it into the whole stack, in the order given, scrolling once it
/// holds more than about three and a half items.
///
/// The rows live in one scroll view at all times, so the row under the pointer keeps its identity
/// and its own hover as the stack expands around it; the caller rests on the last row that plays,
/// so the stack mostly grows upward from it, and a long stack opens scrolled to it.
///
/// The stack's height is its rows' height, taken in the same layout pass that lays them out
/// (`SidebarMediaStackFit`, DEV-1383), so rows arriving or leaving, a row growing under the
/// pointer and the stack's own frame are one transaction with one animation. It clips its rows,
/// so a row that arrives shows only inside the frame as it grows (DEV-1244).
public struct SidebarMediaStack<Row: View>: View {
	private let ids: [BrowserMediaSource.ID]
	private let restingID: BrowserMediaSource.ID
	private let row: (BrowserMediaSource.ID) -> Row

	@SwiftUI.State
	private var isPointerInside: Bool

	@Environment(\.sidebarMediaStackHover)
	private var hoverOverride

	/// Whether the rows are taller than the stack may be, so it scrolls. It changes only as the
	/// rows cross that height, and sizes nothing.
	@SwiftUI.State
	private var scrolls: Bool

	/// The row the scroll view keeps at its bottom edge: the resting one, where the pointer is.
	@SwiftUI.State
	private var scrolledID: BrowserMediaSource.ID?

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	/// VoiceOver doesn't hover, so it gets the whole stack at all times.
	@Environment(\.accessibilityVoiceOverEnabled)
	private var voiceOver

	/// About three and a half resting rows, so a cut row hints that the stack scrolls.
	private static var maxHeight: CGFloat { 140 }

	private static var spacing: CGFloat { 4 }

	public init(
		ids: [BrowserMediaSource.ID],
		restingID: BrowserMediaSource.ID,
		@ViewBuilder row: @escaping (BrowserMediaSource.ID) -> Row
	) {
		self.ids = ids
		self.restingID = restingID
		self.row = row
		self._isPointerInside = .init(initialValue: false)
		self._scrolls = .init(initialValue: false)
		self._scrolledID = .init(initialValue: restingID)
	}

	public var body: some View {
		SidebarMediaStackFit(maxHeight: Self.maxHeight) {
			ScrollView(.vertical) {
				VStack(spacing: Self.spacing) {
					ForEach(shownIDs, id: \.self) { id in
						row(id)
							.transition(.opacity)
					}
				}
				.scrollTargetLayout()
				.onGeometryChange(for: Bool.self) { $0.size.height > Self.maxHeight } action: {
					scrolls = $0
				}
			}
			.scrollDisabled(!scrolls)
			.scrollBounceBehavior(.basedOnSize)
			.defaultScrollAnchor(.bottom)

			// A long stack opens scrolled to the resting row, so the rows that arrive go around it
			// rather than under the pointer.
			.scrollPosition(id: $scrolledID, anchor: .bottom)
		}
		.onChange(of: hovered) { scrolledID = restingID }
		.clipped()

		// Media starting or ending while the stack shows moves it as the pointer does.
		.animation(animation, value: shownIDs)
		.onHover { isHovered in
			withAnimation(animation) { isPointerInside = isHovered }
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(Text(localized: .appUI.media.stack))
	}

	private var hovered: Bool {
		hoverOverride ?? isPointerInside
	}

	/// The resting item alone, or every item while the stack is hovered or VoiceOver is on.
	private var shownIDs: [BrowserMediaSource.ID] {
		guard !hovered, !voiceOver, ids.contains(restingID) else { return ids }
		return [restingID]
	}

	private var animation: Animation? {
		reduceMotion ? nil : SidebarMediaMotion.animation
	}
}

/// The one animation of the sidebar's media stack (DEV-1383): the player appearing and going, the
/// stack expanding and collapsing, a row growing under the pointer, and the tab list above making
/// room. A spring, so moving the pointer away mid-way turns it round from where it is.
public enum SidebarMediaMotion {
	public static let animation: Animation = .snappy(duration: 0.2)
}

/// Gives a scroll view its content's height up to `maxHeight`, in the layout pass that lays the
/// content out (DEV-1383).
///
/// Measuring the rows and setting a height from the measurement took a second transaction: for
/// the update in between the rows were taller than the scroll view, which scrolled them to keep
/// its bottom edge, and the height then animated on its own, relaid out every frame.
private struct SidebarMediaStackFit: Layout {
	fileprivate let maxHeight: CGFloat

	fileprivate func sizeThatFits(
		proposal: ProposedViewSize,
		subviews: Subviews,
		cache: inout Void
	) -> CGSize {
		guard let content = subviews.first
		else { return .zero }

		let ideal = content.sizeThatFits(.init(width: proposal.width, height: nil))
		return .init(
			width: proposal.width ?? ideal.width,
			height: min(ideal.height, maxHeight)
		)
	}

	fileprivate func placeSubviews(
		in bounds: CGRect,
		proposal: ProposedViewSize,
		subviews: Subviews,
		cache: inout Void
	) {
		subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
	}
}

extension EnvironmentValues {
	/// Holds the sidebar's media stack expanded, or not, whatever the pointer does, for offscreen
	/// snapshots. Nil follows the pointer.
	@Entry
	internal var sidebarMediaStackHover: Bool? = nil

	/// Holds the stack's rows hovered, or not, the same way.
	@Entry
	internal var sidebarMediaHover: Bool? = nil
}
