import BrowserCore
import SwiftUI

/// What a space's card on the Library's Spaces page draws behind its rows (DEV-1411): the
/// space's chrome as its docked sidebar has it. The color is as solid as `TranslucentChrome`
/// makes the tint's intensity, and under it the app-wide window material shows wherever the color
/// isn't solid, so a space at intensity 0 is the material alone.
internal struct SpaceCardBackground: Equatable, Sendable {
	/// How solid the space's color is, `0 ... 1`.
	internal let colorOpacity: Double

	/// Which of the two window materials is under the color: the dark one or the light one.
	internal let isDark: Bool

	/// The card's hairline over a solid color, and over the material, where the card and the
	/// window around it can be the same blur and only the line tells them apart.
	internal static let edgeOpacity: Double = 0.18
	internal static let seeThroughEdgeOpacity: Double = 0.3

	/// How solid a lifted card's color and rows are while it's dragged to another place.
	internal static let liftedOpacity: Double = 0.72

	/// - Parameters:
	///   - intensity: The space's tint intensity, after its profile's and the app's.
	///   - isDark: Whether the card is drawn in dark appearance.
	///   - isTranslucent: Whether the window's chrome is see-through at all: `TranslucentChrome`'s
	///     feature flag, as the browser window passes it to its own chrome.
	///   - isPrivate: A private window's rule: its color never drops under
	///     `TranslucentChrome.privateMinimumOpacity`.
	internal init(
		intensity: Double,
		isDark: Bool,
		isTranslucent: Bool,
		isFullScreen: Bool,
		reduceTransparency: Bool,
		increaseContrast: Bool,
		isPrivate: Bool
	) {
		self.colorOpacity = TranslucentChrome.opacity(
			intensity: intensity,
			isEnabled: isTranslucent && !isFullScreen,
			reduceTransparency: reduceTransparency,
			increaseContrast: increaseContrast,
			minimum: isPrivate ? TranslucentChrome.privateMinimumOpacity : TranslucentChrome.minimumOpacity
		)
		self.isDark = isDark
	}

	/// Whether anything of the window material shows through the color. A solid card draws none.
	internal var showsMaterial: Bool { colorOpacity < 1 }

	internal var edgeOpacity: Double {
		showsMaterial ? Self.seeThroughEdgeOpacity : Self.edgeOpacity
	}
}

/// Where the cards that share one window material stand along the row: the leading edge of each,
/// in the spaces' own order, so a card sliding aside for a dragged one takes its part of the
/// material along.
internal struct SpaceCardOrigins: VectorArithmetic, Sendable {
	internal var values: [CGFloat]

	internal init(values: [CGFloat]) {
		self.values = values
	}

	/// The cards of `ids`, in that order, at the places `displayed` gives them.
	internal init(
		of ids: [UUID],
		displayed: [UUID],
		columnWidth: CGFloat,
		spacing: CGFloat
	) {
		let slots: [UUID: Int] = Dictionary(
			displayed.enumerated().map { ($0.element, $0.offset) },
			uniquingKeysWith: { first, _ in first }
		)
		self.init(values: ids.compactMap { id in
			slots[id].map { CGFloat($0) * (columnWidth + spacing) }
		})
	}

	internal static var zero: Self { .init(values: []) }

	internal var magnitudeSquared: Double {
		values.reduce(0) { $0 + Double($1 * $1) }
	}

	internal mutating func scale(by rhs: Double) {
		values = values.map { $0 * CGFloat(rhs) }
	}

	internal static func + (
		lhs: Self,
		rhs: Self
	) -> Self {
		combine(lhs, rhs, +)
	}

	internal static func - (
		lhs: Self,
		rhs: Self
	) -> Self {
		combine(lhs, rhs, -)
	}

	/// Cards that came or went since the other value was taken stand where they are: only the
	/// same set of cards moves between two rows.
	private static func combine(
		_ lhs: Self,
		_ rhs: Self,
		_ operation: (CGFloat, CGFloat) -> CGFloat
	) -> Self {
		if lhs.values.isEmpty { return .init(values: rhs.values.map { operation(0, $0) }) }
		if rhs.values.isEmpty { return lhs }
		guard lhs.values.count == rhs.values.count else { return lhs }
		return .init(values: zip(lhs.values, rhs.values).map(operation))
	}
}

/// The outline of several cards at once, which clips the one material they share.
internal struct SpaceCardsShape: Shape {
	internal var origins: SpaceCardOrigins
	internal let columnWidth: CGFloat
	internal let cornerRadius: CGFloat

	internal init(
		origins: SpaceCardOrigins,
		columnWidth: CGFloat,
		cornerRadius: CGFloat
	) {
		self.origins = origins
		self.columnWidth = columnWidth
		self.cornerRadius = cornerRadius
	}

	internal var animatableData: SpaceCardOrigins {
		get { origins }
		set { origins = newValue }
	}

	internal func path(in rect: CGRect) -> Path {
		var path = Path()
		for origin in origins.values {
			path.addRoundedRect(
				in: .init(x: rect.minX + origin, y: rect.minY, width: columnWidth, height: rect.height),
				cornerSize: .init(width: cornerRadius, height: cornerRadius),
				style: .continuous
			)
		}
		return path
	}
}

/// The shadow a lifted see-through card casts: its outline's, with the inside cut out, since the
/// card itself has nothing solid to cast one and nothing dark may show through its material.
internal struct SpaceCardLiftShadow: View {
	private let cornerRadius: CGFloat

	private static let radius: CGFloat = 16
	private static let offset: CGFloat = 6

	internal init(cornerRadius: CGFloat) {
		self.cornerRadius = cornerRadius
	}

	internal var body: some View {
		let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
		let reach: CGFloat = Self.radius * 2 + Self.offset
		shape
			.fill(.black)
			.shadow(color: .black.opacity(0.25), radius: Self.radius, y: Self.offset)
			.mask {
				Rectangle()
					.padding(-reach)
					.overlay { shape.blendMode(.destinationOut) }
					.compositingGroup()
			}
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}
