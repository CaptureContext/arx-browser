import SwiftUI

/// A single wash of light crosses the welcome. All subsequent pages keep the same
/// stationary backdrop so no timeline runs while someone reads or imports data.
public struct OnboardingBackground: View {
	private let hero: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorScheme)
	private var scheme

	@SwiftUI.State
	private var settled: Bool

	public init(hero: Bool = false) {
		self.hero = hero
		self._settled = .init(initialValue: !hero)
	}

	public var body: some View {
		ZStack {
			base
			ZStack {
				EllipticalGradient(
					colors: [steel.opacity(dark ? 0.29 : 0.19), .clear],
					center: .init(x: 0.53, y: 0.03),
					startRadiusFraction: 0,
					endRadiusFraction: 0.57
				)
				EllipticalGradient(
					colors: [Color.white.opacity(dark ? 0.05 : 0.48), .clear],
					center: .init(x: 0.29, y: 0.3),
					startRadiusFraction: 0,
					endRadiusFraction: 0.35
				)
				EllipticalGradient(
					colors: [Color.cyan.opacity(dark ? 0.072 : 0.045), .clear],
					center: .init(x: 0.8, y: 1),
					startRadiusFraction: 0,
					endRadiusFraction: 0.4
				)
			}
			.opacity(hero ? 1 : 0.54)
			.animation(.easeInOut(duration: 0.35), value: hero)

			if !reduceMotion {
				GeometryReader { area in
					LinearGradient(
						colors: [.clear, steel.opacity(0.26), .white.opacity(0.13), .clear],
						startPoint: .top,
						endPoint: .bottom
					)
					.frame(width: area.size.width * 1.25, height: area.size.height * 0.62)
					.rotationEffect(.degrees(-8))
					.position(x: area.size.width / 2, y: area.size.height * (settled ? 1.04 : -0.28))
					.opacity(settled ? 0 : 1)
				}
			}
		}
		.clipped()
		.ignoresSafeArea()
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear {
			guard !settled else { return }
			withAnimation(reduceMotion ? nil : .easeOut(duration: 2.65)) { settled = true }
		}
	}

	private var dark: Bool { scheme == .dark }

	private var steel: Color { .init(
		red: 0.41,
		green: 0.52,
		blue: 0.68
	) }

	private var base: Color {
		dark
		? .init(
			red: 0.064,
			green: 0.074,
			blue: 0.095
		)
		: .init(
			red: 0.972,
			green: 0.978,
			blue: 0.986
		)
	}
}

/// Both the launch and welcome marks use the same logo geometry and metallic finish.
internal struct OnboardingMark: View {
	private let illuminated: Bool

	@Environment(\.colorScheme)
	private var scheme

	internal init(illuminated: Bool = false) {
		self.illuminated = illuminated
	}

	internal var body: some View {
		ArxLogo()
			.fill(.linearGradient(
				stops: [
					.init(color: ink, location: 0),
					.init(color: midtone, location: 0.23),
					.init(color: ink, location: 0.42),
					.init(color: reflection, location: 0.52),
					.init(color: midtone, location: 0.56),
					.init(color: ink, location: 0.74),
					.init(color: midtone, location: 0.96),
				],
				startPoint: .init(x: 0.14, y: 0),
				endPoint: .init(x: 0.86, y: 1)
			))
			.overlay { ArxLogo().stroke(.white.opacity(0.34), lineWidth: 0.75) }
			.shadow(
				color: .black.opacity(0.16),
				radius: 12,
				y: 9
			)
			.accessibilityHidden(true)
	}

	private var bright: Bool { illuminated || scheme == .dark }
	private var ink: Color { bright ? .white : .init(
		red: 0.06,
		green: 0.085,
		blue: 0.12
	) }
	private var midtone: Color { .init(
		red: 0.42,
		green: 0.51,
		blue: 0.64
	) }
	private var reflection: Color { bright ? .white : .init(
		red: 0.78,
		green: 0.83,
		blue: 0.9
	) }
}
