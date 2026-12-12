import BrowserCore
import Foundation
import SwiftUI

/// What the sidebar's track asks of a window's page area as it moves between spaces (DEV-1433).
///
/// `progress` runs from 0, the space the window showed (`from`), to 1, the one the track is
/// going to (`to`), and `direction` is `1` when that's a later space and `-1` an earlier one.
public enum SidebarPageTransitionStep: Equatable, Sendable {
	/// The fingers have the track: draw this frame now.
	case show(from: UUID, to: UUID, direction: CGFloat, progress: CGFloat)

	/// A landing handed over whole: play `progresses`, one every `interval` seconds from when
	/// the render server takes them, and hold the last.
	case play(from: UUID, to: UUID, direction: CGFloat, progresses: [CGFloat], interval: TimeInterval)

	/// The track came to rest on `space`: `space == from` when the change was cancelled, or
	/// when it rested on no space, such as the Create a Space page past the last one.
	case rest(from: UUID, space: UUID)
}

/// Draws a window's page area moving with its sidebar (DEV-1433).
@MainActor
public protocol SidebarPageTransitionRenderer: AnyObject {
	func pageTransition(_ step: SidebarPageTransitionStep)
}

/// Rides the sidebar's track as its pages do (`SidebarTrackSurface`), so a window's page area
/// moves on the same frames: under the fingers a frame at a time, a landing handed to the render
/// server whole, whatever the main thread is doing (DEV-1433). A key, the switcher's buttons and
/// a swipe all move the track, so all three move the page area.
///
/// Hand one to `SidebarPager(pageTransition:)`; it says nothing to its renderer until the track
/// moves from where it rested.
@MainActor
public final class SidebarPageTransition {
	public weak var renderer: (any SidebarPageTransitionRenderer)?

	/// The spaces in the track's order.
	internal var spaceIDs: [UUID] = []

	/// The space the track rested on last, which a transition sets out from.
	private var restingIndex: Int?

	/// The transition under way, from the resting space.
	private var path: SpaceTransitionPath?

	public init() {}

	private func id(at index: Int) -> UUID? {
		spaceIDs.indices.contains(index) ? spaceIDs[index] : nil
	}

	private func origin(near position: CGFloat) -> Int {
		restingIndex ?? Int(position.rounded())
	}
}

extension SidebarPageTransition: SidebarTrackSurface {
	internal func show(position: CGFloat) {
		let origin: Int = origin(near: position)
		var path: SpaceTransitionPath = .following(position: position, from: origin, count: spaceIDs.count)

		// Back on the space it set out from, the page areas stand as they were, the last target
		// beside it.
		if path.target == origin {
			guard let current = self.path else { return }
			path = current
		}
		self.path = path
		guard let from = id(at: path.origin), let to = id(at: path.target) else { return }
		renderer?.pageTransition(.show(
			from: from,
			to: to,
			direction: path.direction,
			progress: path.progress(at: position)
		))
	}

	internal func play(
		positions: [CGFloat],
		every interval: TimeInterval
	) {
		guard let first = positions.first, let last = positions.last else { return }
		let origin: Int = origin(near: first)
		let landing: Int = Int(last.rounded())
		var path: SpaceTransitionPath = .init(origin: origin, target: landing)

		// Landing back where it set out: the page areas go back from where they are.
		if landing == origin {
			guard let current = self.path else { return }
			path = current
		}
		guard path.target != path.origin else { return }
		self.path = path
		guard let from = id(at: path.origin), let to = id(at: path.target) else { return }
		renderer?.pageTransition(.play(
			from: from,
			to: to,
			direction: path.direction,
			progresses: positions.map(path.progress(at:)),
			interval: interval
		))
	}

	internal func rest(at position: CGFloat) {
		let index: Int = Int(position.rounded())
		let path = self.path
		self.path = nil
		restingIndex = index
		guard let path, let from = id(at: path.origin) else { return }

		// Resting on no space, such as Create a Space, ends the transition where it set out.
		renderer?.pageTransition(.rest(from: from, space: id(at: index) ?? from))
	}
}

