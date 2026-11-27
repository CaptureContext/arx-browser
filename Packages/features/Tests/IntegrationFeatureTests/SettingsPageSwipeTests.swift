import Testing

@testable import SettingsFeature

/// A swipe back on a Settings page (DEV-1388) goes back when let go past a third of the width, or
/// flicked; otherwise the page springs home.
extension IntegrationFeatureTests {
	@Test
	internal func aSwipePastAThirdGoesBack() {
		#expect(SettingsPageStackMetrics.commits(offset: 250, velocity: 0, width: 600))
		#expect(!SettingsPageStackMetrics.commits(offset: 150, velocity: 0, width: 600))
	}

	@Test
	internal func aFlickGoesBackFromAnywhere() {
		#expect(SettingsPageStackMetrics.commits(offset: 40, velocity: 900, width: 600))
		#expect(!SettingsPageStackMetrics.commits(offset: 0, velocity: 900, width: 600))
	}
}
