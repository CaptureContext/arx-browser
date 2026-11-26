import BrowserCore
import SwiftUI
import Testing

@testable import AppUI

/// The scroll edge's veil over see-through chrome (25 Nov 2026) is the chrome's color at its
/// opacity over the material's black veil, as one color.
@Suite
internal struct SeeThroughVeilTests {
	private let grey: ChromePalette.RGB = .init(red: 0.2, green: 0.2, blue: 0.2)

	@Test
	internal func withNeitherColorNorVeilItIsClear() {
		#expect(ArxProgressiveEdge.seeThroughVeil(color: grey, opacity: 0, veil: 0) == .clear)
	}

	@Test
	internal func solidChromeGivesItsOwnColor() throws {
		let resolved = ArxProgressiveEdge.seeThroughVeil(color: grey, opacity: 1, veil: 0.5)
			.resolve(in: EnvironmentValues())
		#expect(abs(Double(resolved.opacity) - 1) < 0.001)
	}

	@Test
	internal func aVeilAloneIsBlackAtItsStrength() throws {
		let resolved = ArxProgressiveEdge.seeThroughVeil(color: grey, opacity: 0, veil: 0.6)
			.resolve(in: EnvironmentValues())
		#expect(abs(Double(resolved.opacity) - 0.6) < 0.001)
		#expect(resolved.red < 0.001)
	}
}
