import BrowserCore
import SwiftUI

/// Live exercises share the demos' sample content. Only the current lesson
/// receives key equivalents, including while a page transition is underway.
internal struct TourExercise: View {
	internal let demo: TourDemo
	internal let practice: TourPractice
	internal let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var playing: Bool

	internal init(
		demo: TourDemo,
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.practice = practice
		self.send = send
		self._playing = .init(initialValue: true)
	}

	internal var body: some View {
		VStack(spacing: 20) {
			VStack(spacing: 8) {
				Text(verbatim: title)
					.font(.system(size: 30, weight: .semibold))
					.tracking(-0.8)
					.accessibilityAddTraits(.isHeader)
				HStack(spacing: 7) {
					if practice.completed && !practice.watching && !practice.commandVisible && !practice.choosingProfile {
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(.green)
							.accessibilityLabel(String.localized(.appUI.common.done))
					}
					Text(verbatim: message)
						.fixedSize(horizontal: false, vertical: true)
					if practice.commandVisible && !practice.watching {
						ChromeKeyHint("↑")
						ChromeKeyHint("↓")
						ChromeKeyHint("↩")
					}
				}
				.foregroundStyle(.secondary)
				.font(.system(size: 15))
				.sidebarResetShake([.tab(TourSample.Tab.sidebarWidth.tabID): practice.corrections])
			}
			.multilineTextAlignment(.center)
			.contentTransition(.opacity)
			.padding(.horizontal, 30)
			.onChange(of: message) { _, text in
				AccessibilityNotification.Announcement(text).post()
			}

			GeometryReader { area in

				// Keep all four practice rows in the native sidebar before fitting the canvas.
				let minimumHeight: CGFloat = demo == .peek || demo == .splitView ? 394 : 354
				let size: CGSize = .init(
					width: min(maximum.width, max(776, area.size.width - 68)),
					height: min(maximum.height, max(minimumHeight, area.size.height))
				)
				let scale: CGFloat = max(0.1, min(1, area.size.width / size.width, area.size.height / size.height))
				exercise
					.frame(width: size.width, height: size.height)
					.scaleEffect(scale)
					.frame(width: area.size.width, height: area.size.height)
			}
			.frame(maxHeight: maximum.height)
			.padding(.horizontal, 18)

			controls
		}
		.padding(.top, 54)
		.padding(.bottom, 8)
		.frame(maxHeight: .infinity)
		.animation(reduceMotion ? nil : .smooth(duration: 0.24), value: practice.watching)
		.transaction { if reduceMotion { $0.disablesAnimations = true } }
	}

	private var maximum: CGSize {
		switch demo {
		case .littleArx: .init(width: 1024, height: 486)
		case .commandBar: .init(width: 788, height: 366)
		default: .init(width: 900, height: 456)
		}
	}

	private var controls: some View {
		HStack(spacing: 10) {
			if practice.watching {
				Text(localized: .appUI.onboarding.tour.note)
					.foregroundStyle(.secondary)
				if !reduceMotion {
					TourPlaybackButton(playing: $playing)
				}
				Button(String.localized(.appUI.common.close)) {
					playing = true
					send(.toggleDemo)
				}
				.buttonStyle(.arx(.plain))
			} else {
				if demo == .littleArx, practice.window == nil, !practice.choosingProfile {
					Button {
						send(.openWindow(.personal))
					} label: {
						HStack(spacing: 9) {
							Image(systemName: "macwindow")
							Text(localized: .appUI.peek.openLittle)
							ChromeKeyHint("⌥⌘A")
						}
					}
					.buttonStyle(.arx(.secondary, size: .regular))
					.keyboardShortcut("a", modifiers: [.option, .command])
				} else if demo == .commandBar, !practice.commandVisible {
					Button {
						send(.openCommand)
					} label: {
						HStack(spacing: 9) {
							Image(systemName: "magnifyingglass")
							Text(localized: .appUI.command.openCommands)
							ChromeKeyHint("⌘T")
						}
					}
					.buttonStyle(.arx(.secondary, size: .regular))
					.keyboardShortcut("t", modifiers: .command)
				}
				Button {
					send(.toggleDemo)
				} label: {
					Label {
						Text(localized: .appUI.onboarding.tour.play)
					} icon: {
						Image(systemName: "play.circle")
					}
				}
				.buttonStyle(.arx(.plain, size: .regular))
				.help(String.localized(.appUI.onboarding.tour.note))
			}
		}
		.font(.system(size: 13))
		.frame(height: 32)
	}

	@ViewBuilder
	private var exercise: some View {
		if practice.watching {
			TourDemoPlayer(demo: demo, isPlaying: playing)
		} else {
			switch demo {
			case .peek, .splitView:
				TourTabPractice(
					demo: demo,
					practice: practice,
					send: send
				)
			case .commandBar:
				TourCommandPractice(practice: practice, send: send)
			case .littleArx:
				TourWindowPractice(practice: practice, send: send)
			case .chats:
				TourDemoPlayer(demo: demo, isPlaying: playing)
			}
		}
	}

	private var title: String {
		if demo == .peek, !practice.watching, practice.sidebar != .restored || practice.selected != .sidebarWidth {
			return String.localized(.appUI.onboarding.tour.practice.sidebarTitle)
		}
		return demo.headline
	}

