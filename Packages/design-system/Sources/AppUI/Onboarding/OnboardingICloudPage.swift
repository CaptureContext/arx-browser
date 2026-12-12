import BrowserCore
import SwiftUI

/// Arx's first connection, including live first-fetch stages and the restored workspace.
public struct OnboardingICloudPage: View {
	/// What the line under the illustration says.
	public enum Status: Hashable, Sendable {
		case checking
		case none

		/// The first fetch is running, on this part once it's known.
		case syncing(Stage?)

		/// The first fetch is taking a while.
		case slow(Stage?)

		/// Sync couldn't turn on, a fetch failed, or iCloud can't be reached (`nil`).
		case failed(String?)

		/// iCloud's workspace is here.
		case adopted

		/// iCloud had nothing: this Mac's starts it.
		case empty

		/// Sync goes on in the background.
		case continuedWithoutWaiting

		/// Not now.
		case notNow
	}

	/// The part of the workspace being fetched.
	public enum Stage: Hashable, Sendable {
		case organization
		case preferences
		case history
		case archive
	}

	public let status: Status
	public let stages: [Stage]

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	public init(
		status: Status,
		stages: [Stage] = []
	) {
		self.status = status
		self.stages = stages
	}

	public var body: some View {
		GeometryReader { geometry in
			let size: CGSize = OnboardingICloudIllustration.size
			let scale: CGFloat = geometry.size.height < 530 ? 0.76 : 1
			VStack(spacing: 14) {
				OnboardingICloudIllustration(phase: illustrationPhase)
					.frame(width: size.width, height: size.height)
					.scaleEffect(scale)
					.frame(width: size.width * scale, height: size.height * scale)
				OnboardingPageHeader(title: title, message: message)
					.frame(maxWidth: 470)
					.id(status)
					.transition(.blurReplace(.downUp))
				indicator
					.frame(height: 26)
			}
			.padding(.horizontal, 36)
			.padding(.top, 58)
			.frame(width: geometry.size.width, height: geometry.size.height)
			.animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: status)
		}
		.onChange(of: status) {
			AccessibilityNotification.Announcement(message).post()
		}
	}

	private var illustrationPhase: OnboardingICloudIllustration.Phase {
		switch status {
		case .checking, .none, .failed, .notNow: .ready
		case .syncing, .slow, .continuedWithoutWaiting: .syncing
		case .adopted, .empty: .done
		}
	}

	private var title: String {
		switch status {
		case .syncing, .slow: String.localized(.appUI.onboarding.iCloud.syncingTitle)
		case .failed: String.localized(.appUI.onboarding.iCloud.errorTitle)
		case .adopted: String.localized(.appUI.onboarding.iCloud.restoredTitle)
		default: OnboardingStep.iCloud.headline
		}
	}

	private var message: String {
		switch status {
		case .checking: String.localized(.appUI.onboarding.iCloud.checking)
		case .none: OnboardingStep.iCloud.message
		case let .syncing(stage): Self.stageText(stage)
		case let .slow(stage): String.localized(.appUI.onboarding.iCloud.slow(Self.stageText(stage)))
		case .failed: String.localized(.appUI.onboarding.iCloud.errorHint)
		case .adopted: String.localized(.appUI.onboarding.iCloud.restoredDetail)
		case .empty: String.localized(.appUI.onboarding.iCloud.empty)
		case .continuedWithoutWaiting: String.localized(.appUI.onboarding.iCloud.inBackground)
		case .notNow: String.localized(.appUI.onboarding.iCloud.notNowNote)
		}
	}

	/// The first fetch reports category boundaries, never a byte count. Only mark
	/// earlier stages complete when the service has begun the next one.
	@ViewBuilder
	private var indicator: some View {
		switch status {
		case .none:
			OnboardingSettingsHint()
		case .failed:
			Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
		case .adopted, .empty:
			// The illustration already confirms success on the receiving Mac.
			Color.clear
		case .checking:
			ProgressView().controlSize(.small)
		case let .syncing(stage), let .slow(stage):
			HStack(spacing: 8) {
				if let stage, let current = stages.firstIndex(of: stage) {
					ForEach(stages.indices, id: \.self) { index in
						Capsule()
							.fill(index < current ? Color.accentColor : Color.secondary.opacity(0.18))
							.frame(width: 46, height: 5)
							.overlay {
								if index == current {
									ProgressView()
										.progressViewStyle(.linear)
										.clipShape(Capsule())
								}
							}
					}
				} else {
					ProgressView().controlSize(.small)
				}
			}
			.accessibilityHidden(true)
		case .continuedWithoutWaiting, .notNow:
			EmptyView()
		}
	}

	private static func stageText(_ stage: Stage?) -> String {
		switch stage {
		case nil: String.localized(.appUI.onboarding.iCloud.connecting)
		case .organization: String.localized(.appUI.onboarding.iCloud.fetchingOrganization)
		case .preferences: String.localized(.appUI.onboarding.iCloud.fetchingPreferences)
		case .history: String.localized(.appUI.onboarding.iCloud.fetchingHistory)
		case .archive: String.localized(.appUI.onboarding.iCloud.fetchingArchive)
		}
	}
}

/// Keep the service's reason in a dismissible sheet. The page underneath still
/// offers both actions after dismissal.
public struct OnboardingSyncFailure: View {
	private let message: String?
	private let dismiss: () -> Void
	private let proceed: () -> Void
	private let retry: () -> Void

	public init(
		message: String?,
		dismiss: @escaping () -> Void,
		proceed: @escaping () -> Void,
		retry: @escaping () -> Void
	) {
		self.message = message
		self.dismiss = dismiss
		self.proceed = proceed
		self.retry = retry
	}

	public var body: some View {
		ArxModalScaffold {
			ArxHeaderBar(
				icon: .init(systemImage: "exclamationmark.icloud", tint: .orange),
				title: String.localized(.appUI.onboarding.iCloud.errorTitle),
				close: dismiss
			)
		} content: {
			VStack(alignment: .leading, spacing: 10) {
				if let message {
					Text(localized: .appUI.onboarding.iCloud.failed(message))
				} else {
					Text(localized: .appUI.onboarding.iCloud.unreachable)
				}
				Text(localized: .appUI.onboarding.iCloud.errorHint)
					.foregroundStyle(.secondary)
			}
			.fixedSize(horizontal: false, vertical: true)
		} footer: {
			HStack(spacing: ArxModalMetrics.buttonSpacing) {
				Spacer(minLength: 0)
				OnboardingSecondaryButton(
					String.localized(.appUI.onboarding.iCloud.continueWithoutWaiting),
					action: proceed
				)
				OnboardingPrimaryButton(String.localized(.appUI.onboarding.iCloud.tryAgain), action: retry)
					.keyboardShortcut(.return, modifiers: .command)
			}
		}
		.frame(width: 530, height: 208)
	}
}
