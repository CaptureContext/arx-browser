import SwiftUI

/// The entry wave runs once. Keep the same field behind the remaining pages.
public struct OnboardingBackground: View {
	private let hero: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.appearsActive)
	private var active

	@Environment(\.colorScheme)
	private var scheme

	@SwiftUI.State
	private var started: Date

	public init(hero: Bool = false) {
		self.hero = hero
		self._started = .init(initialValue: .now)
	}

	public var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active || reduceMotion)) { clock in
			let time: Double = reduceMotion ? 9 : clock.date.timeIntervalSince(started)
			Rectangle()
				.fill(Color(white: dark ? 0.09 : 0.975))
				.colorEffect(ShaderLibrary.bundle(.module).arxField(
					.boundingRect, .float(time), .float(dark ? 1 : 0), .float(hero ? 1 : 0)
				))
				.overlay { tint.opacity(hero ? 0 : 0.22) }
		}
		.ignoresSafeArea()
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private var dark: Bool { scheme == .dark }

	private var tint: Color {
		dark
		? .init(
			red: 0.058,
			green: 0.064,
			blue: 0.083
		)
		: .init(
			red: 0.972,
			green: 0.977,
			blue: 0.986
		)
	}
}

internal struct OnboardingMark: View {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.appearsActive)
	private var active

	@Environment(\.colorScheme)
	private var scheme

	@SwiftUI.State
	private var started: Date

	internal init() {
		self._started = .init(initialValue: .now)
	}

	internal var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { clock in
			let time: Double = reduceMotion ? 0 : clock.date.timeIntervalSince(started)
			ArxLogo()
				.fill(.primary)
				.colorEffect(ShaderLibrary.bundle(.module).arxFoil(
					.boundingRect, .float(time), .float(scheme == .dark ? 1 : 0)
				))
				.overlay { ArxLogo().stroke(.white.opacity(0.34), lineWidth: 0.75) }
				.shadow(
					color: .black.opacity(0.17),
					radius: 12,
					y: 9
				)
		}
		.accessibilityHidden(true)
	}
}
