import BrowserCore
import SwiftUI

/// Status of the real default-browser request under the incoming links.
///
/// Make Default and Not Now are in the footer, which the onboarding window draws.
public struct OnboardingDefaultBrowserPage: View {
	/// What the line under the illustration says.
	public enum Note: Equatable, Sendable {
		/// Not checked yet, or it can't be read; the line stays empty.
		case none

		case isDefault

		/// Another app opens links, named when macOS reports it.
		case otherBrowser(String?)

		/// The person declined macOS's confirmation.
		case declined
	}

	public let note: Note
	public let hasAppeared: Bool

	/// - Parameters:
	///   - hasAppeared: Starts the illustration in its final state, for snapshots.
	public init(
		note: Note,
		hasAppeared: Bool = false
	) {
		self.note = note
		self.hasAppeared = hasAppeared
	}

	public var body: some View {
		OnboardingPageLayout(
			title: OnboardingStep.defaultBrowser.headline,
			message: OnboardingStep.defaultBrowser.message
		) {
			VStack(spacing: 16) {
				OnboardingLinkPaths()
				noteLine
			}
		}
		.onChange(of: note) { _, note in
			guard note == .isDefault || note == .declined else { return }

			AccessibilityNotification.Announcement(noteText(note)).post()
		}
	}

	@ViewBuilder
	public var noteLine: some View {
		Group {
			switch note {
			case .isDefault:
				Label {
					Text(noteText(note))
				} icon: {
					Image(systemName: "checkmark.circle.fill")
						.foregroundStyle(.green)
				}

			case .none:
				// Keeps the line's height, so the page doesn't move once it's checked.
				Text(verbatim: " ")
					.accessibilityHidden(true)

			case .otherBrowser, .declined:
				Text(noteText(note))
			}
		}
		.font(.callout)
		.foregroundStyle(.secondary)
		.multilineTextAlignment(.center)
		.fixedSize(horizontal: false, vertical: true)
	}

	private func noteText(_ note: Note) -> String {
		switch note {
		case .none:
			""

		case .isDefault:
			String.localized(.appUI.onboarding.defaultBrowser.isDefault)

		case let .otherBrowser(name?):
			String.localized(.appUI.onboarding.defaultBrowser.current(name))

		case .otherBrowser(nil):
			String.localized(.appUI.onboarding.defaultBrowser.currentUnknown)

		case .declined:
			String.localized(.appUI.onboarding.defaultBrowser.declined)
		}
	}
}
