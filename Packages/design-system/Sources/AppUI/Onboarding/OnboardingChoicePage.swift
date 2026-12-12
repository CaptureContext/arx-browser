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

	private var spacing: CGFloat {
		switch step {
		case .appearance: 31
		case .defaultBrowser: 29
		default: 23
		}
	}

	public var body: some View {
		VStack(spacing: spacing) {
			OnboardingPageHeader(title: step.headline, message: step.message)
			content
		}
		.padding(.horizontal, 22)
		.padding(.top, 58)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

public struct OnboardingChoiceRow: View {
	private let title: String
	private let detail: String?
	private let icon: String
	private let selected: Bool
	private let select: () -> Void

	@SwiftUI.State
	private var hovered: Bool = false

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
					.font(.system(size: 18, weight: .medium))
					.frame(width: 26)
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
				Spacer(minLength: 12)
				Image(systemName: selected ? "checkmark.circle.fill" : "circle")
					.font(.system(size: 17))
					.opacity(selected ? 1 : 0.5)
			}
			.foregroundStyle(selected ? Color.accentColor : Color.secondary)
			.font(.system(size: 15, weight: .medium))
			.padding(.horizontal, 15)
			.padding(.vertical, detail == nil ? 13 : 9)
			.frame(minHeight: 53)
			.background(
				.primary.opacity(selected ? 0.075 : (hovered ? 0.04 : 0.001)),
				in: .rect(cornerRadius: 13)
			)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.focusEffectDisabled()
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

extension View {
	public func onboardingPane(_ radius: CGFloat = 20) -> some View {
		background(.regularMaterial, in: .rect(cornerRadius: radius))
			.overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.09)) }
			.shadow(
				color: .black.opacity(0.07),
				radius: 17,
				y: 7
			)
	}
}
