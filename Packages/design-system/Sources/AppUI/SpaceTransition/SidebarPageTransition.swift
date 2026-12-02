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

/// A window's page area moving between spaces (DEV-1433), for the page card and what's drawn over
/// the window that belongs to a page.
///
/// The pages' own views move by their layers' transforms, which the render server draws, inside
/// the page card, which stays where it is with its stroke and its rounded clip. While `isMoving`
/// the card shows the empty state's ground, see-through, and `PageAreaDarkness` darkens it more,
/// as far as `darkness` says, fading as the page coming in arrives; what a page view doesn't draw
/// itself (an empty page, a chat, reading mode) hides (`hiddenWhilePageAreaMoves()`), as the
/// transition draws it moving. A Peek follows the page area it's over, `outgoing`, each frame
/// (`followsPageAreaMotion()`), as it follows a pinch. Nothing reads `outgoing` or the darkness on a
/// frame but the Peek's modifier and the darkness's own layers.
@MainActor
@Observable
public final class BrowserPageAreaMotion {
	public var isMoving: Bool

	/// Where the page area leaving is drawn: read only by what follows it.
	public var outgoing: SpaceTransitionCard

	/// The page card's centre, from the window content's top-left, which the page area scales about.
	public var centre: CGPoint

	/// The darkness layers over the page cards' ground, which the transition sets a frame at a
	/// time, outside SwiftUI.
	@ObservationIgnored
	private let darknessLayers: NSHashTable<CALayer> = .weakObjects()

	public init() {
		self.isMoving = false
		self.outgoing = .resting
		self.centre = .zero
	}

	internal func register(darkness layer: CALayer) {
		darknessLayers.add(layer)
	}

	private static let darknessKey: String = "spaceTransitionDarkness"

	/// Sets how dark the page cards' ground is, with implicit animations off.
	public func showDarkness(_ amount: CGFloat) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for layer in darknessLayers.allObjects {
			layer.removeAnimation(forKey: Self.darknessKey)
			layer.opacity = Float(amount)
		}
		CATransaction.commit()
	}

	/// Hands the darkness of a landing to the render server: `amounts` over `duration`, holding the
	/// last.
	public func playDarkness(
		_ amounts: [CGFloat],
		duration: TimeInterval
	) {
		guard let last = amounts.last else { return }
		let animation = CAKeyframeAnimation(keyPath: "opacity")
		animation.values = amounts.map { Float($0) }
		animation.calculationMode = .linear
		animation.duration = duration
		animation.fillMode = .both
		animation.isRemovedOnCompletion = false
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for layer in darknessLayers.allObjects {
			layer.opacity = Float(last)
			layer.add(animation, forKey: Self.darknessKey)
		}
		CATransaction.commit()
	}
}

extension View {
	/// Hides what a page view doesn't draw itself while the page area moves between spaces
	/// (DEV-1433): the transition draws it moving.
	public func hiddenWhilePageAreaMoves() -> some View {
		modifier(PageAreaMotionHiding())
	}

	/// Moves with the page area the window showed while it moves between spaces (DEV-1433), as a
	/// Peek over its tab does. Only this reads the motion, so a frame renders nothing else.
	public func followsPageAreaMotion() -> some View {
		modifier(PageAreaMotionFollowing())
	}
}

private struct PageAreaMotionHiding: ViewModifier {
	@Environment(\.browserPageAreaMotion)
	private var motion

	func body(content: Content) -> some View {
		content.opacity(motion?.isMoving == true ? 0 : 1)
	}
}

/// The extra darkness over a page card's ground while the page area moves between spaces
/// (DEV-1433): a layer of its own, which the transition darkens and lightens a frame at a time
/// (`BrowserPageAreaMotion.showDarkness(_:)`), so no frame renders SwiftUI. Place it over the
/// card's ground, under the page.
public struct PageAreaDarkness: NSViewRepresentable {
	@Environment(\.browserPageAreaMotion)
	private var motion

	public init() {}

	public func makeNSView(context: Context) -> NSView {
		let view = PageAreaDarknessView()
		motion?.register(darkness: view.darkness)
		return view
	}

	public func updateNSView(
		_ view: NSView,
		context: Context
	) {
		guard let view = view as? PageAreaDarknessView else { return }
		motion?.register(darkness: view.darkness)
	}
}

private final class PageAreaDarknessView: NSView {
	let darkness: CALayer

	override init(frame: NSRect) {
		self.darkness = .init()
		super.init(frame: frame)
		layer = darkness
		wantsLayer = true
		darkness.backgroundColor = .black
		darkness.opacity = 0
		setAccessibilityElement(false)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct PageAreaMotionFollowing: ViewModifier {
	@Environment(\.browserPageAreaMotion)
	private var motion

	func body(content: Content) -> some View {
		// Kept where the landing left it until the transition ends: by then a Peek of the space
		// left is parked with it, and doesn't come back over the page coming in.
		let card: SpaceTransitionCard = motion?.outgoing ?? .resting
		let centre: CGPoint = motion?.centre ?? .zero

		// About the page card's centre: scaled about the top-left corner, then moved so the centre
		// stays, plus the card's own move.
		content
			.scaleEffect(card.scale, anchor: .topLeading)
			.offset(
				x: centre.x * (1 - card.scale) + card.translation,
				y: centre.y * (1 - card.scale)
			)
	}
}

extension EnvironmentValues {
	/// How a window's page area moves when its space changes, from Settings (DEV-1433).
	@Entry
	public var spaceTransitionStyle: SpaceTransitionStyle = .instant

	/// Set by the window's Peek host, and kept by its space transition (DEV-1433).
	@Entry
	public var browserPageAreaMotion: BrowserPageAreaMotion? = nil
}
