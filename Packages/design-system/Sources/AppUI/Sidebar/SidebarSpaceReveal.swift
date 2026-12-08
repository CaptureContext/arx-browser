import BrowserCore
import SwiftUI

/// The two spaces a pager's sidebar stands between, and how far it is toward the later one.
///
/// The window's background reads it to turn from one space's appearance to the other's as far
/// as the sidebar has gone (DEV-1310): it followed the selection, which changes
/// only once a slide lands, so a swipe moved the sidebar under one color and the other faded in
/// afterwards. At rest on a space, `lower` is that space and `upper` is nil.
///
/// The footer's space picker follows it too, through `emphasis(of:)`: each space's share of the
/// highlight is an object of its own, so a frame of a swipe reaches only the spaces whose share
/// changed, not the picker.
@MainActor
@Observable
public final class SidebarSpaceReveal {
	public private(set) var lower: UUID?
	public private(set) var upper: UUID?
	public private(set) var fraction: CGFloat

	/// Each space's share of the footer's highlight, kept for as long as the window is: a view
	/// holding one for a space that left and came back still follows it.
	@ObservationIgnored
	private var emphases: [UUID: SidebarSpaceEmphasis]

	/// The spaces the shares were last worked out among.
	@ObservationIgnored
	private var followed: [UUID]

	/// The spaces whose share isn't `.none`.
	@ObservationIgnored
	private var lit: [UUID]

	public init() {
		self.lower = nil
		self.upper = nil
		self.fraction = 0
		self.emphases = [:]
		self.followed = []
		self.lit = []
	}

	/// The spaces either side of `position`, a track's position among `spaces`.
	internal static func spaces(
		at position: CGFloat,
		among spaces: [UUID]
	) -> (lower: UUID?, upper: UUID?, fraction: CGFloat) {
		guard !spaces.isEmpty else { return (nil, nil, 0) }
		let last: CGFloat = CGFloat(spaces.count - 1)
		let position: CGFloat = min(max(position, 0), last)
		let lower: Int = Int(position.rounded(.down))
		let fraction: CGFloat = position - CGFloat(lower)
		guard fraction > 0, spaces.indices.contains(lower + 1) else { return (spaces[lower], nil, 0) }
		return (spaces[lower], spaces[lower + 1], fraction)
	}

	internal func show(
		position: CGFloat,
		among spaces: [UUID]
	) {
		let shown = Self.spaces(at: position, among: spaces)
		if lower != shown.lower { lower = shown.lower }
		if upper != shown.upper { upper = shown.upper }
		if fraction != shown.fraction { fraction = shown.fraction }
		showEmphasis(position: position, among: spaces)
	}

	/// A space's share of the footer's highlight. Its level is nil until the sidebar has shown
	/// where it stands among spaces that include this one.
	internal func emphasis(of space: UUID) -> SidebarSpaceEmphasis {
		if let emphasis = emphases[space] { return emphasis }
		let emphasis: SidebarSpaceEmphasis = .init()
		emphases[space] = emphasis
		return emphasis
	}

	/// The shares of the spaces around `position` among `count` spaces, by index: the two it
	/// stands between and the two on either side of them, which a dot's nudge reaches. Every
	/// other space's is `.none`.
	///
	/// A position past either end counts as the end, so the first and last spaces keep the whole
	/// highlight while the sidebar gives past them.
	internal static func levels(
		at position: CGFloat,
		count: Int
	) -> [(index: Int, level: SidebarSpaceEmphasis.Level)] {
		guard count > 0 else { return [] }
		let position: CGFloat = min(max(position, 0), CGFloat(count - 1))
		let lower: Int = Int(position.rounded(.down))
		let fraction: CGFloat = position - CGFloat(lower)
		let reach: Int = SidebarSpacePickerLayout.nudgeReach
		return (max(lower - reach, 0)...min(lower + 1 + reach, count - 1)).map { index in
			let lowerShare: CGFloat = 1 - fraction
			let weight: CGFloat = index == lower ? lowerShare : index == lower + 1 ? fraction : 0

			// Each of the two is an icon as far as its share goes, and pushes the dots near it
			// that far.
			let push: CGFloat =
				lowerShare * SidebarSpacePickerLayout.nudgeShare(index - lower)
				+ fraction * SidebarSpacePickerLayout.nudgeShare(index - lower - 1)
			return (index, .init(weight: weight, push: push))
		}
	}

