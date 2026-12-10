import BrowserCore
import Foundation
import Testing

/// Max's rule: Arx draws "gear", never "gearshape". A space saved with the old symbol shows the gear.
internal struct SpaceIconTests {
	@Test
	internal func aSavedGearshapeBecomesTheGear() throws {
		let decoded = try JSONDecoder().decode([SpaceIcon].self, from: Data(#"["gearshape.fill", "gearshape", "star.fill"]"#.utf8))
		#expect(decoded.map(\.rawValue) == ["gear", "gear", "star.fill"])
		#expect(SpaceIcon(symbol: "gearshape.fill").symbolName == "gear")
		#expect(SpaceIcon(rawValue: "gearshape")?.rawValue == "gear")
	}
}
