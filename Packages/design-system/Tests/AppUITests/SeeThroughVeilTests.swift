import SwiftUI
import Testing

@testable import AppUI

/// Over see-through chrome the sidebar's rows fade under its header and footer (DEV-1387): fully
/// shown at rest, hidden under an edge as far as rows scrolled there, easing back over the ramp.
@Suite
internal struct SeeThroughVeilTests {
	private func opacities(header: CGFloat, footer: CGFloat) -> [Double] {
		SidebarSeeThroughFadeStops.stops(height: 400, topInset: 100, bottomInset: 60, header: header, footer: footer)
			.map { stop in Double(stop.color.resolve(in: EnvironmentValues()).opacity) }
	}

	@Test
	internal func atRestNothingFades() {
		#expect(opacities(header: 0, footer: 0).allSatisfy { abs($0 - 1) < 0.001 })
	}

	@Test
	internal func rowsUnderAFullEdgeAreHidden() {
		let values = opacities(header: 1, footer: 1)
		#expect(values.first ?? 1 < 0.001)
		#expect(values.last ?? 1 < 0.001)
		#expect(abs(values[2] - 1) < 0.001)
		#expect(abs(values[3] - 1) < 0.001)
	}

	@Test
	internal func theFadeStartsAtTheHeadersBottom() {
		let stops = SidebarSeeThroughFadeStops.stops(height: 400, topInset: 100, bottomInset: 60, header: 1, footer: 0)
		#expect(abs(stops[1].location - 0.25) < 0.001)
		#expect(abs(stops[2].location - (100 + SidebarScrollEdgeMetrics.ramp) / 400) < 0.001)
	}
}
