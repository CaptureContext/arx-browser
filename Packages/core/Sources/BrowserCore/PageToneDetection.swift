import Foundation

/// How a page draws itself, as Arx measured it (DEV-1562): mostly dark or mostly light.
public enum DrawnTone: String, Sendable {
	case dark
	case light
}

/// One measurement of a page's ground (DEV-1562): the shares of its area that are drawn dark and
/// drawn light, by the page's own styles, each from 0 to 1. Mid tones and pictures are in neither.
public struct DrawnToneReading: Equatable, Sendable {
	public var dark: Double
	public var light: Double

	public init(
		dark: Double,
		light: Double
	) {
		self.dark = dark
		self.light = light
	}
}

/// Settles a page's drawn tone from its readings (DEV-1562). A page is dark, or light, once
/// that share of its ground reaches ``settles``, and stays so until the other share does. A
/// reading in between changes nothing, so a page with mixed panels, or one caught halfway
/// through a late theme, never flips back and forth.
public struct DrawnToneTracker: Equatable, Sendable {
	/// The share of a page's ground that settles its tone.
	public static let settles: Double = 0.6

	public private(set) var tone: DrawnTone?

	public init(tone: DrawnTone? = nil) {
		self.tone = tone
	}

	/// Takes a reading, and returns whether the tone changed.
	@discardableResult
	public mutating func read(_ reading: DrawnToneReading) -> Bool {
		let read: DrawnTone? =
			if reading.dark >= Self.settles, reading.dark >= reading.light {
				.dark
			} else if reading.light >= Self.settles {
				.light
			} else {
				nil
			}
		guard let read, read != tone else { return false }

		tone = read
		return true
	}
}

/// What an engine does to a page for its tone and how the page draws itself (DEV-1562).
public enum PageTreatment: String, Sendable {
	/// Nothing: the site's own theme for Arx's appearance, as it draws it.
	case original

	/// The site's dark theme is asked for, and what stays light is darkened.
	case darken

	/// The site's dark theme was asked for and the page was measured light with it, so it is
	/// darkened whatever dark styles it has. Until then an engine may take a few dark rules
	/// for a dark theme and leave the page alone (Gmail has two, and draws light).
	case darkenDrawnLight

	/// The site's dark theme is asked for and the page is left as it draws itself: it is
	/// already dark.
	case keepDark

	/// The site's light theme is asked for, and what stays dark is lightened.
	case lighten

	/// The site's light theme is asked for and the page is left as it draws itself: it is
	/// already light.
	case keepLight
}

extension PageTone {
	/// The treatment for a page drawn `drawn`, nil while nobody has measured it.
	///
	/// An unmeasured page is darkened under Dark, so a light site never flashes white before
	/// its first reading, and left alone under Light, where most sites need nothing. Once a dark
	/// page is kept, or a light one, it still gets the theme it was measured with, so its tone
	/// doesn't change under the measurement. A page measured light under Dark is darkened for
	/// certain: its dark theme is still asked for, so a theme that arrives late is measured dark
	/// and kept.
	public func treatment(drawn: DrawnTone?) -> PageTreatment {
		switch (self, drawn) {
		case (.original, _): .original
		case (.dark, .dark): .keepDark
		case (.dark, .light): .darkenDrawnLight
		case (.dark, nil): .darken
		case (.light, .dark): .lighten
		case (.light, _): .keepLight
		}
	}
}
