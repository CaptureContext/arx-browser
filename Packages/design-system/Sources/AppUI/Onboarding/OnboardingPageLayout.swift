import AppKit
import SwiftUI

extension EnvironmentValues {
	/// The isolated onboarding session uses sample data and keeps external actions in the guide.
	@Entry
	public var isOnboardingCheck: Bool = false
}

/// The shared heading and content for a lesson or setup page.
public struct OnboardingPageLayout<Content: View>: View {
	public let title: String
	public let message: String
	public let content: Content

	public init(
		title: String,
		message: String,
		@ViewBuilder content: () -> Content
	) {
		self.title = title
		self.message = message
		self.content = content()
	}

	public var body: some View {
		VStack(spacing: 0) {
			OnboardingPageHeader(title: title, message: message)

			content
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(.top, 24)
		}
		.padding(.top, OnboardingPageMetrics.top)
		.padding(.horizontal, OnboardingPageMetrics.horizontal)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

/// A page whose content scrolls under its header (DEV-1300): the logo, title, message and
/// `pinned`, such as Make it yours' browsers, stay put as the scroll view's bar, and content
/// passing under them is blurred and veiled with Arx's progressive edge (`arxScrollBar`), as
/// under a header bar, instead of being cut at a line. At the bottom it runs under the
/// window's footer and its soft edge (``SwiftUI/View/onboardingFooterEdge()``).
public struct OnboardingScrollingPageLayout<Pinned: View, Content: View>: View {
	public let title: String
	public let message: String
	public let pinned: Pinned
	public let content: Content

	public init(
		title: String,
		message: String,
		@ViewBuilder pinned: () -> Pinned,
		@ViewBuilder content: () -> Content
	) {
		self.title = title
		self.message = message
		self.pinned = pinned()
		self.content = content()
	}

	public var body: some View {
		ScrollView {
			content
				.frame(maxWidth: .infinity)
				.padding(.horizontal, OnboardingPageMetrics.horizontal)
		}
		.scrollBounceBehavior(.basedOnSize)
		.scrollIndicators(.automatic)
		.onboardingFooterEdge()

		// Content is hidden under the title and the pinned row, so they stay readable, and fades
		// in over the header's last points instead of meeting it at a line.
		.arxScrollBar(
			background: Color(nsColor: .windowBackgroundColor),
			edgeStyle: .onboardingHeader,
			ramp: OnboardingPageMetrics.edgeRamp
		) {
			VStack(spacing: 0) {
				OnboardingPageHeader(title: title, message: message)
				pinned
			}
			.frame(maxWidth: .infinity)

			// The soft edge fades in here, below the header's text.
			.padding(.bottom, OnboardingPageMetrics.edgeRamp)
			.padding(.top, OnboardingPageMetrics.top)
			.padding(.horizontal, OnboardingPageMetrics.horizontal)
		}
	}
}

/// The import picker can acknowledge a completed sync in place of the wordmark.
public struct OnboardingTopBar: View {
	@Environment(\.isOnboardingCheck)
	private var isOnboardingCheck

	private let welcome: Bool
	private let status: String?

	public init(
		welcome: Bool,
		status: String? = nil
	) {
		self.welcome = welcome
		self.status = status
	}

	public var body: some View {
		ZStack {
			if let status {
				Label(status, systemImage: "checkmark.icloud")
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.padding(.horizontal, 92)
			} else if !welcome {
				HStack(spacing: 6) {
					ArxLogo().frame(width: 17, height: 16)
					Text(verbatim: ArxWordmark.text)
						.font(.arxWordmark(size: 19, weight: ArxWordmark.weights.upperBound))
						.offset(y: -2)
				}
				.foregroundStyle(.primary.opacity(0.74))
				.accessibilityHidden(true)
			}
		}
		.frame(maxWidth: .infinity)
		.frame(height: 58)
		.allowsHitTesting(false)
		.overlay(alignment: .topLeading) {
			if isOnboardingCheck {
				Label(String.localized(.appUI.onboarding.check.session), systemImage: "memorychip")
					.font(.caption.weight(.medium))
					.foregroundStyle(.secondary)
					.padding(.horizontal, 8)
					.frame(height: 22)
					.background(.quaternary.opacity(0.6), in: .capsule)
					.padding(.leading, 86)
					.padding(.top, 6)
					.help(String.localized(.appUI.onboarding.check.subtitle))
			}
		}
		.overlay(alignment: .topTrailing) {
			OnboardingSoundButton().padding(5)
		}
	}
}

public struct OnboardingSettingsHint: View {
	public init() {}

	public var body: some View {
		Label(String.localized(.appUI.onboarding.settingsHint), systemImage: "gear")
			.font(.system(size: 13, weight: .medium))
			.foregroundStyle(.secondary)
	}
}

public struct OnboardingPageHeader: View {
	public let title: String
	public let message: String

	public init(
		title: String,
		message: String
	) {
		self.title = title
		self.message = message
	}

	public var body: some View {
		VStack(spacing: 10) {
			Text(title)
				.font(.system(size: 31, weight: .semibold))
				.tracking(-0.8)
				.multilineTextAlignment(.center)
				.accessibilityAddTraits(.isHeader)

			Text(message)
				.font(.system(size: 15))
				.foregroundStyle(.primary.opacity(0.68))
				.lineSpacing(3)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

internal enum OnboardingPageMetrics {
	/// Leave room for the wordmark.
	internal static let top: CGFloat = 58
	internal static let horizontal: CGFloat = 40

	/// The empty space at the bottom of a scrolling page's header, where its soft edge eases out.
	internal static let edgeRamp: CGFloat = 16
}

/// Page progress: one segment per page, with the current one longer and highlighted.
public struct OnboardingProgress: View {
	public let count: Int
	public let current: Int

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	public init(
		count: Int,
		current: Int
	) {
		self.count = count
		self.current = current
	}

	public var body: some View {
		HStack(spacing: 6) {
			ForEach(0..<count, id: \.self) { index in
				let inactive: Double = index < current ? 0.4 : 0.15
				Capsule()
					.fill(.primary.opacity(index == current ? 0.75 : inactive))
					.frame(width: index == current ? 19 : 6, height: 6)
			}
		}
		.animation(reduceMotion ? nil : .smooth(duration: 0.3), value: current)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(localized: .appUI.onboarding.progress(current + 1, count)))
	}
}

/// Back on the left, progress in the center when it fits, and actions on the right.
///
/// The hint follows the same policy as the window's key monitor.
public struct OnboardingFooter: View {
	public let progress: (count: Int, current: Int)?
	public let back: (() -> Void)?
	public let skipTitle: String
	public let skip: (() -> Void)?
	public let primaryTitle: String?
	public let primary: (() -> Void)?
	public let isEnabled: Bool
	public let isPrimaryEnabled: Bool
	public var acceptsReturn: Bool
	public var showsSkipOnLeadingEdge: Bool
	public var reservesBrowserName: Bool

	@SwiftUI.State
	private var actionWidth: CGFloat = 0

	/// - Parameters:
	///   - skip: Skip, or `nil` when the page has nothing to skip.
	///   - isEnabled: `false` while the page waits on something, such as a system prompt.
	///   - isPrimaryEnabled: `false` while only the main action can't go ahead yet, such as an
	///     import with nothing to bring; Back and Skip still work.
	public init(
		progress: (count: Int, current: Int)?,
		back: (() -> Void)?,
		skipTitle: String,
		skip: (() -> Void)?,
		primaryTitle: String?,
		primary: (() -> Void)?,
		isEnabled: Bool = true,
		isPrimaryEnabled: Bool = true,
		acceptsReturn: Bool = false,
		showsSkipOnLeadingEdge: Bool = false
	) {
		self.progress = progress
		self.back = back
		self.skipTitle = skipTitle
		self.skip = skip
		self.primaryTitle = primaryTitle
		self.primary = primary
		self.isEnabled = isEnabled
		self.isPrimaryEnabled = isPrimaryEnabled
		self.acceptsReturn = acceptsReturn
		self.showsSkipOnLeadingEdge = showsSkipOnLeadingEdge
		self.reservesBrowserName = false
	}

	public var body: some View {
		HStack(spacing: 12) {
			if let skip, showsSkipOnLeadingEdge {
				OnboardingSecondaryButton(skipTitle, action: skip)
			} else if let back {
				OnboardingBackButton(action: back)
					.transition(.opacity.combined(with: .scale(scale: 0.8)))
			}

			Spacer(minLength: 12)

			HStack(spacing: 10) {
				if let skip, !showsSkipOnLeadingEdge {
					OnboardingSecondaryButton(skipTitle, action: skip)
				}

				if let primaryTitle, let primary {
					OnboardingPrimaryButton(
						primaryTitle,
						acceptsReturn: acceptsReturn,
						reservesBrowserName: reservesBrowserName,
						action: primary
					)
					.disabled(!isPrimaryEnabled)
				}
			}
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actionWidth = $0 }
		}

		.overlay {
			if let progress {
				GeometryReader { geometry in
					let width: CGFloat = .init(progress.count * 12 + 10)
					if (geometry.size.width - width) / 2 > actionWidth + 12 {
						OnboardingProgress(count: progress.count, current: progress.current)
							.frame(maxWidth: .infinity, maxHeight: .infinity)
					}
				}
				.allowsHitTesting(false)
			}
		}

		.frame(minHeight: 34)

		// Back leaves once going back no longer makes sense, as after an import.
		.animation(.smooth(duration: 0.3), value: back == nil)
		.arxControlState(.init(isFocused: false))
		.disabled(!isEnabled)
		.padding(.horizontal, 28)
		.frame(minHeight: 85)
	}
}

/// Show Return only when it invokes the primary action.
public struct OnboardingPrimaryButton: View {
	private let title: String
	private let acceptsReturn: Bool
	private let reservesBrowserName: Bool
	private let action: () -> Void

	public init(
		_ title: String,
		acceptsReturn: Bool = false,
		reservesBrowserName: Bool = false,
		action: @escaping () -> Void
	) {
		self.title = title
		self.reservesBrowserName = reservesBrowserName
		self.acceptsReturn = acceptsReturn
		self.action = action
	}

	public var body: some View {
		Button(action: action) {
			HStack(spacing: 13) {
				Text(title)
					.font(.system(size: 14, weight: .semibold))
					.frame(minWidth: reservesBrowserName ? 140 : nil, alignment: .leading)
					.contentTransition(.identity)
				Text(verbatim: acceptsReturn ? "↩" : "⌘ ↩")
					.font(.system(size: 12, weight: .medium))
					.fixedSize()
					.padding(.horizontal, 5)
					.padding(.vertical, 2)
					.background(.white.opacity(0.17), in: .rect(cornerRadius: 5))
					.accessibilityHidden(true)
			}
		}
		.buttonStyle(.arx(.primary, size: OnboardingButtonMetrics.size))
		.focusEffectDisabled()
	}
}

/// A quiet action beside the main one, such as Skip Setup, Skip Tour or Start Fresh: a plain Arx
/// button with secondary text that only fills while hovered or pressed.
public struct OnboardingSecondaryButton: View {
	private let title: String
	private let action: () -> Void

	public init(
		_ title: String,
		action: @escaping () -> Void
	) {
		self.title = title
		self.action = action
	}

	public var body: some View {
		Button(title, action: action)
			.buttonStyle(.arx(.plain, size: OnboardingButtonMetrics.size))
			.focusEffectDisabled()
	}
}

/// Back uses the same treatment as the other secondary actions.
public struct OnboardingBackButton: View {
	private let action: () -> Void

	public init(action: @escaping () -> Void) {
		self.action = action
	}

	public var body: some View {
		Button(action: action) {
			Label(String.localized(.appUI.onboarding.back), systemImage: "chevron.left")
		}
		.buttonStyle(.arx(.plain, size: OnboardingButtonMetrics.size))
		.focusEffectDisabled()
		.keyboardShortcut("[", modifiers: .command)
		.accessibilityLabel(Text(localized: .appUI.onboarding.back))
		.help(String.localized(.appUI.onboarding.back))
	}
}

internal enum OnboardingButtonMetrics {
	/// The guide's buttons share a modal's larger frame.
	internal static let size: ArxControlSize = ArxModalMetrics.buttonSize
}

// MARK: - Footer edge

/// How strongly the footer's soft edge shows: 0 while nothing scrolls under the footer, 1 once
/// a page's scrolling content reaches a fade's height under it. Set with
/// ``SwiftUI/View/onboardingFooterEdge()``.
public struct OnboardingFooterEdgeKey: PreferenceKey {
	public static let defaultValue: CGFloat = 0

	public static func reduce(
		value: inout CGFloat,
		nextValue: () -> CGFloat
	) {
		value = max(value, nextValue())
	}
}

extension View {
	/// Reports how much of this scroll view's content is under the onboarding footer, so the
	/// footer's soft edge (``OnboardingFooterEdge``) shows over it.
	public func onboardingFooterEdge() -> some View {
		modifier(OnboardingFooterEdgeTracking())
	}
}

private struct OnboardingFooterEdgeTracking: ViewModifier {
	@SwiftUI.State
	private var hiddenBelow: CGFloat = 0

	internal func body(content: Content) -> some View {
		content
			.onScrollGeometryChange(for: CGFloat.self) { geometry in

				// Content past the footer's top edge, which is the scroll view's bottom inset.
				geometry.contentSize.height - (geometry.visibleRect.maxY - geometry.contentInsets.bottom)
			} action: { _, hidden in
				hiddenBelow = hidden
			}
			.preference(
				key: OnboardingFooterEdgeKey.self,
				value: ArxScrollEdgeFade.opacity(scrolledBy: hiddenBelow)
			)
	}
}

/// Arx's progressive soft edge behind the onboarding footer, from the window's bottom up past
/// the footer: content scrolling under it is blurred and veiled most at the bottom.
public struct OnboardingFooterEdge: View {
	/// The button row, its padding and a short fade above it.
	public static let height: CGFloat = 90

	public let reveal: CGFloat

	public init(reveal: CGFloat) {
		self.reveal = reveal
	}

	public var body: some View {
		ArxProgressiveEdge(
			background: Color(nsColor: .windowBackgroundColor),
			edge: .bottom,
			ramp: 14
		)
			.frame(height: Self.height)
			.opacity(reveal)
	}
}

extension ArxProgressiveEdge.Style {
	/// Under an onboarding page's header: an opaque veil under its text, easing out over the
	/// layout's ramp, with the standard blur where it does (DEV-1300).
	internal static let onboardingHeader: Self = .init(
		radius: 2,
		plateau: 0.55,
		veilTop: 1,
		veilPlateau: 1,
		veilLate: 1,
		translucentVeil: 0.1
	)
}
