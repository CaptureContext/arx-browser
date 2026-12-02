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

/// Whether a window's page area is moving between spaces (DEV-1433), for what's drawn over the
/// window that belongs to a page: a Peek, which the moving page area draws with its tab, hides
/// meanwhile, so it doesn't stand still over the page it belongs to.
@MainActor
@Observable
public final class BrowserPageAreaMotion {
	public var isMoving: Bool

	public init() {
		self.isMoving = false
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
