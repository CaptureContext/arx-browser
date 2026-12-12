import AppKit
import BrowserCore
import SwiftUI

/// The same browser stays in place from the sidebar exercise to the two-pane result.
internal struct TourTabPractice: View {
	private let tabs: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	@SwiftUI.State
	private var paneID: UUID = .init()

	@Environment(\.colorScheme)
	private var scheme

	internal init(
		tabs: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.tabs = tabs
		self.motion = motion
		self.send = send
	}

	private var split: Bool { tabs.activePair != nil }
	private var peeking: Bool { tabs.peeking }
	private var paper: Color {
		scheme == .dark ? Color(
			red: 0.087,
			green: 0.105,
			blue: 0.135
		) : Color(
			red: 0.98,
			green: 0.988,
			blue: 1
		)
	}

	private var heading: String { tabs.instruction.title }

	private var detail: String {
		if tabs.corrections > 0 && tabs.canPeek { return String.localized(.appUI.onboarding.tour.tabs.correction) }
		return tabs.instruction.detail
	}

	internal var body: some View {
		GeometryReader { proxy in
			let width = min(900, max(730, proxy.size.width - 92))
			let height = min(456, max(350, proxy.size.height - 114))
			VStack(spacing: 24) {
				VStack(spacing: 8) {
					Text(heading)
						.font(.system(size: 30, weight: .semibold))
						.tracking(-0.75)
					Text(detail)
						.font(.system(size: 15))
						.foregroundStyle(.primary.opacity(0.73))
						.sidebarResetShake([.tab(paneID): tabs.corrections])
				}
				.multilineTextAlignment(.center)
				.contentTransition(.opacity)
				.accessibilityElement(children: .combine)
				canvas(width: width, height: height)
			}
			.frame(width: proxy.size.width, height: proxy.size.height)
		}
		.sidebarDragPreviewHost()
		.animation(motion ? .smooth(duration: 0.18) : nil, value: tabs)
		.animation(motion ? .smooth(duration: 0.34) : nil, value: tabs.pinned)
		.animation(motion ? .smooth(duration: 0.34) : nil, value: tabs.sidebar)
		.animation(motion ? .smooth(duration: 0.34) : nil, value: tabs.activePair)
		.transaction { if !motion { $0.disablesAnimations = true } }
	}

