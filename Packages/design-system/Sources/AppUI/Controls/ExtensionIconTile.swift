import AppKit
import ImageIO
import SwiftUI

/// An extension's icon on a quiet tile, or its first letter when it has none to show: the site
/// menu's Extensions row, Settings' extension list and an extension popup's header draw the same
/// tile (DEV-824).
///
/// A one-colour toolbar glyph is drawn in the theme's text colour, as a toolbar would draw it
/// (DEV-1510): such glyphs are made for one toolbar's background, and iCloud Passwords' near-black
/// keys vanished on the dark tile.
public struct ExtensionIconTile: View {
	private let name: String
	private let icon: Data?
	private let side: CGFloat

	/// - Parameters:
	///   - name: The extension's name, whose first letter stands in for a missing icon.
	///   - icon: The icon's encoded bytes, as the engine's icon path holds them.
	///   - side: The tile's side in points; the icon fills five-eighths of it.
	public init(
		name: String,
		icon: Data?,
		side: CGFloat = 32
	) {
		self.name = name
		self.icon = icon
		self.side = side
	}

	public var body: some View {
		Group {
			if let image = icon.flatMap(ExtensionIconImage.image) {
				Image(nsImage: image)
					.renderingMode(image.isTemplate ? .template : .original)
					.resizable()
					.interpolation(.high)
					.aspectRatio(contentMode: .fit)
					.foregroundStyle(.primary)
					.frame(width: iconSide, height: iconSide)
			} else {
				Text(ExtensionIconImage.initial(name))
					.font(.system(size: (side * 13 / 32).rounded(), weight: .semibold, design: .rounded))
			}
		}
		.frame(width: side, height: side)
		.background(.quaternary, in: ArxControlShape())
	}

	private var iconSide: CGFloat {
		(side * 5 / 8).rounded()
	}
}

/// Decodes extension icons once per set of bytes, within bounds.
public enum ExtensionIconImage {
	/// Icons larger than this aren't drawn; manifest icons are small PNGs.
	public static let maximumBytes: Int = 512 * 1024

	/// The longest side of a decoded icon in pixels: a 64-point icon on a 2x display.
	internal static let maximumPixels: Int = 128

	/// Decoded icons by their bytes, so redraws don't decode again.
	@MainActor
	private static let cache: NSCache<NSData, NSImage> = .init()

	/// The letter a tile shows when the extension has no icon.
	public static func initial(_ name: String) -> String {
		name.first.map { String($0).uppercased() } ?? "?"
	}

	@MainActor
	public static func image(_ data: Data) -> NSImage? {
		let key = data as NSData
		if let cached = cache.object(forKey: key) { return cached }

		guard let image = decode(data) else { return nil }

		cache.setObject(image, forKey: key)
		return image
	}

	/// Bounded decode: an icon of at most 4096 pixels a side, drawn from a thumbnail of at most
	/// ``maximumPixels``, sized in points for a 2x display. A one-colour glyph comes back as a
	/// template image (``isMonochromeGlyph(_:)``), which the tile draws in the theme's text colour.
	public static func decode(_ data: Data) -> NSImage? {
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceShouldCacheImmediately: true,
			kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
		]
		guard
			!data.isEmpty,
			data.count <= maximumBytes,
			let source = CGImageSourceCreateWithData(data as CFData, nil),
			CGImageSourceGetCount(source) >= 1,
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let width = properties[kCGImagePropertyPixelWidth] as? Int,
			let height = properties[kCGImagePropertyPixelHeight] as? Int,
			(1...4096).contains(width),
			(1...4096).contains(height),
			let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
		else { return nil }

		let image = NSImage(
			cgImage: thumbnail,
			size: .init(width: CGFloat(thumbnail.width) / 2, height: CGFloat(thumbnail.height) / 2)
		)
		image.isTemplate = isMonochromeGlyph(thumbnail)
		return image
	}

	/// The most a glyph's colour may lean away from grey, as the spread of its red, green and blue.
	internal static let glyphChromaLimit: Double = 0.1

	/// The most a glyph's shades may differ in luminance.
	internal static let glyphLuminanceSpread: Double = 0.15

	/// The least share of a glyph's pixels that is see-through: a glyph is a shape, not a tile.
	internal static let glyphClearShare: Double = 0.1

	/// Whether an icon is a one-colour glyph on a see-through field, as toolbar icons often are
	/// (DEV-1510): every pixel that shows is the same grey, black or white, give or take
	/// anti-aliasing, and part of the square is clear. Such a glyph is drawn for one toolbar's
	/// background, so the tile tints it for the theme instead. Icons with colour or shading are
	/// drawn as they are.
	public static func isMonochromeGlyph(_ image: CGImage) -> Bool {
		let width = image.width
		let height = image.height
		guard
			(1...maximumPixels * 4).contains(width),
			(1...maximumPixels * 4).contains(height),
			let space = CGColorSpace(name: CGColorSpace.sRGB)
		else { return false }

		var pixels = [UInt8](repeating: 0, count: width * height * 4)
		let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
			guard
				let context = CGContext(
					data: buffer.baseAddress,
					width: width,
					height: height,
					bitsPerComponent: 8,
					bytesPerRow: width * 4,
					space: space,
					bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
				)
			else { return false }

			context.draw(image, in: .init(x: 0, y: 0, width: width, height: height))
			return true
		}
		guard drawn else { return false }

		var shown = 0
		var lowest = 1.0
		var highest = 0.0
		for offset in stride(from: 0, to: pixels.count, by: 4) {
			let alpha = Double(pixels[offset + 3]) / 255
			// Edges are anti-aliased: only pixels that mostly show say what colour the glyph is.
			guard alpha >= 0.5 else { continue }

			shown += 1
			let red = Double(pixels[offset]) / 255 / alpha
			let green = Double(pixels[offset + 1]) / 255 / alpha
			let blue = Double(pixels[offset + 2]) / 255 / alpha
			guard max(red, green, blue) - min(red, green, blue) <= glyphChromaLimit else { return false }

			let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
			lowest = min(lowest, luminance)
			highest = max(highest, luminance)
			guard highest - lowest <= glyphLuminanceSpread else { return false }
		}

		let total = width * height
		return shown > 0 && Double(total - shown) >= Double(total) * glyphClearShare
	}
}