	private var message: String {
		guard !practice.watching else { return demo.message }

		switch demo {
		case .peek, .splitView:
			if practice.sidebar == .hidden { return String.localized(.appUI.onboarding.tour.practice.show) }
			if practice.sidebar == .visible { return String.localized(.appUI.onboarding.tour.practice.hide) }
			if practice.peeking {
				return demo == .peek ? demo.message : String.localized(.appUI.onboarding.tour.practice.split)
			}
			if let pair = practice.activePair {
				return practice.selected == pair.left ? demo.message : String.localized(.appUI.onboarding.tour.practice.focus)
			}
			if practice.selected != .sidebarWidth { return String.localized(.appUI.onboarding.tour.practice.choose) }
			if practice.corrections > 0 { return String.localized(.appUI.onboarding.tour.practice.correction) }
			return String.localized(.appUI.onboarding.tour.practice.link)

		case .commandBar:
			if practice.commandVisible { return String.localized(.appUI.onboarding.tour.sample.command.switchToTab) }
			if practice.completed, let selected = practice.selected { return selected.item.title }
			return String.localized(.appUI.onboarding.tour.practice.command)

		case .littleArx:
			if practice.choosingProfile { return String.localized(.appUI.onboarding.tour.practice.profile) }
			if practice.window == nil { return String.localized(.appUI.onboarding.tour.practice.little) }
			if practice.picture { return String.localized(.appUI.onboarding.tour.practice.pip) }
			if practice.pinned {
				return practice.completed
				? String.localized(.appUI.onboarding.tour.practice.pinned)
				: String.localized(.appUI.onboarding.tour.practice.unpin)
			}
			if practice.behind || practice.recalled { return String.localized(.appUI.onboarding.tour.practice.repin) }
			return String.localized(.appUI.onboarding.tour.practice.focusMail)

		case .chats:
			return demo.message
		}
	}
}

extension View {
	/// The ring is attached to the control so resizing and localization
	/// keep the target and its actual hit area together.
	internal func tourTarget(
		_ visible: Bool,
		radius: CGFloat = 9
	) -> some View {
		overlay {
			if visible {
				TourTarget(radius: radius)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
			}
		}
	}

	internal func practiceChrome(tint: ChromeTint = .init(hue: 210, intensity: 0.33)) -> some View {
		modifier(TourPracticeChrome(tint: tint))
	}
}

internal struct TourPlaybackButton: View {
	@Binding
	private var playing: Bool

	internal init(playing: Binding<Bool>) {
		self._playing = playing
	}

	internal var body: some View {
		Button {
			playing.toggle()
		} label: {
			Label(title, systemImage: playing ? "pause.circle" : "play.circle")
		}
		.buttonStyle(.arx(.secondary, size: .regular))
		.accessibilityLabel(title)
	}

	private var title: String {
		playing ? String.localized(.appUI.onboarding.tour.pause) : String.localized(.appUI.onboarding.tour.play)
	}
}

internal struct TourPracticeChrome: ViewModifier {
	internal static let radius: CGFloat = 24
	internal static let pageRadius: CGFloat = radius - TourLayout.pageInset

	private let tint: ChromeTint

	@Environment(\.colorScheme)
	private var scheme

	internal init(tint: ChromeTint) {
		self.tint = tint
	}

	internal func body(content: Content) -> some View {
		let shape: RoundedRectangle = .init(cornerRadius: Self.radius, style: .continuous)
		let glint = LinearGradient(
			colors: [.white.opacity(scheme == .dark ? 0.17 : 0.55), .clear],
			startPoint: .top,
			endPoint: .center
		)
		content
			.background {
				BrowserChromeBackground(
					textured: true,
					isTranslucent: true,
					blending: .withinWindow
				)
			}
			.clipShape(shape)
			.overlay {
				shape.strokeBorder(BrowserTheme.pageBorder, lineWidth: 0.7)
					.overlay { shape.inset(by: 0.7).strokeBorder(glint, lineWidth: 0.7) }
					.allowsHitTesting(false)
			}
			.background {
				ArxOuterShadow(
					shape: shape,
					shadow: .init(
						opacity: scheme == .dark ? 0.32 : 0.19,
						radius: 18,
						y: 8
					)
				)
			}
			.environment(\.browserChromeIsSeeThrough, true)
			.environment(\.browserChromeTint, tint)
	}
}

/// A passive sample of an inactive window's controls. They never operate on the host window.
internal struct TourWindowLights: View {
	internal var body: some View {
		HStack(spacing: 6) {
			ForEach(0..<3, id: \.self) { _ in
				Circle()
					.fill(Color.primary.opacity(0.18).gradient)
					.overlay { Circle().strokeBorder(.primary.opacity(0.14), lineWidth: 0.7) }
					.frame(width: 14, height: 14)
			}
		}
		.frame(width: BrowserMetrics.Toolbar.windowControlsWidth)
		.accessibilityHidden(true)
	}
}

private struct TourTarget: View {
	private let radius: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorSchemeContrast)
	private var contrast

	internal init(radius: CGFloat) {
		self.radius = radius
	}

	internal var body: some View {
		let shape: RoundedRectangle = .init(cornerRadius: radius, style: .continuous)
		shape.inset(by: -1)
			.stroke(Color.accentColor.opacity(contrast == .increased ? 1 : 0.72), lineWidth: 1.5)
			.overlay {
				if !reduceMotion {
					PhaseAnimator([false, true]) { spread in
						shape.inset(by: spread ? -10 : -1)
							.stroke(Color.accentColor.opacity(spread ? 0 : 0.65), lineWidth: 2)
					} animation: { spread in
						spread ? .easeOut(duration: 1.32) : .linear(duration: 0.01).delay(0.52)
					}
				}
			}
	}
}
