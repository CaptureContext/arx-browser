import SwiftUI

/// Keep the clock local to the welcome page. The surrounding window only needs to know
/// when to reveal its controls, including when someone skips the introduction.
public struct OnboardingWelcomePage: View {
	private let getStarted: (() -> Void)?

	@Binding
	private var controlsVisible: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.accessibilityVoiceOverEnabled)
	private var voiceOver

	@SwiftUI.State
	private var entered: Bool

	@SwiftUI.State
	private var beat: Beat

	public init(controlsVisible: Binding<Bool>) {
		self.getStarted = nil
		self._controlsVisible = controlsVisible
		self._entered = .init(initialValue: controlsVisible.wrappedValue)
		self._beat = .init(initialValue: .tabs)
	}

	/// Standalone hosts, including design snapshots, supply their own action.
	public init(
		hasAppeared: Bool = false,
		getStarted: @escaping () -> Void
	) {
		self.getStarted = getStarted
		self._controlsVisible = .constant(hasAppeared)
		self._entered = .init(initialValue: hasAppeared)
		self._beat = .init(initialValue: .tabs)
	}

	public var body: some View {
		VStack(spacing: 24) {
			OnboardingMark()
				.frame(width: 121, height: 121 * ArxLogo.designSize.height / ArxLogo.designSize.width)
				.scaleEffect(visible ? 1 : 0.7)
				.blur(radius: visible ? 0 : 12)
				.offset(y: visible ? 0 : 17)
				.animation(.spring(duration: 0.76, bounce: 0.12), value: entered)

			VStack(spacing: 14) {
				title
					.font(.system(size: 42, weight: .semibold))
					.tracking(-1.25)
					.lineLimit(2)
					.minimumScaleFactor(0.72)
					.id(displayedBeat == .tagline ? Beat.title : displayedBeat)
					.transition(.blurReplace(.downUp))
					.accessibilityAddTraits(.isHeader)

				Text(localized: .appUI.onboarding.welcome.keep)
					.font(.system(size: 18))
					.foregroundStyle(.primary.opacity(0.7))
					.opacity(displayedBeat == .tagline ? 1 : 0)
					.blur(radius: displayedBeat == .tagline ? 0 : 4)
					.offset(y: displayedBeat == .tagline ? 0 : 6)
			}
			.multilineTextAlignment(.center)
			.frame(
				maxWidth: 640,
				minHeight: 102,
				alignment: .top
			)
			.opacity(visible ? 1 : 0)
			.offset(y: visible ? 0 : 10)
			.animation(.smooth(duration: 0.38).delay(0.2), value: entered)

			if let getStarted {
				OnboardingPrimaryButton(String.localized(.appUI.onboarding.getStarted), action: getStarted)
			}
		}
		.padding(32)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.overlay {
			if !settled {
				Color.clear
					.contentShape(.rect)
					.onTapGesture { reveal() }
					.accessibilityLabel(Text(localized: .appUI.onboarding.welcome.reveal))
					.accessibilityAddTraits(.isButton)
					.accessibilityAction { reveal() }
			}
		}
		.task(id: settled) { await introduce() }
	}

	private var settled: Bool {
		controlsVisible || reduceMotion || voiceOver || beat == .controls
	}

	private var visible: Bool { entered || settled }

	private var displayedBeat: Beat { settled ? .tagline : beat }

	private var title: Text {
		switch displayedBeat {
		case .tabs: Text(localized: .appUI.onboarding.welcome.tabs)
		case .greeting: Text(localized: .appUI.onboarding.step.welcome)
		case .title, .tagline, .controls: Text(localized: .appUI.onboarding.title)
		}
	}

	private func introduce() async {
		guard !controlsVisible else { return }
		guard !settled else {
			controlsVisible = true
			return
		}

		entered = true
		if getStarted == nil { OnboardingSounds.shared.play(.arrival) }

		for (delay, next) in Beat.sequence {
			do {
				try await Task.sleep(for: delay)
			} catch {
				return
			}
			guard !Task.isCancelled, !settled else { return }

			withAnimation(.smooth(duration: 0.41)) {
				beat = next
				if next == .controls { controlsVisible = true }
			}
		}
	}

	private func reveal() {
		guard !settled else { return }
		if getStarted == nil { OnboardingSounds.shared.play(.skip) }
		withAnimation(.easeOut(duration: 0.25)) {
			beat = .controls
			controlsVisible = true
		}
	}

	private enum Beat {
		case tabs
		case greeting
		case title
		case tagline
		case controls

		internal static let sequence: [(Duration, Self)] = [
			(.milliseconds(1760), .greeting),
			(.milliseconds(440), .title),
			(.milliseconds(450), .tagline),
			(.milliseconds(470), .controls),
		]
	}
}

/// The Arx app logo: the mark on a keycap tile, as in the app icon.
public struct OnboardingAppLogo: View {
	public let size: CGFloat

	public init(size: CGFloat) {
		self.size = size
	}

	public var body: some View {
		let shape: RoundedRectangle = .init(
			cornerRadius: size * 0.225,
			style: .continuous
		)
		let markWidth: CGFloat = size * 0.56

		ZStack {
			shape
				.fill(.background)
				.shadow(
					color: .black.opacity(0.18),
					radius: size * 0.08,
					y: size * 0.04
				)
			shape
				.strokeBorder(.primary.opacity(0.08), lineWidth: 1)
			ArxLogo()
				.fill(.primary)
				.frame(
					width: markWidth,
					height: markWidth * ArxLogo.designSize.height / ArxLogo.designSize.width
				)
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
}
