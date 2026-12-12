import AppKit
import SwiftUI

/// A reflowable version of the demo document for working in narrow panes.
internal struct TourPracticeDocument: View {
	private let tab: TourSample.Tab
	private let compact: Bool
	private let canPeek: Bool
	private let canRestore: Bool
	private let send: (TourPractice.Action) -> Void

	@Environment(\.colorScheme)
	private var scheme

	internal init(
		tab: TourSample.Tab,
		compact: Bool,
		canPeek: Bool,
		canRestore: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.tab = tab
		self.compact = compact
		self.canPeek = canPeek
		self.canRestore = canRestore
		self.send = send
	}

	internal var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: compact ? 10 : 14) {
				HStack(spacing: 6) {
					if tab == .sidebarWidth {
						Image(systemName: "square.grid.2x2")
						Text(localized: .appUI.onboarding.tour.sample.page.breadcrumb)
					} else {
						Image(systemName: tab == .pullRequests ? "chevron.left.forwardslash.chevron.right" : "doc.text")
						Text(verbatim: tab.host)
					}
				}
				.font(.system(size: 12, weight: .medium))
				.foregroundStyle(BrowserTheme.secondary)
				Text(verbatim: tab.item.title)
					.font(.system(size: compact ? 21 : 26, weight: .semibold))
					.tracking(-0.5)
				switch tab {
				case .sidebarWidth:
					tracker
				case .peekSpec:
					Text(localized: .appUI.onboarding.tour.sample.peek.body1)
					Text(localized: .appUI.onboarding.tour.sample.peek.body2)
				case .pullRequests:
					changes
				case .plan:
					Text(localized: .appUI.onboarding.defaultBrowser.sample.summary)
					changes
				}
				if canRestore {
					Button(TourSample.Tab.sidebarWidth.item.title) { send(.select(.sidebarWidth)) }
						.buttonStyle(.arx(.secondary))
						.tourTarget(true)
						.padding(.top, 8)
				}
			}
			.font(.system(size: compact ? 13 : 14))
			.foregroundStyle(BrowserTheme.text)
			.lineSpacing(2)
			.padding(compact ? 20 : 30)
			.frame(maxWidth: .infinity, alignment: .topLeading)
		}
		.scrollBounceBehavior(.basedOnSize)
		.focusEffectDisabled()
	}

	private var changes: some View {
		VStack(alignment: .leading, spacing: 12) {
			Label {
				Text(localized: .appUI.onboarding.defaultBrowser.sample.item1)
			} icon: {
				Image(systemName: tab == .plan ? "checkmark.circle" : "arrow.triangle.pull")
			}
			Label {
				Text(localized: .appUI.onboarding.defaultBrowser.sample.item2)
			} icon: {
				Image(systemName: tab == .plan ? "circle" : "arrow.triangle.pull")
			}
			Label {
				Text(localized: .appUI.onboarding.defaultBrowser.sample.item3)
			} icon: {
				Image(systemName: tab == .plan ? "circle" : "arrow.triangle.pull")
			}
		}
	}

	private var tracker: some View {
		Group {
			HStack(spacing: 7) {
				Text(localized: .appUI.onboarding.tour.sample.page.status)
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.foregroundStyle(SidebarTint.orange.color)
					.background(SidebarTint.orange.color.opacity(0.14), in: .capsule)
				Text(localized: .appUI.onboarding.tour.sample.page.label)
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.foregroundStyle(SidebarTint.lavender.color)
					.background(SidebarTint.lavender.color.opacity(0.14), in: .capsule)
			}
			.font(.system(size: 11, weight: .semibold))
			Text(localized: .appUI.onboarding.tour.sample.page.body)
				.foregroundStyle(BrowserTheme.text.opacity(0.86))
			if canPeek {
				Button {
					send(.peek)
				} label: {
					Text(localized: .appUI.onboarding.tour.sample.page.link)
						.font(.system(size: compact ? 13 : 14, weight: .medium))
						.underline()
						.foregroundStyle(Color.tourLink(in: scheme))
						.padding(.horizontal, 8)
						.frame(minHeight: 30)
				}
				.buttonStyle(.plain)
				.accessibilityAddTraits(.isLink)
				.accessibilityHint(String.localized(.appUI.onboarding.tour.practice.link))
				.tourTarget(true)
				.overlay {
					TourPeekLink {
						send(.peek)
					} correct: {
						send(.incorrectClick)
					}
					.accessibilityHidden(true)
				}
				.offset(x: -8)
			}
			VStack(alignment: .leading, spacing: 6) {
				Text(localized: .appUI.onboarding.tour.sample.page.activity)
					.fontWeight(.semibold)
					.foregroundStyle(BrowserTheme.text)
				Text(localized: .appUI.onboarding.tour.sample.page.activity1)
				Text(localized: .appUI.onboarding.tour.sample.page.activity2)
			}
			.font(.system(size: 12))
			.foregroundStyle(BrowserTheme.secondary)
		}
		.environment(\.browserAccentIsEnabled, true)
	}
}

extension View {
	internal func tourPaper() -> some View {
		background(TourPaper())
	}
}

private struct TourPaper: View {
	@Environment(\.colorScheme)
	private var scheme

	internal var body: some View {
		if scheme == .dark {
			Color(
				red: 0.087,
				green: 0.105,
				blue: 0.135
			)
		} else {
			Color(
				red: 0.98,
				green: 0.988,
				blue: 1
			)
		}
	}
}

/// Only the bounds of the sample link handle pointer events. AppKit supplies
/// genuine stage-two pressure, independently of how long a click lasts.
private struct TourPeekLink: NSViewRepresentable {
	internal let open: () -> Void
	internal let correct: () -> Void

	internal func makeNSView(context: Context) -> LinkView {
		let view = LinkView()
		view.pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepClick)
		view.setAccessibilityElement(false)
		return view
	}

	internal func updateNSView(
		_ view: LinkView,
		context: Context
	) {
		view.open = open
		view.correct = correct
	}

	internal final class LinkView: NSView {
		internal var open: () -> Void = {}
		internal var correct: () -> Void = {}
		private var trackingClick: Bool = false
		private var shiftClick: Bool = false

		internal override func resetCursorRects() {
			addCursorRect(bounds, cursor: .pointingHand)
		}

		internal override func mouseDown(with event: NSEvent) {
			trackingClick = contains(event)
			shiftClick = event.modifierFlags.intersection([.command, .control, .option, .shift]) == .shift
		}

		internal override func mouseDragged(with event: NSEvent) {
			if !contains(event) { trackingClick = false }
		}

		internal override func pressureChange(with event: NSEvent) {
			guard
				trackingClick,
				event.type == .pressure,
				event.stage == 2,
				contains(event)
			else { return }
			trackingClick = false
			open()
		}

		internal override func mouseUp(with event: NSEvent) {
			guard trackingClick else { return }
			trackingClick = false
			guard contains(event) else { return }
			if shiftClick { open() } else { correct() }
		}

		private func contains(_ event: NSEvent) -> Bool {
			bounds.contains(convert(event.locationInWindow, from: nil))
		}
	}
}

extension Color {
	/// Contrast for the sample web content, independent of the browser's chrome tint.
	internal static func tourLink(in scheme: ColorScheme) -> Color {
		scheme == .dark
		? Color(
			red: 0.64,
			green: 0.79,
			blue: 1
		)
		: Color(
			red: 0.07,
			green: 0.30,
			blue: 0.78
		)
	}
}
