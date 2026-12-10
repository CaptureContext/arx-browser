import BrowserCore
import CoreGraphics
import QuartzCore

/// Where a page area is drawn during a space transition (DEV-1433), as a translation and a scale
/// about its centre, and how dark it is.
public struct SpaceTransitionCard: Equatable, Sendable {
	/// Sideways, in points, from where the page area rests.
	public var translation: CGFloat
	public var scale: CGFloat

	/// 0 is the page area as it is, 1 is black.
	public var dim: CGFloat

	public init(
		translation: CGFloat,
		scale: CGFloat,
		dim: CGFloat
	) {
		self.translation = translation
		self.scale = scale
		self.dim = dim
	}

	public static let resting: Self = .init(translation: 0, scale: 1, dim: 0)

	/// The transform a layer centred on its resting place takes to be drawn here.
	public var transform: CATransform3D {
		CATransform3DScale(CATransform3DMakeTranslation(translation, 0, 0), scale, scale, 1)
	}

	/// The same as a transform about `centre`, a point measured from where the transform turns,
	/// such as a `sublayerTransform`'s, which turns about its layer's anchor.
	public func transform(about centre: CGPoint) -> CATransform3D {
		let toCentre: CATransform3D = CATransform3DMakeTranslation(-centre.x, -centre.y, 0)
		let back: CATransform3D = CATransform3DMakeTranslation(centre.x, centre.y, 0)
		return CATransform3DConcat(CATransform3DConcat(toCentre, transform), back)
	}

	/// Where a landing through `cards`, a keyframe every `interval` seconds, draws its page area
	/// `elapsed` seconds in, as Core Animation's linear keyframes do between two of them: what
	/// follows a landing on the main thread draws it on the same path as the pages, never a
	/// keyframe behind or ahead (DEV-1508).
	public static func interpolated(
		_ cards: [Self],
		elapsed: TimeInterval,
		every interval: TimeInterval
	) -> Self {
		guard let first = cards.first, let last = cards.last else { return .resting }
		guard cards.count > 1, interval > 0, elapsed > 0 else { return first }

		let position: Double = elapsed / interval
		let index: Int = Int(position.rounded(.down))
		guard index < cards.count - 1 else { return last }

		let from = cards[index]
		let to = cards[index + 1]
		let fraction = CGFloat(position - Double(index))
		return .init(
			translation: from.translation + (to.translation - from.translation) * fraction,
			scale: from.scale + (to.scale - from.scale) * fraction,
			dim: from.dim + (to.dim - from.dim) * fraction
		)
	}
}

/// The geometry of the space transitions (DEV-1433).
///
/// Only two page areas are ever drawn: the one the window showed, at `0`, and the one it's going
/// to, at `direction`, one step to the right for a later space and to the left for an earlier
/// one. A slide that passes several spaces, from the switcher or a shortcut, is drawn as one step
/// between those two: the spaces passed have no page in the window to show.
public enum SpaceTransitionLayout {
	/// The space between two page areas in Scroll: the margin each keeps from the window's edge.
	public static let scrollGap: CGFloat = 2 * BrowserMetrics.PageCard.inset

	/// How dark a page area one full step from the middle is in Scroll, black's opacity over it
	/// (3 Dec 2026, Max: "additional darkness could be applied and progressively removed as view
	/// goes in"). In the middle it's none, so a page area leaves and arrives as it looks at rest,
	/// darkening as it goes and lightening as it comes, the same both ways.
	public static let scrollDarkness: CGFloat = 0.25

	/// The page area at `offset` steps from the middle, with the transition `progress` of the way
	/// from the page area at 0 (`0`) to its neighbour (`1` or `-1`), each `width` points wide.
	public static func card(
		style: SpaceTransitionStyle,
		offset: CGFloat,
		progress: CGFloat,
		width: CGFloat
	) -> SpaceTransitionCard {
		switch style {
		case .instant:
			return offset == 0 ? .resting : .init(translation: offset * (width + scrollGap), scale: 1, dim: 0)

		case .scroll:
			return .init(
				translation: offset * (width + scrollGap),
				scale: 1,
				dim: scrollDarkness * min(abs(offset), 1)
			)

		case .lightweight:
			// The gap stays the same: at rest the next page area is one gap past the edge.
			let scale: CGFloat = SpaceTransitionMath.scale(progress: progress)
			let spacing: CGFloat = width * scale + SpaceTransitionMath.gap
			return .init(
				translation: offset * spacing,
				scale: scale,
				dim: SpaceTransitionMath.dim(offCentre: abs(offset))
			)

		case .magnetic:
			let gap: CGFloat = SpaceTransitionMath.gap / max(width, 1)
			return .init(
				translation: SpaceTransitionMath.magneticPosition(offset: offset, gap: gap) * width,
				scale: SpaceTransitionMath.magneticScale(offset: offset),
				dim: SpaceTransitionMath.dim(offCentre: abs(offset))
			)
		}
	}

	/// The page area the window showed and the one it's going to, with the transition
	/// `progress` of the way between them, signed as `direction` is.
	public static func cards(
		style: SpaceTransitionStyle,
		progress: CGFloat,
		direction: CGFloat,
		width: CGFloat
	) -> (outgoing: SpaceTransitionCard, incoming: SpaceTransitionCard) {
		let signed: CGFloat = progress * direction
		return (
			card(style: style, offset: -signed, progress: signed, width: width),
			card(style: style, offset: direction - signed, progress: signed, width: width)
		)
	}
}

/// Where the sidebar's track stands as a transition from the space it rested on to another
/// (DEV-1433): the track's positions are space indices, whole at rest.
public struct SpaceTransitionPath: Equatable, Sendable {
	/// The space the track rested on when the transition began.
	public var origin: Int

	/// The space the track is going to: the next stop on its way, or the one it's landing on.
	public var target: Int

	public init(
		origin: Int,
		target: Int
	) {
		self.origin = origin
		self.target = target
	}

	/// `1` toward a later space, `-1` toward an earlier one, `0` for none.
	public var direction: CGFloat {
		target == origin ? 0 : (target > origin ? 1 : -1)
	}

	/// How far from the origin to the target the track at `position` is, from 0 to 1: a slide
	/// passing several spaces is one step between its two ends.
	public func progress(at position: CGFloat) -> CGFloat {
		guard target != origin else { return 0 }
		let fraction: CGFloat = (position - CGFloat(origin)) / CGFloat(target - origin)
		return min(max(fraction, 0), 1)
	}

	/// How far past a stop the track may give under the fingers and still be heading for it,
	/// in spaces: the give past a stop is a small part of a page (`SidebarTrack.give`).
	public static let overshoot: CGFloat = 0.15

	/// The path the track at `position` is on, from `origin` among `count` spaces: toward the
	/// space it's passing, or `origin` alone while it's on it or past either end. A track giving
	/// a little past the next stop is still heading for that stop, not the one after it.
	public static func following(
		position: CGFloat,
		from origin: Int,
		count: Int
	) -> Self {
		let travel: CGFloat = position - CGFloat(origin)
		guard travel != 0 else { return .init(origin: origin, target: origin) }
		let steps: Int = max(1, Int((abs(travel) - overshoot).rounded(.up)))
		let target: Int = origin + (travel > 0 ? steps : -steps)
		return .init(origin: origin, target: (0..<count).contains(target) ? target : origin)
	}
}
