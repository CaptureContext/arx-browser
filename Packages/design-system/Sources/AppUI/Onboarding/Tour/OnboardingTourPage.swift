import SwiftUI

/// A guided exercise or its looping demonstration, both on sample data.
///
/// The footer is drawn by the onboarding window. A small Pause button beside the note stops
/// the demo for people who'd rather it held still; it's reachable from the keyboard.
public struct OnboardingTourPage: View {
	public let demo: TourDemo
	public let frozenTime: TimeInterval?
	private let practice: TourPractice?
	private let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var isPlaying: Bool

	/// - Parameters:
	///   - frozenTime: Holds the demo at this time and hides Pause, for snapshots.
	public init(
		demo: TourDemo,
		frozenTime: TimeInterval? = nil
	) {
		self.demo = demo
		self.frozenTime = frozenTime
		self.practice = nil
		self.send = { _ in }
		self._isPlaying = .init(initialValue: true)
	}

	public init(
		demo: TourDemo,
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.frozenTime = nil
		self.practice = practice
		self.send = send
		self._isPlaying = .init(initialValue: true)
	}

	public var body: some View {
		if let practice, demo != .chats {
			TourExercise(
				demo: demo,
				practice: practice,
				send: send
			)
		} else {
			demonstration
		}
	}

	private var demonstration: some View {
		OnboardingPageLayout(
			title: demo.headline,
			message: demo.message
		) {
			VStack(spacing: 10) {
				Group {
					if let frozenTime {
						TourDemoCanvas(demo: demo, time: frozenTime)
					} else {
						TourDemoPlayer(demo: demo, isPlaying: isPlaying)
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)

				HStack(spacing: 10) {
					Text(localized: .appUI.onboarding.tour.note)
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
					if !reduceMotion, frozenTime == nil {
						TourPlaybackButton(playing: $isPlaying)
					}
				}
				.frame(height: 32)
			}
			.frame(maxWidth: 900, maxHeight: 540)
			.padding(.bottom, 8)
		}
	}
}
