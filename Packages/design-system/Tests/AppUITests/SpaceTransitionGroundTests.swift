import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import AppUI

/// The page card's place while the page area moves between spaces (DEV-1433).
///
/// 3 Dec 2026, Max: "container background is removed". The card hid its ground while the page
/// area moved, and each page's card brought only what lay under its page, so the darker
/// empty-state ground behind and between the moving cards was gone.
@MainActor
@Suite
internal struct SpaceTransitionGroundTests {
	/// A card with nothing in it, drawn once, and the opacity of its middle pixel.
	private static func middleAlpha(
		isMoving: Bool,
		colorScheme: ColorScheme
	) throws -> CGFloat {
		try pixel(x: 20, y: 20, isMoving: isMoving, colorScheme: colorScheme)[3]
	}

	/// A pixel of a card with nothing in it, 40 points square, drawn once, from its top-left.
	private static func pixel(
		x: Int,
		y: Int,
		isMoving: Bool,
		colorScheme: ColorScheme
	) throws -> [CGFloat] {
		let motion = BrowserPageAreaMotion()
		motion.isMoving = isMoving
		let renderer = ImageRenderer(content:
			Color.clear
				.frame(width: 40, height: 40)
				.browserPageCard()
				.environment(\.browserPageAreaMotion, motion)
				.environment(\.colorScheme, colorScheme)
		)
		renderer.scale = 1
		let image = try #require(renderer.cgImage)
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		var pixel: [UInt8] = [0, 0, 0, 0]
		pixel.withUnsafeMutableBytes { bytes in
			let context = CGContext(
				data: bytes.baseAddress,
				width: 1,
				height: 1,
				bitsPerComponent: 8,
				bytesPerRow: 4,
				space: space,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
			context?.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
		}
		return pixel.map { CGFloat($0) / 255 }
	}

	/// At rest the card's own ground; moving, the empty state's see-through ground in its place,
	/// in light and dark.
	@Test(arguments: [ColorScheme.light, .dark])
	internal func theCardsPlaceKeepsItsGroundWhileThePageAreaMoves(colorScheme: ColorScheme) throws {
		let rest = try Self.middleAlpha(isMoving: false, colorScheme: colorScheme)
		let moving = try Self.middleAlpha(isMoving: true, colorScheme: colorScheme)
		#expect(rest > 0.99)
		#expect(moving > 0.05)
		#expect(moving < 1)
	}

	/// 3 Dec 2026, Max: "Container is missing stroke". The card's place keeps its hairline while
	/// the page area moves: its top edge isn't its middle.
	@Test(arguments: [ColorScheme.light, .dark])
	internal func theCardsPlaceKeepsItsHairlineWhileThePageAreaMoves(colorScheme: ColorScheme) throws {
		let edge = try Self.pixel(x: 20, y: 0, isMoving: true, colorScheme: colorScheme)
		let middle = try Self.pixel(x: 20, y: 20, isMoving: true, colorScheme: colorScheme)
		#expect(edge != middle)
	}
}
