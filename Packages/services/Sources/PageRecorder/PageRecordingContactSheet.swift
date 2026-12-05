import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A grid of a recording's key frames, each with its time, as one JPEG an agent can look at
/// instead of watching the video (DEV-870).
public enum PageRecordingContactSheet {
	public static let columns: Int = 4
	public static let gap: Int = 6
	public static let labelHeight: Int = 22

	/// The largest JPEG; quality steps down until it fits.
	public static let maximumBytes: Int = 1_572_864

	public static func make(
		_ frames: [CGImage],
		times: [Double]
	) throws -> (data: Data, width: Int, height: Int) {
		guard let first = frames.first else { throw PageVideoFailure.noFrames }

		let cellWidth = first.width
		let cellHeight = first.height + labelHeight
		let columns = min(Self.columns, frames.count)
		let rows = (frames.count + columns - 1) / columns
		let width = columns * cellWidth + (columns + 1) * gap
		let height = rows * cellHeight + (rows + 1) * gap
		guard let context = CGContext(
			data: nil,
			width: width,
			height: height,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpace(name: CGColorSpace.sRGB)!,
			bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
		) else { throw PageVideoFailure.writerFailed }

		context.setFillColor(CGColor(gray: 0.12, alpha: 1))
		context.fill(CGRect(x: 0, y: 0, width: width, height: height))
		for (index, frame) in frames.enumerated() {
			let column = index % columns
			let row = index / columns
			let x = gap + column * (cellWidth + gap)

			// CoreGraphics counts rows up from the bottom.
			let top = height - gap - row * (cellHeight + gap)
			let image = CGRect(x: x, y: top - first.height, width: cellWidth, height: first.height)
			context.draw(frame, in: image)
			let time = index < times.count ? times[index] : 0
			label(String(format: "%d · %.2f s", index + 1, time), in: context, x: x + 4, y: top - cellHeight + 6)
		}
		guard let sheet = context.makeImage() else { throw PageVideoFailure.writerFailed }

		for quality in [0.8, 0.6, 0.4, 0.25] {
			let data = try jpeg(sheet, quality: quality)
			if data.count <= maximumBytes { return (data, width, height) }
		}
		throw PageVideoFailure.writerFailed
	}

	private static func label(
		_ text: String,
		in context: CGContext,
		x: Int,
		y: Int
	) {
		let font = CTFontCreateUIFontForLanguage(.system, 13, nil)
		let attributes: [NSAttributedString.Key: Any] = [
			NSAttributedString.Key(kCTFontAttributeName as String): font as Any,
			NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.92, alpha: 1),
		]
		let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
		context.textPosition = CGPoint(x: x, y: y)
		CTLineDraw(line, context)
	}

	private static func jpeg(_ image: CGImage, quality: Double) throws -> Data {
		let data = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
		else { throw PageVideoFailure.writerFailed }

		CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
		guard CGImageDestinationFinalize(destination) else { throw PageVideoFailure.writerFailed }

		return data as Data
	}
}
