import CoreImage
import CoreImage.CIFilterBuiltins
import AppKit
import SwiftUI

/// A QR code's modules, read from Core Image's generator (DEV-1487). The quiet zone Core Image adds
/// is cropped: the matrix is the code alone, a module per cell.
public struct QRCodeMatrix: Equatable, Sendable {
	/// Modules per side.
	public let size: Int
	private let modules: [Bool]

	/// How much of the code can be lost and still read: high (30%) leaves room for an icon in the
	/// middle.
	public enum Correction: String, Sendable {
		case low = "L"
		case medium = "M"
		case quartile = "Q"
		case high = "H"
	}

	public init(size: Int, modules: [Bool]) {
		precondition(modules.count == size * size)
		self.size = size
		self.modules = modules
	}

	public init?(_ message: String, correction: Correction = .high) {
		let filter = CIFilter.qrCodeGenerator()
		filter.message = Data(message.utf8)
		filter.correctionLevel = correction.rawValue
		guard
			let output = filter.outputImage,
			let image = CIContext().createCGImage(output, from: output.extent)
		else { return nil }
		let (width, height) = (image.width, image.height)
		var pixels: [UInt8] = .init(repeating: 255, count: width * height)
		let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
			guard let context = CGContext(
				data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
				bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
			) else { return false }
			context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
			return true
		}
		guard drawn else { return nil }
		// The bitmap's first row is the image's top. Crop to the dark modules' bounds.
		let dark: (Int, Int) -> Bool = { x, y in pixels[y * width + x] < 128 }
		var lowest: (x: Int, y: Int) = (width, height)
		var highest: (x: Int, y: Int) = (-1, -1)
		for y in 0 ..< height {
			for x in 0 ..< width where dark(x, y) {
				lowest = (min(lowest.x, x), min(lowest.y, y))
				highest = (max(highest.x, x), max(highest.y, y))
			}
		}
		let size: Int = highest.x - lowest.x + 1
		guard size > 0, size == highest.y - lowest.y + 1 else { return nil }
		var modules: [Bool] = []
		modules.reserveCapacity(size * size)
		for y in 0 ..< size {
			for x in 0 ..< size {
				modules.append(dark(lowest.x + x, lowest.y + y))
			}
		}
		self.init(size: size, modules: modules)
	}

	public subscript(x: Int, y: Int) -> Bool {
		guard (0 ..< size).contains(x), (0 ..< size).contains(y) else { return false }
		return modules[y * size + x]
	}

	/// Whether a module belongs to one of the three finder patterns (7 by 7 in every QR code).
	public func isFinder(x: Int, y: Int) -> Bool {
		let near: Int = 7
		let far: Int = size - 7
		return (x < near && y < near) || (x >= far && y < near) || (x < near && y >= far)
	}
}

/// A QR code drawn as Max's Iris draws its mirror code (DEV-1487): each module rounds the corners
/// that touch no neighbour, the finder patterns are rounded squares, and the modules of the square
/// cut out of the middle for an icon are left out. Fills its square; the shape is the code's dark
/// parts.
public struct QRCodeShape: Shape {
	public var matrix: QRCodeMatrix

	/// The side, in modules, of the square left empty in the middle for the icon (0 for none). Odd,
	/// so it sits on the middle module with as many modules on each side.
	public var cutOut: Int

	/// Iris's preset: the finder's ring is 15% of its side and its centre 50%, each corner a quarter.
	public static let finderBorder: CGFloat = 0.15
	public static let finderCentre: CGFloat = 0.5
	public static let finderCorner: CGFloat = 0.25

	public init(matrix: QRCodeMatrix, cutOut: Int = 0) {
		self.matrix = matrix
		self.cutOut = cutOut
	}

	/// Whether a module is inside the square cut out of the middle.
	public func isCutOut(x: Int, y: Int) -> Bool {
		guard cutOut > 0 else { return false }
		let middle: Int = matrix.size / 2
		let reach: Int = cutOut / 2
		return abs(x - middle) <= reach && abs(y - middle) <= reach
	}