extension SpaceTransitionStyle {
	/// The style's name in Settings.
	public var title: String {
		switch self {
		case .instant: .localized(.appUI.settings.spaceTransitionInstant)
		case .scroll: .localized(.appUI.settings.spaceTransitionScroll)
		case .lightweight: .localized(.appUI.settings.spaceTransitionLightweight)
		case .magnetic: .localized(.appUI.settings.spaceTransitionMagnetic)
		}
	}
}

/// A window's page area moving between spaces (DEV-1433), for what's drawn over the window and
/// belongs to a page, and for the page area's SwiftUI parts.
///
/// The pages' own views move by their layers' transforms, which the render server draws, so
/// nothing here changes on a frame but `outgoing`. While `isMoving`, the page card's SwiftUI
/// parts (its ground, outline, shadow and headers, the empty page) hide and its clip lets go
/// (`hiddenWhilePageAreaMoves()`, `clipShapeFreeWhilePageAreaMoves(_:)`), so the page itself moves
/// past the card's place. A Peek follows the page area it's over each frame
/// (`followsPageAreaMotion(_:origin:)`), as it follows a pinch: the one leaving with `outgoing`, and
/// the one coming back to its space with `incoming` (DEV-1517).
@MainActor
@Observable
public final class BrowserPageAreaMotion {
	public var isMoving: Bool

	/// Where the page area the window showed is drawn: read only by what follows it.
	public var outgoing: SpaceTransitionCard

	/// Where the page area coming in is drawn: read only by what follows it (DEV-1517).
	public var incoming: SpaceTransitionCard

	/// The space coming in and the tab it shows, so the Peek parked over that tab comes in with
	/// its page instead of showing at the hand-off (DEV-1517). Set from the transition's start to
	/// its end, after the hand-off, so the Peek's card stays up while the window takes it back.
	public var arrival: BrowserPageAreaArrival?

	/// The page card, from the window content's top-left: where the page coming in is drawn, and
	/// what a Peek coming in with it is framed over (DEV-1517).
	public var cardFrame: CGRect?

	/// The page card's centre, from the window content's top-left, which the page area scales about.
	public var centre: CGPoint

	/// Where the pages are drawn while they move, from the window content's top-left: the page
	/// card and its margin, which the sidebar beside it covers (DEV-1508). A Peek following its
	/// page is clipped there too, so it goes under the sidebar with its page instead of over it.
	public var clip: CGRect?

	public init() {
		self.isMoving = false
		self.outgoing = .resting
		self.incoming = .resting
		self.arrival = nil
		self.centre = .zero
		self.clip = nil
		self.cardFrame = nil
	}

	/// Where `follower` is drawn now.
	public func card(for follower: BrowserPageAreaFollower) -> SpaceTransitionCard {
		switch follower {
		case .none: .resting
		case .outgoing: outgoing
		case .incoming: incoming
		}
	}
}

/// The page area a space transition brings in (DEV-1517): its space, and the tab it shows.
public struct BrowserPageAreaArrival: Equatable, Sendable {
	public var spaceID: UUID
	public var tabID: UUID?

	/// A Split View's panes coming in (DEV-1529): each pane's tab and its pane's frame, from the
	/// window content's top-left, so a Peek over any of them comes in over its own pane.
	public var panes: [Pane]

	public init(
		spaceID: UUID,
		tabID: UUID?,
		panes: [Pane] = []
	) {
		self.spaceID = spaceID
		self.tabID = tabID
		self.panes = panes
	}

	/// Whether the page area coming in shows `tab`: its one page, or one of its panes.
	public func shows(_ tab: UUID) -> Bool {
		tabID == tab || panes.contains { $0.tabID == tab }
	}

	/// The frame of the pane coming in that shows `tab`, from the window content's top-left; nil
	/// for a page alone, which is the page card.
	public func paneFrame(showing tab: UUID) -> CGRect? {
		panes.first { $0.tabID == tab }?.frame
	}