	private func showEmphasis(
		position: CGFloat,
		among spaces: [UUID]
	) {
		let levels = Self.levels(at: position, count: spaces.count)
		guard spaces == followed else {
			// The spaces changed: every one of them gets its share, and one that's gone has none.
			for space in followed where !spaces.contains(space) { emphases[space]?.show(nil) }
			followed = spaces
			for space in spaces { emphasis(of: space).show(Optional.some(.none)) }
			for (index, level) in levels { emphases[spaces[index]]?.show(level) }
			lit = levels.map { spaces[$0.index] }
			return
		}

		let next: [UUID] = levels.map { spaces[$0.index] }
		for space in lit where !next.contains(space) { emphases[space]?.show(Optional.some(.none)) }
		for (index, level) in levels { emphases[spaces[index]]?.show(level) }
		lit = next
	}
}

/// One space's share of the footer's highlight while the sidebar stands where it does: all of
/// it at rest on the space, none away from it, and part of it while a swipe has the sidebar
/// between this space and its neighbour.
///
/// Only the small view that draws a space's icon or dot reads it, so a frame of a swipe runs
/// that view for the spaces whose share changed and nothing above them.
@MainActor
@Observable
internal final class SidebarSpaceEmphasis {
	internal struct Level: Equatable, Sendable {
		/// How much of the highlight the space has, from 0 to 1.
		internal var weight: CGFloat

		/// How far the space is drawn aside to clear its neighbours' icons, in units of the
		/// picker's room for a nudge (`SidebarSpacePickerLayout.nudgeRoom`): negative toward
		/// the leading edge.
		internal var push: CGFloat

		internal init(
			weight: CGFloat,
			push: CGFloat
		) {
			self.weight = weight
			self.push = push
		}

		/// A space away from where the sidebar stands.
		internal static let none: Level = .init(weight: 0, push: 0)
	}

	/// `Level.weight`, or nil while the sidebar doesn't say, as for a space it doesn't hold: its
	/// button then draws the selection alone.
	internal private(set) var weight: CGFloat?

	/// `Level.push`, apart from the weight: only a space among dots reads it, so among icons a
	/// frame of a swipe reaches the two spaces the sidebar stands between and no other.
	internal private(set) var push: CGFloat

	internal init() {
		self.weight = nil
		self.push = 0
	}

	internal var level: Level? {
		weight.map { .init(weight: $0, push: push) }
	}

	fileprivate func show(_ level: Level?) {
		if weight != level?.weight { weight = level?.weight }
		let push: CGFloat = level?.push ?? 0
		if self.push != push { self.push = push }
	}
}

/// What a space's button in the footer follows a swipe with, set by the picker on each item.
internal struct SidebarSpaceFollow: Equatable {
	internal let emphasis: SidebarSpaceEmphasis

	/// How far a whole nudge moves a dot (`SidebarSpacePickerLayout.nudgeRoom`).
	internal let room: CGFloat

	/// Whether the space turns from a dot into its icon as far as its share goes: among dots
	/// with nothing hovered, while the sidebar is between two spaces. Otherwise the picker's
	/// layout says which it is, and only how strongly it's drawn follows.
	internal let morphs: Bool

	/// A swipe or a slide morphs the spaces it passes between, and the dots beside them make room;
	/// at rest every space is a dot again, evenly spaced (DEV-1478). A hover's icon is the layout's.
	internal static func morphs(
		isDotted: Bool,
		isHovering: Bool,
		isBetweenSpaces: Bool
	) -> Bool {
		isDotted && !isHovering && isBetweenSpaces
	}

	internal init(
		emphasis: SidebarSpaceEmphasis,
		room: CGFloat,
		morphs: Bool
	) {
		self.emphasis = emphasis
		self.room = room
		self.morphs = morphs
	}

	internal nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.emphasis === rhs.emphasis && lhs.room == rhs.room && lhs.morphs == rhs.morphs
	}
}

/// How a space's button draws its icon or dot.
internal struct SidebarSpaceGlyphLook: Equatable, Sendable {
	/// From the dot, 0, to the icon, 1.
	internal var icon: CGFloat

	/// From a space that isn't selected, 0, to the selected one, 1.
	internal var emphasis: CGFloat

	/// How far it's drawn from its cell's center.
	internal var offset: CGFloat

	internal init(
		icon: CGFloat,
		emphasis: CGFloat,
		offset: CGFloat
	) {
		self.icon = icon
		self.emphasis = emphasis
		self.offset = offset
	}

