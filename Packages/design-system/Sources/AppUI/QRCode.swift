import CoreImage
import CoreImage.CIFilterBuiltins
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
/// that touch no neighbour, the finder patterns are rounded squares, and the modules under the icon
/// in the middle are left out. Fills its square; the shape is the code's dark parts.
public struct QRCodeShape: Shape {
	public var matrix: QRCodeMatrix

	/// The icon's side as a part of the code's (0 for none).
	public var iconFraction: CGFloat

	/// Iris's preset: the finder's ring is 15% of its side and its centre 50%, each corner a quarter.
	public static let finderBorder: CGFloat = 0.15
	public static let finderCentre: CGFloat = 0.5
	public static let finderCorner: CGFloat = 0.25

	public init(matrix: QRCodeMatrix, iconFraction: CGFloat = 0) {
		self.matrix = matrix
		self.iconFraction = iconFraction
	}

	/// The icon's square in a code `side` points wide.
	public static func iconRect(side: CGFloat, fraction: CGFloat) -> CGRect {
		let icon: CGFloat = side * fraction
		return CGRect(x: (side - icon) / 2, y: (side - icon) / 2, width: icon, height: icon)
	}

	public func path(in rect: CGRect) -> Path {
		let side: CGFloat = min(rect.width, rect.height)
		let origin: CGPoint = .init(x: rect.midX - side / 2, y: rect.midY - side / 2)
		let module: CGFloat = side / CGFloat(matrix.size)
		let icon: CGRect? = iconFraction > 0
			? Self.iconRect(side: side, fraction: iconFraction)
				.insetBy(dx: -module / 2, dy: -module / 2)
				.offsetBy(dx: origin.x, dy: origin.y)
			: nil

		func cell(_ x: Int, _ y: Int) -> CGRect {
			CGRect(x: origin.x + CGFloat(x) * module, y: origin.y + CGFloat(y) * module, width: module, height: module)
		}
		func drawn(_ x: Int, _ y: Int) -> Bool {
			matrix[x, y] && !matrix.isFinder(x: x, y: y) && !(icon?.intersects(cell(x, y)) ?? false)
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

/// A QR code on a white card (DEV-1487), dark on white in light and dark mode alike so a phone
/// reads it: the card fills the width it's given, square, and an icon sits in the middle on a
/// rounded white square.
public struct QRCodeCard<Icon: View>: View {
	private let matrix: QRCodeMatrix
	private let icon: Icon

	/// The icon's side as a part of the code's; error correction high keeps the code readable.
	public static var iconFraction: CGFloat { 0.22 }

	public init(_ matrix: QRCodeMatrix, @ViewBuilder icon: () -> Icon) {
		self.matrix = matrix
		self.icon = icon()
	}

	public var body: some View {
		GeometryReader { proxy in
			let side: CGFloat = min(proxy.size.width, proxy.size.height)
			let iconSide: CGFloat = side * Self.iconFraction
			ZStack {
				QRCodeShape(matrix: matrix, iconFraction: Self.iconFraction)
					.fill(.black, style: FillStyle(eoFill: true))
				RoundedRectangle(cornerRadius: iconSide * 0.25, style: .continuous)
					.fill(.white)
					.strokeBorder(.black.opacity(0.14), lineWidth: max(1, iconSide * 0.02))
					.overlay {
						icon
							.foregroundStyle(.black)
							.padding(iconSide * 0.16)
					}
					.frame(width: iconSide, height: iconSide)
			}
			.frame(width: side, height: side)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.aspectRatio(1, contentMode: .fit)
		.padding(14)
		.background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 1))
		.environment(\.colorScheme, .light)
	}
}