	public struct Pane: Equatable, Sendable {
		public var tabID: UUID
		public var frame: CGRect

		public init(
			tabID: UUID,
			frame: CGRect
		) {
			self.tabID = tabID
			self.frame = frame
		}
	}
}

/// Which page area something drawn over the window moves with while the page area moves between
/// spaces (DEV-1508, DEV-1517).
public enum BrowserPageAreaFollower: Equatable, Sendable {
	/// Neither: it rests in its place.
	case none

	/// The one the window showed as it set out.
	case outgoing

	/// The one coming in.
	case incoming
}

/// A floating sidebar's place over the page, from the window content's top-left, which a Peek
/// moving with its page goes under (DEV-1508). A docked sidebar is outside the page area, and
/// the page area's own clip keeps a Peek off it.
public struct BrowserFloatingSidebarFrame: Equatable, Sendable {
	public var rect: CGRect
	public var cornerRadius: CGFloat

	public init(
		rect: CGRect,
		cornerRadius: CGFloat
	) {
		self.rect = rect
		self.cornerRadius = cornerRadius
	}
}

/// The window's floating sidebar while it shows over the page (DEV-1508).
public struct BrowserFloatingSidebarFrameKey: PreferenceKey {
	public static let defaultValue: BrowserFloatingSidebarFrame? = nil

	public static func reduce(
		value: inout BrowserFloatingSidebarFrame?,
		nextValue: () -> BrowserFloatingSidebarFrame?
	) {
		value = value ?? nextValue()
	}
}

extension View {
	/// Hides a part of the page card that doesn't move with the page while the page area moves
	/// between spaces (DEV-1433).
	public func hiddenWhilePageAreaMoves() -> some View {
		modifier(PageAreaMotionHiding(showsWhileMoving: false))
	}

	/// Shows only while the page area moves between spaces (DEV-1433), as the place the page card
	/// keeps while its pages travel.
	public func shownOnlyWhilePageAreaMoves() -> some View {
		modifier(PageAreaMotionHiding(showsWhileMoving: true))
	}

	/// The page card's place while the page area moves between spaces (DEV-1433): shown at rest
	/// and while it moves, unless the card keeps no place then (`browserPageKeepsPlaceWhileMoving`,
	/// a Split View pane, DEV-1537).
	public func pagePlaceWhilePageAreaMoves() -> some View {
		modifier(PageAreaMotionPlace())
	}

	/// Clips to `shape`, except while the page area moves between spaces (DEV-1433), when the page
	/// moves past the card's place. The shape stays: only its path grows, so nothing under it is
	/// laid out or mounted again.
	public func clipShapeFreeWhilePageAreaMoves(_ shape: some Shape) -> some View {
		modifier(PageAreaMotionClip(shape: AnyShape(shape)))
	}

	/// Moves with a page area while it moves between spaces (DEV-1433), as a Peek over its tab
	/// does, clipped where the pages are and under a floating sidebar (DEV-1508). Only this reads
	/// the motion, so a frame renders nothing else.
	///
	/// - Parameters:
	///   - follower: The page area this view belongs to: the one the window showed as it set out,
	///     the one coming in (DEV-1517), or neither, when it rests in its place.
	///   - origin: This view's top-left in the window content, where `clip` is measured from.
	///   - sidebar: The floating sidebar over the page, which the pages go under, and so does this.
	public func followsPageAreaMotion(
		_ follower: BrowserPageAreaFollower = .outgoing,
		origin: CGPoint = .zero,
		under sidebar: BrowserFloatingSidebarFrame? = nil
	) -> some View {
		modifier(PageAreaMotionFollowing(follower: follower, origin: origin, sidebar: sidebar))
			.environment(\.browserPageAreaFollower, follower)
	}

	/// Darkens a part of a view following a page area as its page area darkens (DEV-1517): black
	/// over it in `shape`, as dark as the page area's own dim. Only this reads the motion.
	public func dimsWithPageArea(_ shape: some Shape) -> some View {
		overlay { PageAreaMotionDim(shape: AnyShape(shape)) }
	}

