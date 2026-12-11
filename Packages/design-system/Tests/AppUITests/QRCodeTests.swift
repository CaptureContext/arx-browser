import AppKit
import AppUI
import CoreImage
import SwiftUI
import Testing

/// The passkey sheet's QR code (DEV-1487): drawn rounded, with an icon in the middle, and still read
/// back as the same payload by a QR reader.
@MainActor
internal struct QRCodeTests {
	/// Shaped as Chromium's hybrid payloads are: "FIDO:/" and a long run of digits.
	private static let payload: String = "FIDO:/" + String(repeating: "0123456789", count: 13)

	@Test
	internal func theMatrixIsTheCodeAloneSquare() throws {
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		// A QR code's side is 17 + 4 × its version: no quiet zone left around it.
		#expect((matrix.size - 17) % 4 == 0)
		// The finder pattern's corners are dark, and its separator light.
		#expect(matrix[0, 0] && matrix[6, 0] && matrix[0, 6] && matrix[6, 6])
		#expect(!matrix[7, 0] && !matrix[0, 7])
		#expect(matrix[matrix.size - 1, 0] && matrix[0, matrix.size - 1])
	}

	/// Core Image's reader takes every palette in both themes, the inverted code (light modules on a
	/// dark card, the dark theme's default) included.
	@Test(arguments: [ColorScheme.light, .dark], QRCodeCardPalette.allCases)
	internal func theRoundedCodeReadsBackInEitherTheme(scheme: ColorScheme, palette: QRCodeCardPalette) throws {
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		let view = QRCodeCard(matrix, symbol: "person.badge.key.fill")
			.frame(width: 320, height: 320)
			.environment(\.colorScheme, scheme)
			.environment(\.qrCodeCardPalette, palette)
		#expect(try Self.decode(view) == [Self.payload])
	}

	/// Max (DEV-1503): by default the card follows the theme, white with dark modules in light mode
	/// and near-black with light modules in dark mode.
	@Test(arguments: [ColorScheme.light, .dark])
	internal func theCardFollowsTheTheme(scheme: ColorScheme) throws {
		let side: CGFloat = 320
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		let view = QRCodeCard(matrix, symbol: "person.badge.key.fill")
			.frame(width: side, height: side)
			.environment(\.colorScheme, scheme)
		let renderer: ImageRenderer = .init(content: view)
		renderer.scale = 1
		let image: CGImage = try #require(renderer.cgImage)
		// The quiet zone by the top edge's middle is the card; the middle of the finder pattern's top edge a module.
		let metrics: QRCodeCardMetrics = .init(size: matrix.size)
		let module: CGFloat = side / CGFloat(metrics.span)
		let quiet: CGFloat = CGFloat(QRCodeCardMetrics.quietZone) * module
		let card: Int = try #require(Self.luminance(image, at: CGPoint(x: side / 2, y: quiet / 2)))
		let finder: Int = try #require(Self.luminance(image, at: CGPoint(x: quiet + 3.5 * module, y: quiet + module / 2)))
		if scheme == .light {
			#expect(card >= 250, "a white card in light mode, got \(card)")
			#expect(finder <= 40, "dark modules in light mode, got \(finder)")
		} else {
			#expect(card <= 40, "a dark card in dark mode, got \(card)")
			#expect(finder >= 220, "light modules in dark mode, got \(finder)")
		}
	}

