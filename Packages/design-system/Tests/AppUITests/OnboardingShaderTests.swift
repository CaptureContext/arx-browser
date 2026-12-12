import Foundation
import Metal
import Testing

@testable import AppUI

internal struct OnboardingShaderTests {
	@Test
	internal func theLaunchFieldAndMarkAreInAppUIsMetalLibrary() throws {
		let device = try #require(MTLCreateSystemDefaultDevice())
		let url = try #require(Bundle.module.url(forResource: "default", withExtension: "metallib"))
		let library = try device.makeLibrary(URL: url)
		let names: Set<String> = ["arxOverture", "arxField", "arxFoil"]

		#expect(names.isSubset(of: Set(library.functionNames)))
	}
}