	public func path(in rect: CGRect) -> Path {
		let side: CGFloat = min(rect.width, rect.height)
		let origin: CGPoint = .init(x: rect.midX - side / 2, y: rect.midY - side / 2)
		let module: CGFloat = side / CGFloat(matrix.size)

		func cell(_ x: Int, _ y: Int) -> CGRect {
			CGRect(x: origin.x + CGFloat(x) * module, y: origin.y + CGFloat(y) * module, width: module, height: module)
		}
		func drawn(_ x: Int, _ y: Int) -> Bool {
			matrix[x, y] && !matrix.isFinder(x: x, y: y) && !isCutOut(x: x, y: y)
		}

		var path: Path = .init()
		let radius: CGFloat = module / 2
		for y in 0 ..< matrix.size {
			for x in 0 ..< matrix.size where drawn(x, y) {
				let (left, right, top, bottom) = (drawn(x - 1, y), drawn(x + 1, y), drawn(x, y - 1), drawn(x, y + 1))
				path.addRoundedRect(
					in: cell(x, y),
					cornerRadii: RectangleCornerRadii(
						topLeading: !top && !left ? radius : 0,
						bottomLeading: !bottom && !left ? radius : 0,
						bottomTrailing: !bottom && !right ? radius : 0,
						topTrailing: !top && !right ? radius : 0
					)
				)
			}
		}

		let finder: CGFloat = module * 7
		for corner in [CGPoint(x: 0, y: 0), CGPoint(x: side - finder, y: 0), CGPoint(x: 0, y: side - finder)] {
			let frame: CGRect = .init(x: origin.x + corner.x, y: origin.y + corner.y, width: finder, height: finder)
			let border: CGFloat = finder * Self.finderBorder
			let inner: CGRect = frame.insetBy(dx: border, dy: border)
			let centreSide: CGFloat = finder * Self.finderCentre
			let centre: CGRect = frame.insetBy(dx: (finder - centreSide) / 2, dy: (finder - centreSide) / 2)
			// The ring is the outer square less the inner one (even-odd), then the centre square.
			path.addRoundedRect(in: frame, cornerSize: .init(width: finder * Self.finderCorner, height: finder * Self.finderCorner))
			path.addRoundedRect(in: inner, cornerSize: .init(width: inner.width * Self.finderCorner, height: inner.width * Self.finderCorner))
			path.addRoundedRect(in: centre, cornerSize: .init(width: centreSide * Self.finderCorner, height: centreSide * Self.finderCorner))
		}
		return path
	}
}

/// How the QR card lays out, in modules, for a code `size` modules wide (DEV-1487).
public struct QRCodeCardMetrics: Equatable, Sendable {
	/// The light margin around the code, in modules: the code's quiet zone.
	public static let quietZone: Int = 2

	/// The icon's glyph as a part of the code's side (Max: as it was).
	public static let glyphFraction: CGFloat = 0.15

	/// The least room between the glyph and the nearest module, in modules.
	public static let glyphMargin: CGFloat = 0.75

	public let size: Int

	public init(size: Int) {
		self.size = size
	}

	/// Modules across the card, the quiet zone on both sides included.
	public var span: Int { size + 2 * Self.quietZone }

	/// The glyph's side, in modules.
	public var glyph: CGFloat { CGFloat(size) * Self.glyphFraction }

	/// The square cut out for the icon, in modules: the smallest odd side that holds the glyph and
	/// its margin, so it sits on the middle module evenly.
	public var cutOut: Int {
		let least: Int = Int((glyph + 2 * Self.glyphMargin).rounded(.up))
		return least.isMultiple(of: 2) ? least + 1 : least
	}

	/// The icon's tile, in modules: the cut-out less half a module of room on each side.
	public var tile: CGFloat { CGFloat(cutOut) - 1 }

	/// The card's corner, in modules: concentric with the finder patterns', which are a quarter of
	/// their 7 modules, around them by the quiet zone.
	public var cardCorner: CGFloat { 7 * QRCodeShape.finderCorner + CGFloat(Self.quietZone) }
}

/// Where a symbol's ink sits when SwiftUI draws it fitted in a square, so it can be centred by
/// what's drawn rather than by its bounds (a badge or a tail pulls a symbol's middle off its
/// image's). Measured once per symbol by drawing it as the card does.
@MainActor
public enum SymbolInk {
	/// The ink's centre less the square's, as parts of the square's side.
	public static func offset(_ symbol: String) -> CGVector {
		if let cached = cache[symbol] { return cached }
		let measured: CGVector = measure(symbol)
		cache[symbol] = measured
		return measured
	}

	/// The symbol as the card draws it: fitted in a square.
	public static func fitted(_ symbol: String) -> some View {
		Image(systemName: symbol)
			.resizable()
			.scaledToFit()
	}

	private static var cache: [String: CGVector] = [:]

