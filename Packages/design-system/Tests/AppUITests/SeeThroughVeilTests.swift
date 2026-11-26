import Testing

@testable import AppUI

/// A soft edge over see-through chrome (25 Nov 2026) is a copy of the window's background, faded
/// by the edge's stops; the window material's mask image follows the same stops.
@Suite
internal struct SeeThroughVeilTests {
	private let stops: [WindowMaterialFade.Stop] = [
		.init(location: 0, opacity: 1),
		.init(location: 0.5, opacity: 0.6),
		.init(location: 1, opacity: 0),
	]

	@Test
	internal func itIsSolidAtTheEdgeAndClearAtTheFarEnd() {
		#expect(WindowMaterialFade.opacity(at: 0, stops: stops) == 1)
		#expect(WindowMaterialFade.opacity(at: 1, stops: stops) == 0)
	}

	@Test
	internal func itEasesStraightBetweenStops() {
		#expect(abs(WindowMaterialFade.opacity(at: 0.25, stops: stops) - 0.8) < 1e-9)
		#expect(abs(WindowMaterialFade.opacity(at: 0.75, stops: stops) - 0.3) < 1e-9)
	}

	@Test
	internal func withoutStopsItIsSolid() {
		#expect(WindowMaterialFade.opacity(at: 0.4, stops: []) == 1)
	}
}
