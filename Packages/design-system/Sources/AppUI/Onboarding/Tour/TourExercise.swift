import BrowserCore
import SwiftUI

/// Live exercises share the demos' sample content. Only the current lesson
/// receives key equivalents, including while a page transition is underway.
internal struct TourExercise: View {
	internal let demo: TourDemo
	internal let practice: TourPractice
	private let motion: Bool
	internal let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		demo: TourDemo,
		practice: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.practice = practice
		self.motion = motion
		self.send = send
	}

	internal var body: some View {
		GeometryReader { proxy in

			// Center the full-size controls when possible. Below 940 × 628, shrink the
			// desktop as a unit so every button and the invitation remain reachable.
			let area = proxy.size
			let scale = max(0.01, min(1, area.width / 896, area.height / 485))
			lesson
				.frame(width: area.width / scale, height: area.height / scale)
				.scaleEffect(scale)
				.frame(width: area.width, height: area.height)
		}
		.padding(.horizontal, 22)
		.focusEffectDisabled()
		.onChange(of: practice) { previous, current in
			if let cue = current.feedback(from: previous) {
				OnboardingSounds.shared.play(cue)
			}
		}
	}

	@ViewBuilder
	private var lesson: some View {
		switch demo {
		case .commandBar:
			TourCommandPractice(
				practice: practice,
				motion: motion && !reduceMotion,
				send: send
			)

		case .peek, .splitView:
			TourTabPractice(
				tabs: practice,
				motion: motion && !reduceMotion,
				send: send
			)

		case .littleArx:
			TourWindowPractice(
				practice: practice,
				motion: motion && !reduceMotion,
				send: send
			)

		case .chats:
			EmptyView()
		}
	}
}

extension TourPractice {
	/// The sidebar can send two selection events for one click. Use the resulting
	/// transition so pointer hover, field edits and unchanged selections stay quiet.
	@MainActor
	fileprivate func feedback(from previous: Self) -> OnboardingSounds.Cue? {
		if corrections > previous.corrections || invalidSelections > previous.invalidSelections { return .invalid }
		if peeking != previous.peeking { return peeking ? .lift : .land }
		if activePair != nil, activePair != previous.activePair { return .land }
		if completed && !previous.completed { return .learned }
		if commandVisible != previous.commandVisible { return commandVisible ? .pop : .skip }
		if window != previous.window {
			if window == nil { return .skip }
			return previous.window == nil ? .lift : .tick
		}
		if choosingProfile != previous.choosingProfile { return choosingProfile ? .pop : .skip }
		if sidebar != previous.sidebar || picture != previous.picture || pinned != previous.pinned { return .toggle }
		if tabs.count < previous.tabs.count || (pair == nil && previous.pair != nil) { return .skip }
		if tabs.count > previous.tabs.count || (selected == nil && previous.selected != nil) { return .pop }
		if selected != previous.selected || tabs != previous.tabs || guideStep != previous.guideStep
			|| chosen != previous.chosen || messageFocused != previous.messageFocused { return .tick }
		return nil
	}
}

/// A quiet outline in still previews and under Reduce Motion. The expanding
/// stroke lives outside the control, so it leaves the native content visible.
internal struct GuideTarget: View {
	private let motion: Bool
	private let radius: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorSchemeContrast)
	private var contrast

	@SwiftUI.State
	private var start: Date = .now

	internal init(
		motion: Bool,
		radius: CGFloat = 10
	) {
		self.motion = motion
		self.radius = radius
	}

	internal var body: some View {
		let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
		shape.inset(by: -1)
			.stroke(Color.accentColor.opacity(contrast == .increased ? 1 : 0.72), lineWidth: 1.5)
			.overlay {
				if motion && !reduceMotion {
					TimelineView(.animation(minimumInterval: 1.0 / 24)) { time in
						let age = max(0, time.date.timeIntervalSince(start))
						let t = min(1, age.truncatingRemainder(dividingBy: 1.85) / 1.32)
						let travel = CGFloat(1 - (1 - t) * (1 - t))
						shape.inset(by: -1 - 9 * travel)
							.stroke(Color.accentColor.opacity(0.65 * (1 - t)), lineWidth: 2)
					}
				}
			}
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}

/// One frame for the sample windows. The page and the window share a corner
/// center. Only the frame picks up the material beneath the window.
internal struct SampleWindowChrome: ViewModifier {
	internal static let radius: CGFloat = 24
	internal static let inset: CGFloat = TourLayout.pageInset
	internal static let pageRadius: CGFloat = radius - inset

	private let tint: ChromeTint
	private let prominent: Bool

	@Environment(\.colorScheme)
	private var scheme

	internal init(
		tint: ChromeTint,
		prominent: Bool = true
	) {
		self.tint = tint
		self.prominent = prominent
	}

	internal func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
		let shadow = BrowserShadow(
			opacity: prominent ? (scheme == .dark ? 0.32 : 0.19) : 0.09,
			radius: prominent ? 18 : 12, y: prominent ? 8 : 4
		)
		let glint = LinearGradient(
			colors: [.white.opacity(scheme == .dark ? 0.17 : 0.55), .clear],
			startPoint: .top, endPoint: .center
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
			.background { ArxOuterShadow(shape: shape, shadow: shadow) }
			.environment(\.browserChromeIsSeeThrough, true)
			.environment(\.browserChromeTint, tint)
	}
}

internal struct SampleWindowButtons: NSViewRepresentable {
	internal init() {}

	internal func makeNSView(context: Context) -> NSView {
		let view = NSView()
		let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
		for (index, kind) in kinds.enumerated() {
			if let button = NSWindow.standardWindowButton(kind, for: style) {
				button.target = nil
				button.action = nil
				button.setFrameOrigin(.init(x: CGFloat(index) * 20, y: (16 - button.frame.height) / 2))
				view.addSubview(button)
			}
		}
		return view
	}

	internal func updateNSView(
		_ view: NSView,
		context: Context
	) {
		let name: NSAppearance.Name = context.environment.colorScheme == .dark ? .darkAqua : .aqua
		if view.appearance?.name != name { view.appearance = NSAppearance(named: name) }
	}
}
