import Foundation

/// A size and pixel density a page renders at with no window, chosen by an agent (DEV-866).
///
/// A page with a viewport lays out at `width` × `height` CSS pixels and draws `scale` physical
/// pixels per CSS pixel, whatever screen the Mac has, for example 390 × 844 at 3× for a phone. It
/// works in the normal app and in `--headless` runs, for Chromium and WebKit pages. A page shown in
/// a window takes the window's size instead, so showing a page ends its viewport.
public struct PageViewport: Codable, Equatable, Hashable, Sendable {
	/// CSS pixels.
	public var width: Int

	/// CSS pixels.
	public var height: Int

	/// Physical pixels per CSS pixel.
	public var scale: Double

	/// Lays the page out as a phone would: the meta viewport tag applies and touch is reported.
	public var mobile: Bool

	public var visibility: Visibility

	public init(
		width: Int,
		height: Int,
		scale: Double = 1,
		mobile: Bool = false,
		visibility: Visibility = .hidden
	) {
		self.width = width
		self.height = height
		self.scale = scale
		self.mobile = mobile
		self.visibility = visibility
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.width = try container.decode(Int.self, forKey: .width)
		self.height = try container.decode(Int.self, forKey: .height)
		self.scale = try container.decodeIfPresent(Double.self, forKey: .scale) ?? 1
		self.mobile = try container.decodeIfPresent(Bool.self, forKey: .mobile) ?? false
		self.visibility = try container.decodeIfPresent(Visibility.self, forKey: .visibility) ?? .hidden
	}

	public enum Visibility: String, Codable, CaseIterable, Hashable, Sendable {
		/// The page counts as a background tab: the engine throttles timers and
		/// `requestAnimationFrame`, and draws only when something asks for a frame.
		case hidden

		/// The page counts as a foreground tab: animations and timers run as on screen.
		case visible
	}

	/// Sides from 100 to 3840 CSS pixels.
	public static let sides: ClosedRange<Int> = 100...3_840

	/// From 0.5× to 4×.
	public static let scales: ClosedRange<Double> = 0.5...4

	/// The largest side in physical pixels, the largest texture Apple GPUs take.
	public static let maximumPhysicalSide: Int = 16_384

	/// Viewports alive at once in one profile, so their memory stays bounded.
	public static let maximumPerProfile: Int = 8

	public var physicalWidth: Int { Int((Double(width) * scale).rounded(.up)) }
	public var physicalHeight: Int { Int((Double(height) * scale).rounded(.up)) }

	public func validate() throws(PageViewportFailure) {
		guard
			Self.sides.contains(width),
			Self.sides.contains(height),
			scale.isFinite,
			Self.scales.contains(scale),
			physicalWidth <= Self.maximumPhysicalSide,
			physicalHeight <= Self.maximumPhysicalSide
		else { throw .invalidViewport }
	}
}

/// What a page's viewport is now, as the engine applied it.
public struct PageViewportState: Codable, Equatable, Sendable {
	public var viewport: PageViewport

	/// How input reaches the page: `.native` events from the engine, or `.script` events that
	/// Arx's page script dispatches, as on a WebKit page with no window.
	public var input: Input

	public init(
		viewport: PageViewport,
		input: Input
	) {
		self.viewport = viewport
		self.input = input
	}

	public enum Input: String, Codable, Sendable {
		case native
		case script
	}
}

public enum PageViewportFailure: Error, Equatable, Sendable {
	/// A side, the scale or the physical size is out of range.
	case invalidViewport

	/// The page is shown in a window, which decides its size.
	case pageIsShown

	/// The profile already has `PageViewport.maximumPerProfile` viewports.
	case limitReached

	/// DevTools is open on the page and emulates its own device.
	case devToolsOpen

	/// The page isn't loaded, or closed.
	case notLoaded

	/// The engine can't render pages at a size of their own (an engine built before DEV-866).
	case unavailable
}