	/// Darkens SwiftUI content following a page area as its page area darkens (DEV-1517), by
	/// multiplying its colours, so only what it draws darkens. Not for a page's own view, which
	/// takes `dimsWithPageArea(_:)` instead.
	public func dimsDrawingWithPageArea() -> some View {
		modifier(PageAreaMotionTint())
	}
}

private struct PageAreaMotionPlace: ViewModifier {
	@Environment(\.browserPageAreaMotion)
	private var motion

	@Environment(\.browserPageKeepsPlaceWhileMoving)
	private var keepsPlace

	func body(content: Content) -> some View {
		content.opacity(BrowserPagePlace.isShown(isMoving: motion?.isMoving == true, keepsPlace: keepsPlace) ? 1 : 0)
	}
}

/// Whether a page card's place shows (DEV-1537): always at rest, and while the page area moves
/// only for a card that keeps it.
public enum BrowserPagePlace {
	public static func isShown(
		isMoving: Bool,
		keepsPlace: Bool
	) -> Bool {
		!isMoving || keepsPlace
	}
}

private struct PageAreaMotionHiding: ViewModifier {
	let showsWhileMoving: Bool

	@Environment(\.browserPageAreaMotion)
	private var motion

	func body(content: Content) -> some View {
		content.opacity((motion?.isMoving == true) == showsWhileMoving ? 1 : 0)
	}
}

private struct PageAreaMotionClip: ViewModifier {
	let shape: AnyShape

	@Environment(\.browserPageAreaMotion)
	private var motion

	func body(content: Content) -> some View {
		content.clipShape(FreeingShape(shape: shape, isFree: motion?.isMoving == true))
	}
}

/// A shape, or, freed, a rounded rectangle far past its bounds. Freed or not it's a rounded path,
/// so SwiftUI clips with the same kind of mask either way and moves no page view between layers
/// when it changes (a plain rectangle may be clipped another way).
private struct FreeingShape: Shape {
	let shape: AnyShape
	let isFree: Bool

	func path(in rect: CGRect) -> Path {
		guard isFree else { return shape.path(in: rect) }
		return Path(roundedRect: rect.insetBy(dx: -100_000, dy: -100_000), cornerRadius: 1, style: .continuous)
	}
}

private struct PageAreaMotionFollowing: ViewModifier {
	let follower: BrowserPageAreaFollower
	let origin: CGPoint
	let sidebar: BrowserFloatingSidebarFrame?

	@Environment(\.browserPageAreaMotion)
	private var motion

	func body(content: Content) -> some View {
		// Kept where the landing left it until the transition ends: by then a Peek of the space
		// left is parked with it. The Peek coming back follows the page area coming in, which is at
		// rest once it lands (DEV-1517).
		let card: SpaceTransitionCard = motion?.card(for: follower) ?? .resting
		let centre: CGPoint = CGPoint(x: (motion?.centre.x ?? 0) - origin.x, y: (motion?.centre.y ?? 0) - origin.y)

		// Clipped where the pages are while they move, in place, not moved with the content: the
		// pages go under the sidebar at the page card's margin, and so does what follows them. A
		// floating sidebar lies over the pages: they go under it, and so does what follows them.
		let isMoving: Bool = motion?.isMoving == true
		let clip: CGRect? = isMoving ? motion?.clip.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) } : nil
		let cutOut: BrowserFloatingSidebarFrame? = isMoving ? sidebar.map {
			.init(rect: $0.rect.offsetBy(dx: -origin.x, dy: -origin.y), cornerRadius: $0.cornerRadius)
		} : nil

		// About the page card's centre: scaled about the top-left corner, then moved so the centre
		// stays, plus the card's own move. Never animated: it follows the pages frame by frame.
		content
			.scaleEffect(card.scale, anchor: .topLeading)
			.offset(
				x: centre.x * (1 - card.scale) + card.translation,
				y: centre.y * (1 - card.scale)
			)
			.animation(nil, value: card)
			.clipShape(PageAreaFollowingClip(rect: clip, cutOut: cutOut), style: FillStyle(eoFill: true))
	}
}

