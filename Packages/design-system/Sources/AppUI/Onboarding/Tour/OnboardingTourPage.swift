import SwiftUI

/// Interactive lessons use the real controls with local, fictional data. The separate
/// frozen-frame initializer keeps the existing video and design snapshots reproducible.
public struct OnboardingTourPage: View {
	public let demo: TourDemo
	public let frozenTime: TimeInterval?
	private let practice: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	public init(
		demo: TourDemo,
		frozenTime: TimeInterval? = nil
	) {
		self.demo = demo
		self.frozenTime = frozenTime
		self.practice = .init(demo: demo)
		self.motion = true
		self.send = { _ in }
	}

	public init(
		demo: TourDemo,
		practice: TourPractice,
		motion: Bool = true,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.frozenTime = nil
		self.practice = practice
		self.motion = motion
		self.send = send
	}

	public var body: some View {
		if let frozenTime {
			OnboardingPageLayout(title: demo.headline, message: demo.message) {
				VStack(spacing: 10) {
					TourDemoCanvas(demo: demo, time: frozenTime)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
					Text(localized: .appUI.onboarding.tour.note)
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
						.frame(height: 32)
				}
				.frame(maxWidth: 900, maxHeight: 540)
				.padding(.bottom, 8)
			}
		} else {
			TourExercise(
				demo: demo,
				practice: practice,
				motion: motion,
				send: send
			)
		}
	}
}