	/// - Parameters:
	///   - isSelected: Whether the window's state has the space selected.
	///   - isCollapsed: Whether the picker's layout shows the space as a dot.
	///   - nudge: The layout's nudge for the space.
	///   - weight: The space's share of the highlight where the sidebar stands; nil draws the
	///     state alone.
	///   - morphs: Whether the space turns between dot and icon with its share; otherwise the
	///     layout says which it is and where.
	///   - push: The space's push where the sidebar stands, for a space that morphs.
	///   - room: How far a whole nudge moves a dot.
	internal init(
		isSelected: Bool,
		isCollapsed: Bool,
		nudge: CGFloat,
		weight: CGFloat?,
		morphs: Bool,
		push: CGFloat,
		room: CGFloat
	) {
		guard let weight else {
			self.init(icon: isCollapsed ? 0 : 1, emphasis: isSelected ? 1 : 0, offset: nudge)
			return
		}
		guard morphs else {
			self.init(icon: isCollapsed ? 0 : 1, emphasis: weight, offset: nudge)
			return
		}
		self.init(icon: weight, emphasis: weight, offset: push * room)
	}
}

/// What the window's background needs to follow a swipe between spaces: where the sidebar
/// stands, and each space's appearance.
public struct BrowserChromeReveal: Equatable {
	internal let reveal: SidebarSpaceReveal
	internal let appearance: @MainActor (UUID) -> AppearanceOverride?

	/// - Parameters:
	///   - appearance: A space's appearance over its profile's, as the window applies
	///     the selected space's; nil for a space that's gone.
	public init(
		reveal: SidebarSpaceReveal,
		appearance: @escaping @MainActor (UUID) -> AppearanceOverride?
	) {
		self.reveal = reveal
		self.appearance = appearance
	}

	/// The same sidebar's: the window hands a new closure on every pass.
	public nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.reveal === rhs.reveal
	}
}

/// The app-wide appearance a profile's or space's override was applied over, so another space's
/// can be worked out from inside the selected one's.
internal struct BrowserChromeInherited: Equatable {
	internal var appearance: ChromeAppearance
	internal var colorScheme: ColorScheme

	internal init(
		appearance: ChromeAppearance,
		colorScheme: ColorScheme
	) {
		self.appearance = appearance
		self.colorScheme = colorScheme
	}

	/// What `override` looks like over it.
	internal func look(of override: AppearanceOverride) -> (appearance: ChromeAppearance, colorScheme: ColorScheme) {
		let scheme: ColorScheme = switch override.theme {
		case .light: .light
		case .dark: .dark
		case nil: colorScheme
		}
		return (override.applied(to: appearance), scheme)
	}
}

extension EnvironmentValues {
	/// Set on a window's background for it to follow a swipe between spaces (DEV-1310).
	@Entry
	public var browserChromeReveal: BrowserChromeReveal? = nil

	/// Set by the pager on its footer, for the space picker there to follow a swipe between
	/// spaces as the window's background does.
	@Entry
	internal var sidebarSpaceReveal: SidebarSpaceReveal? = nil

	/// Set by the space picker on each of its items while the item follows the sidebar.
	@Entry
	internal var sidebarSpaceFollow: SidebarSpaceFollow? = nil

	/// Set by `appearanceOverride(_:transitionKey:siteColor:)` for what it wraps.
	@Entry
	internal var browserChromeInherited: BrowserChromeInherited? = nil
}

/// Gives one of the pager's pages its own space's appearance while another space is selected,
/// so a space sliding in already has its own light or dark text over the background turning
/// toward it. The selected space's page keeps the window's, which is the same.
///
/// It sets values rather than choosing between two views, so becoming the selected page
/// rebuilds nothing.
extension View {
	/// Draws the content in another space's appearance, worked out over the one the window's
	/// selected space was applied over, as the sidebar's other spaces' pages are: a space
	/// transition's card for the space coming in (DEV-1433). Nil leaves the window's.
	public func spaceAppearance(_ override: AppearanceOverride?) -> some View {
		modifier(SidebarPageAppearance(override: override))
	}
}

internal struct SidebarPageAppearance: ViewModifier {
	private let override: AppearanceOverride?

	@Environment(\.browserChromeInherited)
	private var inherited

	internal init(override: AppearanceOverride?) {
		self.override = override
	}

	internal func body(content: Content) -> some View {
		let look = override.flatMap { override in inherited.map { $0.look(of: override) } }
		content
			.transformEnvironment(\.browserChromeTint) { if let look { $0 = look.appearance.tint } }
			.transformEnvironment(\.browserFilmGrain) { if let look { $0 = .init(look.appearance.grain) } }
			.transformEnvironment(\.browserChromeGradient) { if let look { $0 = look.appearance.gradient } }
			.transformEnvironment(\.browserChromeAccent) { if let look { $0 = look.appearance.accent } }
			.transformEnvironment(\.browserChromeMatchesSite) { if let look { $0 = look.appearance.matchesSite } }
			.transformEnvironment(\.browserChromeSiteColor) { if look != nil { $0 = nil } }
			.transformEnvironment(\.colorScheme) { if let look { $0 = look.colorScheme } }
	}
}