	/// The red channel of an image's pixel at a point, at 1x.
	private static func luminance(_ image: CGImage, at point: CGPoint) -> Int? {
		let (width, height) = (image.width, image.height)
		var pixels: [UInt8] = .init(repeating: 0, count: width * height * 4)
		guard let context = CGContext(
			data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else { return nil }
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		let (x, y) = (Int(point.x), Int(point.y))
		guard (0 ..< width).contains(x), (0 ..< height).contains(y) else { return nil }
		return Int(pixels[(y * width + x) * 4])
	}

	/// The icon's square sits on the middle module with as many modules on each side, its glyph as
	/// large as before, and the card's corner is the finder patterns' around them by the quiet zone.
	@Test
	internal func theCutOutIsCentredAndTheCornersConcentric() throws {
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		let metrics: QRCodeCardMetrics = .init(size: matrix.size)
		#expect(!metrics.cutOut.isMultiple(of: 2))
		#expect(CGFloat(metrics.cutOut) >= metrics.glyph + 2 * QRCodeCardMetrics.glyphMargin)
		#expect(CGFloat(metrics.cutOut - 2) < metrics.glyph + 2 * QRCodeCardMetrics.glyphMargin)
		let shape: QRCodeShape = .init(matrix: matrix, cutOut: metrics.cutOut)
		let reach: Int = metrics.cutOut / 2
		let middle: Int = matrix.size / 2
		#expect(shape.isCutOut(x: middle - reach, y: middle + reach))
		#expect(!shape.isCutOut(x: middle - reach - 1, y: middle))
		#expect(!shape.isCutOut(x: middle + reach + 1, y: middle))
		// 7 modules × a quarter, plus the quiet zone.
		#expect(metrics.cardCorner == 1.75 + CGFloat(QRCodeCardMetrics.quietZone))
	}

	/// Max: the glyph sat off the middle. Its ink, not its image, is centred on the card's middle.
	@Test(arguments: ["person.badge.key.fill", "key.fill", "laptopcomputer.and.iphone"])
	internal func theGlyphsInkIsInTheMiddle(symbol: String) throws {
		let side: CGFloat = 320
		let matrix: QRCodeMatrix = .init(size: 41, modules: .init(repeating: false, count: 41 * 41))
		// Dark modules on a light card, so the glyph is the dark ink.
		let view = QRCodeCard(matrix, symbol: symbol)
			.frame(width: side, height: side)
			.environment(\.qrCodeCardPalette, .darkModules)
			.environment(\.colorScheme, .light)
		let renderer: ImageRenderer = .init(content: view)
		renderer.scale = 2
		let image: CGImage = try #require(renderer.cgImage)
		// An empty code: the only dark ink well inside the card is the glyph.
		let centre = try #require(Self.inkCentre(image, inside: 0.3))
		#expect(abs(centre.x - side / 2) <= 0.75, "\(symbol) x \(centre.x)")
		#expect(abs(centre.y - side / 2) <= 0.75, "\(symbol) y \(centre.y)")
	}

	/// The centre of dark ink in the middle `part` of an image, in points at 2x.
	private static func inkCentre(_ image: CGImage, inside part: CGFloat) -> CGPoint? {
		let (width, height) = (image.width, image.height)
		var pixels: [UInt8] = .init(repeating: 0, count: width * height * 4)
		guard let context = CGContext(
			data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else { return nil }
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		let (from, to) = (Int(CGFloat(width) * (0.5 - part / 2)), Int(CGFloat(width) * (0.5 + part / 2)))
		var lowest = (x: width, y: height)
		var highest = (x: -1, y: -1)
		for y in from ..< to {
			for x in from ..< to {
				let index: Int = (y * width + x) * 4
				let alpha: Int = Int(pixels[index + 3])
				let luminance: Int = Int(pixels[index])
				guard alpha > 200, luminance < 80 else { continue }
				lowest = (min(lowest.x, x), min(lowest.y, y))
				highest = (max(highest.x, x), max(highest.y, y))
			}
		}
		guard highest.x >= 0 else { return nil }
		return CGPoint(x: CGFloat(lowest.x + highest.x + 1) / 4, y: CGFloat(lowest.y + highest.y + 1) / 4)
	}

	/// Renders a view and reads every QR code in it.
	private static func decode(_ view: some View) throws -> [String] {
		let renderer: ImageRenderer = .init(content: view)
		renderer.scale = 2
		let image: CGImage = try #require(renderer.cgImage)
		let detector: CIDetector = try #require(CIDetector(
			ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
		))
		return detector.features(in: CIImage(cgImage: image))
			.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
	}
}