/// The pages' place while they move, less a floating sidebar over them, or, at rest, a rounded
/// rectangle far past the bounds: a rounded path either way, so the clip never changes kind and
/// moves no page view between layers (as `FreeingShape`). Filled even-odd, so the sidebar's shape
/// inside the pages' place is left out.
internal struct PageAreaFollowingClip: Shape {
	let rect: CGRect?
	let cutOut: BrowserFloatingSidebarFrame?

	func path(in bounds: CGRect) -> Path {
		guard let rect else {
			return Path(roundedRect: bounds.insetBy(dx: -100_000, dy: -100_000), cornerRadius: 1, style: .continuous)
		}
		var path = Path(roundedRect: rect, cornerRadius: 1, style: .continuous)
		if let cutOut {
			let hole = cutOut.rect.intersection(rect)
			if !hole.isNull, !hole.isEmpty {
				path.addPath(Path(roundedRect: hole, cornerRadius: cutOut.cornerRadius, style: .continuous))
			}
		}
		return path
	}
}

private struct PageAreaMotionTint: ViewModifier {
	@Environment(\.browserPageAreaMotion)
	private var motion

	@Environment(\.browserPageAreaFollower)
	private var follower

	func body(content: Content) -> some View {
		let dim: CGFloat = motion?.isMoving == true ? motion?.card(for: follower).dim ?? 0 : 0
		content
			.colorMultiply(Color(white: Double(1 - dim)))
			.animation(nil, value: dim)
	}
}

private struct PageAreaMotionDim: View {
	let shape: AnyShape

	@Environment(\.browserPageAreaMotion)
	private var motion

	@Environment(\.browserPageAreaFollower)
	private var follower

	var body: some View {
		let dim: CGFloat = motion?.isMoving == true ? motion?.card(for: follower).dim ?? 0 : 0
		shape
			.fill(.black)
			.opacity(Double(dim))
			.animation(nil, value: dim)
			.allowsHitTesting(false)
	}
}

extension EnvironmentValues {
	/// How a window's page area moves when its space changes, from Settings (DEV-1433).
	@Entry
	public var spaceTransitionStyle: SpaceTransitionStyle = .instant

	/// Set by the window's Peek host, and kept by its space transition (DEV-1433).
	@Entry
	public var browserPageAreaMotion: BrowserPageAreaMotion? = nil

	/// The page area what's drawn here moves with (`followsPageAreaMotion(_:origin:under:)`),
	/// which `dimsWithPageArea(_:)` darkens with (DEV-1517).
	@Entry
	public var browserPageAreaFollower: BrowserPageAreaFollower = .none

	/// Whether a page card keeps its place, its see-through ground and hairline, while the page
	/// area moves between spaces (DEV-1433). A page alone does: the card coming in lies over it,
	/// as an empty page lies over its card at rest. A Split View pane doesn't (DEV-1537): its page
	/// travels with a ground and a hairline of its own, and a place left in the pane's shape showed
	/// as a grey card over the space coming in until the transition ended.
	@Entry
	public var browserPageKeepsPlaceWhileMoving: Bool = true
}

/// Whether a page leaves its place behind while the page area moves between spaces: the
/// see-through ground and hairline the card coming in lies over (DEV-1433, `browserPageKeepsPlaceWhileMoving`).
///
/// A Split View's panes leave none (DEV-1537). A page alone does, as Max asked on 3 Dec 2026.
/// Whether it should stop too is his open choice (DEV-1529): it's `singlePageKeepsPlace`, read by
/// the page card and by the transition alike.
public enum SpaceTransitionPlace {
	/// Whether a page alone in its page area leaves its place behind as it moves.
	public static let singlePageKeepsPlace: Bool = true

	/// Whether the page area's pages leave their place behind: a Split View's never do.
	public static func keepsPlace(isSplit: Bool) -> Bool {
		!isSplit && singlePageKeepsPlace
	}
}

