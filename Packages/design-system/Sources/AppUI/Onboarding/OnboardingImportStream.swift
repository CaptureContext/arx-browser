import AppKit
import SwiftUI

/// Only the illustration uses a clock. The list follows the runner's ordered
/// plan and completed-category count, even when progress updates are throttled.
internal struct OnboardingImportStream: View {
	private let importing: OnboardingImportSummary.Importing
	private let browser: OnboardingImportSummary.Browser?
	private let width: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.appearsActive)
	private var active

	@SwiftUI.State
	private var started: Date

	internal init(
		importing: OnboardingImportSummary.Importing,
		browser: OnboardingImportSummary.Browser?,
		width: CGFloat
	) {
		self.importing = importing
		self.browser = browser
		self.width = width
		self._started = .init(initialValue: Date())
	}

	private var animates: Bool {
		active && !reduceMotion && !importing.isCancelling && importing.fraction < 1
	}

	internal var body: some View {
		let compact = width < 910
		let illustrationWidth = min(444, width * 0.47)
		HStack(spacing: compact ? 24 : 44) {
			VStack(spacing: 15) {
				illustration
					.scaleEffect(illustrationWidth / 522)
					.frame(width: illustrationWidth, height: illustrationWidth * 0.35)

				VStack(spacing: 8) {
					Text(localized: .appUI.onboarding.makeItYours.importingFrom(importing.browserName))
						.font(.system(size: compact ? 24 : 30, weight: .semibold))
						.tracking(-0.75)
						.accessibilityAddTraits(.isHeader)

					Text(status)
						.font(.system(size: 15, weight: .medium))
						.monospacedDigit()
						.foregroundStyle(.secondary)
						.contentTransition(reduceMotion ? .identity : .numericText())
						.accessibilityLabel(Text(localized: .appUI.onboarding.makeItYours.progress))
						.accessibilityValue(Text(status))
				}
				.frame(minHeight: 74)
			}
			.multilineTextAlignment(.center)
			.frame(width: illustrationWidth)

			categories
				.frame(width: min(369, width * 0.43))
		}
	}

	private var status: String {
		if importing.isCancelling {
			return String.localized(.appUI.onboarding.makeItYours.cancelling)
		}
		let percent = importing.fraction.formatted(.percent.precision(.fractionLength(0)))
		guard let category = importing.category else { return percent }

		let activity = String.localized(.appUI.onboarding.makeItYours.bringing(category.title))
		return "\(percent)  ·  \(activity)"
	}

	private var categories: some View {
		let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
		return VStack(spacing: 2) {
			ForEach(importing.categories.indices, id: \.self) { index in
				let category = importing.categories[index]
				let completed = index < importing.completedCategories
				let running = category == importing.category && !completed
				HStack(spacing: 12) {
					Image(systemName: category.symbol)
						.frame(width: 20)
						.foregroundStyle(running ? Color.accentColor : Color.secondary)
						.accessibilityHidden(true)
					Text(category == .bookmarks ? String.localized(.appUI.migration.bookmarks) : category.title)
						.fontWeight(running ? .semibold : .medium)
					Spacer(minLength: 4)
					if let count = importing.counts[category] {
						Text(count.formatted())
							.monospacedDigit()
							.foregroundStyle(.secondary)
							.fixedSize()
					}
					Group {
						// A processed category can still have issues in the final
						// report. Avoid promising success ahead of that report.
						switch true {
						case completed:
							Image(systemName: "circle.inset.filled")
								.foregroundStyle(Color.accentColor)

						case running && animates:
							ProgressView()
								.controlSize(.small)

						case running:
							Image(systemName: "ellipsis.circle")
								.foregroundStyle(.tint)

						default:
							Image(systemName: "circle")
								.foregroundStyle(.quaternary)
						}
					}
					.frame(width: 18, height: 18)
				}
				.font(.system(size: 14, weight: .medium))
				.padding(.horizontal, 12)
				.frame(minHeight: 37)
				.background(
					Color.accentColor.opacity(running ? 0.11 : 0),
					in: RoundedRectangle(cornerRadius: 11)
				)
				.accessibilityElement(children: .combine)
				.accessibilityAddTraits(running ? .isSelected : [])
			}
		}
		.padding(11)
		.background(.primary.opacity(0.065), in: shape)
		.overlay { shape.strokeBorder(.primary.opacity(0.08)) }
		.animation(
			reduceMotion ? nil : .easeInOut(duration: 0.16),
			value: importing.completedCategories
		)
	}

	private var illustration: some View {
		ZStack {
			TimelineView(.animation(minimumInterval: 1.0 / 40, paused: !animates)) { clock in
				let phase = clock.date.timeIntervalSince(started) / 1.65
				ZStack {
					ForEach(-1...1, id: \.self) { lane in
						path(lane)
					}
					ForEach(importing.categories.indices, id: \.self) { index in
						token(index, phase: phase)
					}
				}
				.frame(width: 380, height: 176)
			}

			HStack(spacing: 306) {
				OnboardingImportIcon(icon: browser?.icon, size: 104)
					.shadow(
						color: .black.opacity(0.12),
						radius: 9,
						y: 7
					)
				OnboardingImportIcon(icon: NSApp.applicationIconImage, size: 104)
					.shadow(
						color: .black.opacity(0.13),
						radius: 11,
						y: 8
					)
			}
		}
		.accessibilityHidden(true)
	}

	private func path(_ lane: Int) -> some View {
		let height = 88 + CGFloat(lane) * 220 / 3
		let tone: Color = .indigo
		return Path { path in
			path.move(to: CGPoint(x: 0, y: 88))
			path.addCurve(
				to: CGPoint(x: 380, y: 88),
				control1: CGPoint(x: 380 / 3, y: height),
				control2: CGPoint(x: 760 / 3, y: height)
			)
		}
		.stroke(
			LinearGradient(
				colors: [tone.opacity(0.07), tone.opacity(0.38), tone.opacity(0.07)],
				startPoint: .leading,
				endPoint: .trailing
			),
			lineWidth: 1.25
		)
	}

	private func token(
		_ index: Int,
		phase: Double
	) -> some View {
		let lane = [0, -1, 1][index % 3]
		let fixed = Double(index + 1) / Double(importing.categories.count + 1)
		let time = phase + fixed
		let position = CGFloat(animates ? time - floor(time) : fixed)
		let strength: CGFloat = animates ? min(1, min(position, 1 - position) * 8) : 1
		let color: Color = lane == 0 ? .indigo : (lane < 0 ? .blue : .cyan)
		let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
		return ZStack {
			shape.fill(.background.opacity(0.85))
			shape.fill(LinearGradient(
				colors: [color.opacity(0.26), color.opacity(0.05)],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			))
			shape.strokeBorder(.white.opacity(0.46))
			Image(systemName: importing.categories[index].symbol)
				.font(.system(size: 16, weight: .medium))
				.foregroundStyle(.primary.opacity(0.82))
		}
		.frame(width: 40, height: 40)
		.shadow(
			color: color.opacity(0.15),
			radius: 9,
			y: 6
		)
		.rotationEffect(.degrees(animates ? Double(lane) * (1 - 2 * Double(position)) * 17 : 0))
		.scaleEffect(0.72 + strength * 0.28)
		.opacity(strength)
		.offset(
			x: 380 * (position - 0.5),
			y: 220 * CGFloat(lane) * position * (1 - position)
		)
	}
}
