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

	/// 29 Nov 2026: scrolling a page up or down went back when the fingers drifted sideways for one
	/// event. The gesture is read once, from its whole distance.
	@Test
	internal func aVerticalScrollIsNeverASwipeBack() {
		typealias Metrics = SettingsPageStackMetrics

		// Too short to tell.
		#expect(Metrics.swipeAxis(deltaX: 2, deltaY: 1) == .undecided)

		// Mostly up or down, even with some sideways drift.
		#expect(Metrics.swipeAxis(deltaX: 3, deltaY: -20) == .other)
		#expect(Metrics.swipeAxis(deltaX: 10, deltaY: 9) == .other)

		// Toward the leading edge isn't back either.
		#expect(Metrics.swipeAxis(deltaX: -20, deltaY: 1) == .other)

		// To the trailing edge and mostly sideways.
		#expect(Metrics.swipeAxis(deltaX: 20, deltaY: 4) == .back)
	}
}
