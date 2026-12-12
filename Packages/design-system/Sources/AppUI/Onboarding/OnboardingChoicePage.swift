import AppKit
import BrowserCore
import SwiftUI

public struct OnboardingChoicePage<Content: View>: View {
	private let step: OnboardingStep
	private let content: Content

	public init(
		step: OnboardingStep,
		@ViewBuilder content: () -> Content
	) {
		self.step = step
		self.content = content()
	}

	public var body: some View {
		VStack(spacing: 24) {
			OnboardingPageHeader(title: step.headline, message: step.message)
			content
		}
		.padding(.horizontal, 36)
		.padding(.top, 54)
		.padding(.bottom, 8)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

public struct OnboardingChoiceRow: View {
	private let title: String
	private let detail: String?
	private let icon: String
	private let selected: Bool
	private let select: () -> Void

	public init(
		title: String,
		detail: String? = nil,
		icon: String,
		selected: Bool,
		select: @escaping () -> Void
	) {
		self.title = title
		self.detail = detail
		self.icon = icon
		self.selected = selected
		self.select = select
	}

	public var body: some View {
		Button(action: select) {
			HStack(spacing: 14) {
				Image(systemName: icon)
					.frame(width: 24)
				VStack(alignment: .leading, spacing: 4) {
					Text(title).foregroundStyle(Color.primary)
					if let detail {
						Text(detail)
							.font(.system(size: 13))
							.foregroundStyle(Color.secondary)
							.multilineTextAlignment(.leading)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				Spacer(minLength: 6)
				Image(systemName: selected ? "checkmark.circle.fill" : "circle")
			}
			.foregroundStyle(selected ? Color.accentColor : Color.secondary)
			.font(.system(size: 15, weight: .medium))
			.padding(.horizontal, 16)
			.padding(.vertical, 5)
			.frame(minHeight: detail == nil ? 50 : 56)
			.background(.primary.opacity(selected ? 0.075 : 0), in: .rect(cornerRadius: 12))
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focusEffectDisabled()
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

/// Use the actual applications' icons. Slack is optional, so a Mac without it
/// shows the two built-in apps with the paths centered on those two positions.
public struct OnboardingLinkPaths: View {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var appeared: Bool = false

	private static let apps: [NSImage] = ["com.apple.mail", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap"]
		.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
		.map { NSWorkspace.shared.icon(forFile: $0.path) }

	public init() {}

	public var body: some View {
		HStack(spacing: 6) {
			VStack(spacing: 10) {
				ForEach(Self.apps.indices, id: \.self) { index in
					Image(nsImage: Self.apps[index])
						.resizable()
						.frame(width: 70, height: 70)
				}
			}

			GeometryReader { geometry in
				let size: CGSize = geometry.size
				ForEach(Self.apps.indices, id: \.self) { index in
					let row: CGFloat = CGFloat(index) - CGFloat(Self.apps.count - 1) / 2
					let end: CGFloat = size.height / 2 + row * 24
					Path { path in
						let y: CGFloat = size.height / 2 + row * 80
						path.move(to: .init(x: 0, y: y))
						path.addCurve(
							to: .init(x: size.width, y: end),
							control1: .init(x: size.width * 0.42, y: y),
							control2: .init(x: size.width * 0.58, y: end)
						)
						path.move(to: .init(x: size.width - 7, y: end - 5))
						path.addLine(to: .init(x: size.width, y: end))
						path.addLine(to: .init(x: size.width - 7, y: end + 5))
					}
					.trim(from: 0, to: appeared || reduceMotion ? 1 : 0)
					.stroke(
						.secondary.opacity(0.5),
						style: .init(
							lineWidth: 1.6,
							lineCap: .round,
							lineJoin: .round
						)
					)
					.animation(
						reduceMotion ? nil : .smooth(duration: 0.55).delay(Double(index) * 0.1),
						value: appeared
					)
				}
			}
			.frame(minWidth: 64, maxWidth: 140)
			if Bundle.main.bundleURL.pathExtension == "app" {
				Image(nsImage: NSApp.applicationIconImage)
					.resizable()
					.frame(width: 108, height: 108)
			} else {
				OnboardingAppLogo(size: 92)
					.frame(width: 108, height: 108)
			}
		}
		.frame(height: 230)
		.accessibilityHidden(true)
		.onAppear { appeared = true }
	}
}

public struct OnboardingReadyPage: View {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var start: Date?

	public init() {}

	public var body: some View {
		VStack(spacing: 14) {
			OnboardingAppLogo(size: 100)
				.padding(.bottom, 14)
			Text(localized: .appUI.onboarding.ready.title)
				.font(.system(size: 36, weight: .bold))
				.accessibilityAddTraits(.isHeader)
			Text(localized: .appUI.onboarding.ready.detail)
				.font(.title3)
				.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.overlay {
			if let start, !reduceMotion {
				TimelineView(.animation) { time in
					let elapsed: Double = time.date.timeIntervalSince(start)
					Canvas { context, size in
						Self.confetti(
							in: &context,
							size: size,
							elapsed: elapsed
						)
					}
				}
				.ignoresSafeArea()
				.allowsHitTesting(false)
				.accessibilityHidden(true)
			}
		}
		.task(id: reduceMotion) {
			guard !reduceMotion else { return }

			start = .now
			do {
				try await Task.sleep(for: .seconds(2.6))
				start = nil
			} catch {
				return
			}
		}
	}

	/// Deterministic ballistic arcs from both corners. The timeline stops after
	/// the last pieces fall through the lower edge.
	private static func confetti(
		in context: inout GraphicsContext,
		size: CGSize,
		elapsed: Double
	) {
		let palette: [Color] = [.blue, .cyan, .mint, .indigo, .orange, .pink]
		for index in 0..<112 {
			let phase: Double = Double(index) * 2.39996
			let t: Double = elapsed - Double(index % 14) * 0.022
			guard t > 0 else { continue }

			let distance: CGFloat = t * (0.32 + 0.21 * sin(phase)) * size.width
			let x: CGFloat = index.isMultiple(of: 2) ? distance : size.width - distance
			let y: CGFloat = size.height * (1.03 - (1.65 + 0.56 * cos(phase * 3)) * t + 1.12 * t * t)
			guard y <= size.height + 10 else { continue }

			var piece: GraphicsContext = context
			piece.translateBy(x: x, y: y)
			piece.rotate(by: .radians(phase + t * 6))
			piece.scaleBy(x: cos(phase + t * 9), y: 1)
			piece.fill(
				Path(
					roundedRect: .init(
						x: -3,
						y: -5,
						width: 6,
						height: 10
					),
					cornerRadius: 1.4
				),
				with: .color(palette[index % palette.count])
			)
		}
	}
}