	private static func measure(_ symbol: String) -> CGVector {
		let side: Int = 200
		let renderer: ImageRenderer = .init(content: fitted(symbol)
			.foregroundStyle(.black)
			.frame(width: CGFloat(side), height: CGFloat(side)))
		renderer.scale = 1
		guard let image = renderer.cgImage, image.width > 0, image.height > 0 else { return .zero }
		let (width, height) = (image.width, image.height)
		var pixels: [UInt8] = .init(repeating: 0, count: width * height * 4)
		let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
			guard let context = CGContext(
				data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
				space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			) else { return false }
			context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
			return true
		}
		guard drawn else { return .zero }
		var lowest: (x: Int, y: Int) = (width, height)
		var highest: (x: Int, y: Int) = (-1, -1)
		for y in 0 ..< height {
			for x in 0 ..< width where pixels[(y * width + x) * 4 + 3] > 24 {
				lowest = (min(lowest.x, x), min(lowest.y, y))
				highest = (max(highest.x, x), max(highest.y, y))
			}
		}
		guard highest.x >= 0 else { return .zero }
		// The bitmap's rows count from the top, as a view's do.
		let inkX: CGFloat = CGFloat(lowest.x + highest.x + 1) / 2
		let inkY: CGFloat = CGFloat(lowest.y + highest.y + 1) / 2
		return CGVector(dx: inkX / CGFloat(width) - 0.5, dy: inkY / CGFloat(height) - 0.5)
	}
}

/// How a QR card colours itself against the window (DEV-1487, DEV-1503, Max).
public enum QRCodeCardPalette: String, CaseIterable, Sendable {
	/// The card follows the theme (Max, 12 December 2026): dark modules on a white card in light
	/// mode, light modules on a near-black card in dark mode (an inverted code, which phone cameras
	/// read).
	case matchingTheme

	/// Never inverted: dark modules on a light grey card in light mode, on a near-white card in
	/// dark mode.
	case darkModules

	/// The modules' and the card's colours.
	public func colors(dark: Bool) -> (modules: Color, card: Color) {
		switch (self, dark) {
		case (.matchingTheme, false): (Color(white: 0.07), Color(white: 1))
		case (.matchingTheme, true): (Color(white: 0.94), Color(white: 0.06))
		case (.darkModules, false): (Color(white: 0.07), Color(white: 0.9))
		case (.darkModules, true): (Color(white: 0.11), Color(white: 0.96))
		}
	}
}

extension EnvironmentValues {
	/// How QR cards below colour themselves (DEV-1487, DEV-1503).
	@Entry public var qrCodeCardPalette: QRCodeCardPalette = .matchingTheme
}

/// A QR code on a filled card in the window's theme (DEV-1487, DEV-1503, Max), with no outline. The card
/// fills the width it's given, square, its corners concentric with the finder patterns', and a
/// symbol sits in the middle in a square cut from the module grid, centred by its ink.
public struct QRCodeCard: View {
	private let matrix: QRCodeMatrix
	private let symbol: String

	@Environment(\.colorScheme)
	private var colorScheme

	@Environment(\.qrCodeCardPalette)
	private var palette

	public init(_ matrix: QRCodeMatrix, symbol: String) {
		self.matrix = matrix
		self.symbol = symbol
	}

	public var body: some View {
		GeometryReader { proxy in
			let metrics: QRCodeCardMetrics = .init(size: matrix.size)
			let side: CGFloat = min(proxy.size.width, proxy.size.height)
			let module: CGFloat = side / CGFloat(metrics.span)
			let code: CGFloat = module * CGFloat(matrix.size)
			let colors = palette.colors(dark: colorScheme == .dark)
			let card: RoundedRectangle = .init(cornerRadius: metrics.cardCorner * module, style: .continuous)
			ZStack {
				// No outlines (Max): the filled card sets itself off, and the half module of room
				// around the cut-out frames the glyph.
				card.fill(colors.card)
				QRCodeShape(matrix: matrix, cutOut: metrics.cutOut)
					.fill(colors.modules, style: FillStyle(eoFill: true))
					.frame(width: code, height: code)
				glyph(side: metrics.glyph * module)
					.foregroundStyle(colors.modules)
			}
			.frame(width: side, height: side)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.aspectRatio(1, contentMode: .fit)
	}

	/// The symbol fitted in a `side` square and moved so its ink, not its bounds, is in the middle.
	private func glyph(side: CGFloat) -> some View {
		let ink: CGVector = SymbolInk.offset(symbol)
		return SymbolInk.fitted(symbol)
			.frame(width: side, height: side)
			.offset(x: -ink.dx * side, y: -ink.dy * side)
	}
}