	private var tracker: some View {
		Group {
			HStack(spacing: 7) {
				Text(localized: .appUI.onboarding.tour.sample.page.status)
					.padding(.horizontal, 8).padding(.vertical, 4)
					.foregroundStyle(SidebarTint.orange.color)
					.background(SidebarTint.orange.color.opacity(0.14), in: Capsule())
				Text(localized: .appUI.onboarding.tour.sample.page.label)
					.padding(.horizontal, 8).padding(.vertical, 4)
					.foregroundStyle(SidebarTint.lavender.color)
					.background(SidebarTint.lavender.color.opacity(0.14), in: Capsule())
			}
			.font(.system(size: 11, weight: .semibold))
			Text(localized: .appUI.onboarding.tour.sample.page.body)
				.foregroundStyle(BrowserTheme.text.opacity(0.86))
			Text(localized: .appUI.onboarding.tour.sample.page.link)
				.font(.system(size: split ? 13 : 14, weight: .medium))
				.underline()
				.foregroundStyle(
					scheme == .dark ? Color(
						red:0.51,
						green:0.76,
						blue:1
					) : Color(
						red:0.07,
						green:0.30,
						blue:0.78
					)
				)
				.padding(.horizontal, 8)
				.frame(height: 30)
				.overlay {
					if tabs.canPeek {
						if tabs.guideStep == .peek { GuideTarget(motion: motion, radius: 8) }
						PeekLink(open: { send(.peek) }, correct: correctClick)
					}
				}
				.offset(x: -8)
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

	private var sampleChooser: some View {
		VStack(alignment: .leading, spacing: 8) {
			ForEach(TourPractice.Tab.allCases, id: \.self) { tab in
				Button {
					send(.select(tab))
				} label: {
					HStack {
						Text(verbatim: tab.item.title)
						Spacer()
						Image(systemName: "arrow.up.right")
					}
					.frame(width: 225)
				}
				.buttonStyle(.arx(.secondary, size: .large))
				.focusEffectDisabled()
				.overlay {
					if tabs.guideStep == .choose && tab == .sidebarWidth && !tabs.tabs.contains(tab) {
						GuideTarget(motion: motion)
					}
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private var peekControls: some View {
		VStack(spacing: BrowserMetrics.Peek.Control.spacing) {
			Button(action: dismissPeek) { Image(systemName: "xmark") }
				.buttonStyle(BrowserPeekControlStyle(hint: String.localized(.appUI.peek.close)))
				.accessibilityLabel(String.localized(.appUI.peek.close))
				.keyboardShortcut(.cancelAction)
			Button { send(.split) } label: {
				Image(systemName: BrowserCommand.newSplit.symbol)
			}
			.buttonStyle(BrowserPeekControlStyle(hint: String.localized(.appUI.automation.openSplit)))
			.overlay { GuideTarget(motion: motion, radius: 13) }
			.accessibilityLabel(String.localized(.appUI.automation.openSplit))
			.keyboardShortcut(KeyboardShortcut("=", modifiers: [.control, .shift]))
		}
		.focusEffectDisabled()
	}

	private var separateButton: some View {
		Button { send(.separate) } label: {
			Image(systemName: "xmark").frame(width: 24, height: 24)
		}
		.buttonStyle(.arx(.plain))
		.focusEffectDisabled()
		.overlay { if tabs.guideStep == .separate { GuideTarget(motion: motion, radius: 8) } }
		.accessibilityLabel(String.localized(.appUI.onboarding.tour.tabs.closeSplit))
		.help(String.localized(.appUI.onboarding.tour.tabs.closeSplit))
		.padding(.trailing, 6)
		.padding(.top, 3)
	}

	private func canvas(
		width: CGFloat,
		height: CGFloat
	) -> some View {
		let inset = SampleWindowChrome.inset
		let sidebar = (width * 0.295).rounded()
		let leading = tabs.sidebarHidden ? inset : sidebar
		let top = tabs.sidebarHidden ? BrowserMetrics.Toolbar.height + inset : inset
		let page = CGRect(
			x: leading,
			y: top,
			width: width - leading - inset,
			height: height - top - inset
		)
		let half = (page.width - inset) / 2
		let source = CGRect(
			x: page.minX,
			y: page.minY,
			width: split ? half : page.width,
			height: page.height
		)
		let peekFrame = BrowserMetrics.Peek.frame(inPane: page)
		let peekWidth = peekFrame.width - BrowserMetrics.Peek.Control.size - BrowserMetrics.Peek.controlsSpacing
		let right = split
		? CGRect(
			x: page.maxX - half,
			y: page.minY,
			width: half,
			height: page.height
		)
		: CGRect(
			x: peekFrame.minX,
			y: peekFrame.minY,
			width: peekWidth,
			height: peekFrame.height
		)
		return ZStack(alignment: .topLeading) {
			TourPracticeSidebar(
				tabs: tabs,
				motion: motion,
				send: send
			)
				.frame(width: sidebar, height: height)
				.offset(x: tabs.sidebarHidden ? -sidebar : 0)
				.allowsHitTesting(!tabs.sidebarHidden)
				.accessibilityHidden(tabs.sidebarHidden)
				.frame(
					width: width,
					height: height,
					alignment: .leading
				)
				.overlay(alignment: .topLeading) {
					TabGuideToolbar(
						tabs: tabs,
						motion: motion,
						send: send
					)
						.frame(width: sidebar)
				}
				.modifier(SampleWindowChrome(tint: ChromeTint(hue: 210, intensity: 0.33)))

			pane(tabs.activePair?.left ?? tabs.selected, frame: source)
				.browserRecedesBehindPeek(paneID: paneID, tabID: nil)
				.environment(
					\.browserRecedingPage,
					peeking ? BrowserRecedingPage(paneID: paneID, tabID: nil) : nil
				)
				.overlay {
					if peeking {
						Color.clear.contentShape(.rect).onTapGesture(perform: dismissPeek)
					} else if split { focusTarget(right: false) }
				}
				.overlay { focusRing(tabs.leftFocused) }
				.offset(x: source.minX, y: source.minY)

			if peeking || split {
				pane(tabs.activePair?.right ?? .peekSpec, frame: right)
					.shadow(
						color: .black.opacity(peeking ? 0.22 : 0),
						radius: 16,
						y: 7
					)
					.overlay { if split { focusTarget(right: true) } }
					.overlay { focusRing(!tabs.leftFocused) }
					.overlay(alignment: .topTrailing) { if split { separateButton } }
					.offset(x: right.minX, y: right.minY)
					.transition(.scale(
						scale: peeking ? BrowserMetrics.Peek.originScale : 0.98,
						anchor: peeking ? .leading : .center
					).combined(with: .opacity))
			}

			if peeking {
				peekControls
					.offset(x: right.maxX + BrowserMetrics.Peek.controlsSpacing, y: right.minY + 18)
					.transition(.opacity)
			}
		}
		.frame(
			width: width,
			height: height,
			alignment: .topLeading
		)
	}

	private func pane(
		_ tab: TourPractice.Tab?,
		frame: CGRect
	) -> some View {
		VStack(spacing: 0) {
			if let tab {
				if split {
					Text(verbatim: tab.host)
						.font(.system(size: 11, weight: .medium))
						.foregroundStyle(BrowserTheme.secondary)
						.frame(height: 32)
				}
				contents(of: tab)
					.id(tab)
					.transition(.opacity)
			} else {
				sampleChooser
			}
		}
		.frame(
			width: frame.width,
			height: frame.height,
			alignment: .topLeading
		)
		.background(paper)
		.browserPageCard(cornerRadius: SampleWindowChrome.pageRadius)
	}

	/// Keep the tour's localized task and document text. Their original
	/// snapshots have a fixed-size card and cannot reflow into arbitrary panes.
	private func contents(of tab: TourPractice.Tab) -> some View {
		VStack(alignment: .leading, spacing: split ? 10 : 14) {
			if !split {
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
			}
			Text(verbatim: tab.item.title)
				.font(.system(size: split ? 21 : 26, weight: .semibold))
				.tracking(-0.5)
			switch tab {
			case .sidebarWidth:
				tracker

			case .peekSpec:
				Text(localized: .appUI.onboarding.tour.sample.peek.body1)
				Text(localized: .appUI.onboarding.tour.sample.peek.body2)

			case .pullRequests:
				ForEach(
					[String.localized(.appUI.onboarding.tour.tabs.width), String.localized(.appUI.onboarding.tour.tabs.shortcut), String.localized(.appUI.onboarding.tour.tabs.animation)],
					id: \.self
				) { change in
					Label(change, systemImage: "arrow.triangle.pull")
				}

			case .plan:
				Text(localized: .appUI.onboarding.defaultBrowser.sample.summary)
				Label {
					Text(localized: .appUI.onboarding.defaultBrowser.sample.item1)
				} icon: { Image(systemName: "checkmark.circle") }
				Label {
					Text(localized: .appUI.onboarding.defaultBrowser.sample.item2)
				} icon: { Image(systemName: "circle") }
				Label {
					Text(localized: .appUI.onboarding.defaultBrowser.sample.item3)
				} icon: { Image(systemName: "circle") }
			}
			if tab != .sidebarWidth && !split && !peeking && !tabs.tabs.contains(.sidebarWidth) {
				Button(String.localized(.appUI.onboarding.tour.tabs.openWidth)) { send(.select(.sidebarWidth)) }
					.buttonStyle(.arx(.secondary))
					.overlay { if tabs.guideStep == .choose { GuideTarget(motion: motion) } }
					.padding(.top, 8)
			}
		}
		.font(.system(size: split ? 13 : 14))
		.foregroundStyle(BrowserTheme.text)
		.lineSpacing(2)
		.padding(.horizontal, split ? 20 : 32)
		.padding(.top, split ? 10 : 29)
		.frame(
			maxWidth: .infinity,
			maxHeight: .infinity,
			alignment: .topLeading
		)
		.focusEffectDisabled()
	}

	private func focusTarget(right: Bool) -> some View {
		let selected = tabs.leftFocused != right
		return Button {
			guard let pair = tabs.activePair else { return }
			send(.select(right ? pair.right : pair.left))
		} label: {
			Color.clear.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focusEffectDisabled()
		.keyboardShortcut(selected ? nil : KeyboardShortcut("]", modifiers: [.control, .shift]))
		.accessibilityLabel(
			right ? String.localized(.appUI.onboarding.tour.tabs.focusRight) : String.localized(.appUI.onboarding.tour.tabs.focusLeft)
		)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	private func focusRing(_ focused: Bool) -> some View {
		RoundedRectangle(cornerRadius: SampleWindowChrome.pageRadius, style: .continuous)
			.strokeBorder(.blue, lineWidth: 2)
			.opacity(split && focused ? 1 : 0)
			.allowsHitTesting(false)
	}

	private func dismissPeek() {
		send(.dismiss)
	}

	private func correctClick() {
		guard tabs.canPeek else { return }
		send(.incorrectClick)
		AccessibilityNotification.Announcement(String.localized(.appUI.onboarding.tour.tabs.announce)).post()
	}
}

/// Only the bounds of the sample link handle pointer events. AppKit supplies
/// genuine stage-two pressure, independently of how long a click lasts.
private struct PeekLink: NSViewRepresentable {
	internal let open: () -> Void
	internal let correct: () -> Void

	internal func makeNSView(context: Context) -> LinkView {
		let view = LinkView()
		view.pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepClick)
		view.setAccessibilityElement(true)
		view.setAccessibilityRole(.link)
		view.setAccessibilityLabel(String.localized(.appUI.onboarding.tour.sample.page.link))
		view.setAccessibilityHelp(String.localized(.appUI.onboarding.tour.tabs.peekHelp))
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

		internal override func accessibilityPerformPress() -> Bool {
			open()
			return true
		}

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
