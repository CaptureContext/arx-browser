import AppKit
import QuartzCore
import SwiftUI

private final class ConfettiWindow: NSWindow {
	internal override var canBecomeKey: Bool { false }
	internal override var canBecomeMain: Bool { false }
}

@MainActor
private final class Celebration: NSObject {
	private var overlay: ConfettiWindow?
	private var finish: Task<Void, Never>?

	fileprivate func play(over room: NSWindow) {
		stop()
		guard
			NSApp.isActive,
			room.isKeyWindow,
			room.isVisible,
			!room.isMiniaturized,
			!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
			let frame = room.screen?.frame
		else { return }

		let window = ConfettiWindow(
			contentRect: frame,
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		window.level = .normal
		window.backgroundColor = .clear
		window.isOpaque = false
		window.hasShadow = false
		window.ignoresMouseEvents = true
		window.hidesOnDeactivate = true
		window.isReleasedWhenClosed = false
		window.isRestorable = false
		window.isExcludedFromWindowsMenu = true
		window.tabbingMode = .disallowed
		window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
		window.animationBehavior = .none

		let start = CACurrentMediaTime()
		let host = NSHostingView(rootView: MovingConfetti(start: start))
		host.sizingOptions = []
		host.frame = NSRect(origin: .zero, size: frame.size)
		window.contentView = host
		overlay = window

		let center = NotificationCenter.default
		for name in [
			NSWindow.didResignKeyNotification, NSWindow.willCloseNotification,
			NSWindow.willMiniaturizeNotification, NSWindow.willMoveNotification,
			NSWindow.didChangeScreenNotification,
		] {
			center.addObserver(
				self,
				selector: #selector(interrupted(_:)),
				name: name,
				object: room
			)
		}
		center.addObserver(
			self,
			selector: #selector(interrupted(_:)),
			name: NSApplication.didResignActiveNotification,
			object: NSApp
		)
		NSWorkspace.shared.notificationCenter.addObserver(
			self,
			selector: #selector(motionChanged(_:)),
			name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
			object: nil
		)

		room.addChildWindow(window, ordered: .above)
		if !window.isVisible { window.orderFront(nil) }
		finish = Task { @MainActor [weak self] in
			do { try await Task.sleep(for: .seconds(3.05)) } catch { return }
			self?.stop()
		}
	}

	@objc
	private func interrupted(_ note: Notification) { stop() }

	@objc
	private func motionChanged(_ note: Notification) {
		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { stop() }
	}

	fileprivate func stop() {
		finish?.cancel()
		finish = nil
		guard let window = overlay else { return }
		overlay = nil
		NotificationCenter.default.removeObserver(self)
		NSWorkspace.shared.notificationCenter.removeObserver(self)
		window.parent?.removeChildWindow(window)
		window.orderOut(nil)
		window.contentView = nil
		window.close()
	}
}

private struct MovingConfetti: View {
	internal let start: CFTimeInterval

	internal var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
			ConfettiField(elapsed: CACurrentMediaTime() - start)
		}
		.ignoresSafeArea()
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct ConfettiField: View {
	internal let elapsed: Double

	// A repeatable set of cut foil pieces, shared by live playback and stills.
	private static let pieces: [ConfettiPiece] = {
		var seed: UInt64 = 0xa2c8_459b
		func sample() -> Double {
			seed = seed &* 6364136223846793005 &+ 1442695040888963407
			return Double(seed >> 11) * 0x1.0p-53
		}
		return (0..<176).map { ConfettiPiece(index: $0, random: sample) }
	}()

	internal var body: some View {
		let pieces = Self.pieces
		Canvas(opaque: false, rendersAsynchronously: false) { context, size in
			guard
				elapsed > 0,
				elapsed < 3,
				size.width > 0,
				size.height > 0
			else { return }
			let scale = min(1.48, max(0.78, min(size.width, size.height) / 900))
			for piece in pieces {
				piece.draw(
					in: context,
					size: size,
					scale: scale,
					elapsed: elapsed
				)
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct ConfettiPiece {
	private static let palette: [(Double, Double, Double)] = [
		(0.32, 0.47, 0.98), (0.55, 0.40, 0.98), (0.99, 0.63, 0.12),
		(0.12, 0.77, 0.71), (0.99, 0.39, 0.43), (0.42, 0.73, 1.00),
		(0.99, 0.78, 0.31), (0.86, 0.42, 0.82)
	]
	internal let fromLeft: Bool
	internal let delay, launch, reach, drag, lift, fallSpeed: Double
	internal let phase, spin, flip, sway, depth: Double
	internal let length: Double
	internal let shape: Path
	internal let foil: Gradient

	internal init(
		index: Int,
		random: () -> Double
	) {
		self.fromLeft = index.isMultiple(of: 2)

		// A tight first spray followed by a few lighter stragglers.
		self.delay = (index < 136 ? 0.16 * random() * random() : 0.12 + 0.26 * random()) + (fromLeft ? 0 : 0.035)
		self.launch = random() * 0.034 - 0.013
		let high = random() > 0.77
		self.reach = high ? 0.28 + 0.31 * random() : 0.045 + 0.31 * random()
		let height = high ? 0.83 + 0.17 * random() : 0.39 + 0.57 * random()
		let apex = 0.43 + 0.4 * height + 0.13 * random()
		let resistance = 1.1 + 0.89 * random()

		// Linear air resistance. Derive initial speed and terminal velocity
		// from the desired height and time of the crest, in screen units.
		let rate = resistance / apex
		let speed = height / (1 - (1 + resistance) * exp(-resistance))
		self.drag = rate
		self.lift = speed
		self.fallSpeed = speed * rate * exp(-resistance)
		self.phase = random() * .pi * 2
		self.spin = (1.7 + 4.9 * random()) * (random() > 0.5 ? 1 : -1)
		self.flip = 5.1 + 6.7 * random()
		self.sway = 0.012 + random() * 0.021
		self.depth = 0.68 + random() * 0.32

		let width = 4.2 + 5.5 * random()
		let span = width * (1.36 + random() * 1.2)
		self.length = span
		let rect = CGRect(
			x: -span / 2,
			y: -width / 2,
			width: span,
			height: width
		)
		switch index % 9 {
		case 0:
			shape = Path(ellipseIn: CGRect(
				x: -width / 2,
				y: -width / 2,
				width: width,
				height: width
			))
		case 3, 5:
			// A curl cut from a narrow ribbon.
			shape = Path { p in
				p.move(to: CGPoint(x: -span / 2, y: -width * 0.7))
				p.addQuadCurve(
					to: CGPoint(x: span / 2, y: -width * 0.7),
					control: CGPoint(x: 0, y: width * 0.48)
				)
				p.addLine(to: CGPoint(x: span / 2, y: width * 0.02))
				p.addQuadCurve(
					to: CGPoint(x: -span / 2, y: width * 0.02),
					control: CGPoint(x: 0, y: width * 1.2)
				)
				p.closeSubpath()
			}
		default:
			shape = Path(roundedRect: rect, cornerRadius: 0.9)
		}
		let (r, g, b) = Self.palette[Int(random() * Double(Self.palette.count))]
		let base = Color(
			red: r,
			green: g,
			blue: b
		)
		let shade = Color(
			red: r * 0.70,
			green: g * 0.66,
			blue: b * 0.78
		)
		let glint = Color(
			red: 0.68 + 0.32 * r,
			green: 0.68 + 0.32 * g,
			blue: 0.68 + 0.32 * b
		)
		self.foil = Gradient(colors: [shade, base, glint, base, shade])
	}

	private func ease(_ value: Double) -> Double {
		let t = min(1, max(0, value))
		return t * t * (3 - 2 * t)
	}

	fileprivate func draw(
		in canvas: GraphicsContext,
		size: CGSize,
		scale: CGFloat,
		elapsed: Double
	) {
		let t = elapsed - delay
		guard t > 0 else { return }
		let flight = 1 - exp(-drag * t)
		let flutter = sin(phase + 4.8 * t)
		let progress = launch + reach * flight + sway * flutter * flight * flight
		let x = fromLeft ? progress : 1 - progress
		let y = 1.018 - lift * flight + fallSpeed * t + 0.013 * flutter * flight
		guard
			x > -0.02,
			x < 1.02,
			y > -0.03,
			y < 1.03
		else { return }

		// Higher arcs can cross above the headline. Keep the text clear on descent.
		let middle = ease((0.29 - abs(x - 0.5)) / 0.15) * ease((y - 0.17) / 0.20)
		let opacity = depth * (1 - 0.93 * middle) * ease((3 - elapsed) / 0.45)
		guard opacity > 0.015 else { return }
		let pitch = phase + flip * t
		let roll = phase + spin * t + flutter * 0.35
		var piece = canvas
		piece.opacity = opacity
		piece.translateBy(x: x * size.width, y: y * size.height)
		let rotation = Angle.radians(roll)
		let height = scale * (0.10 + 0.90 * abs(cos(pitch)))
		var shadow = piece
		shadow.translateBy(x: scale * 0.6, y: scale * 1.9)
		shadow.rotate(by: rotation)
		shadow.scaleBy(x: scale, y: height)
		shadow.fill(shape, with: .color(.black.opacity(0.13)))
		piece.rotate(by: rotation)
		piece.scaleBy(x: scale, y: height)
		let shine = length * sin(pitch) * 0.67
		piece.fill(shape, with: .linearGradient(
			foil,
			startPoint: CGPoint(x: shine - length * 0.74, y: -3),
			endPoint: CGPoint(x: shine + length * 0.74, y: 3)
		))
	}
}

private struct CelebrationHost: NSViewRepresentable {
	internal final class Anchor: NSView {
		fileprivate let celebration: Celebration = .init()

		internal override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let window {
				celebration.play(over: window)
			} else {
				celebration.stop()
			}
		}
	}

	internal func makeNSView(context: Context) -> Anchor { Anchor() }
	internal func updateNSView(
		_ view: Anchor,
		context: Context
	) {}
	internal static func dismantleNSView(
		_ view: Anchor,
		coordinator: ()
	) {
		view.celebration.stop()
	}
}

public struct OnboardingReadyPage<Actions: View>: View {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var appeared: Bool = false

	private let message: String
	private let actions: Actions

	public init(
		message: String,
		@ViewBuilder actions: () -> Actions
	) {
		self.message = message
		self.actions = actions()
	}

	public var body: some View {
		VStack(spacing: 24) {
			OnboardingIcon("Arx", 136)
				.shadow(
					color: .black.opacity(0.16),
					radius: 16,
					y: 10
				)
				.scaleEffect(reduceMotion || appeared ? 1 : 0.74)
				.opacity(reduceMotion || appeared ? 1 : 0)

			VStack(spacing: 13) {
				Text(localized: .appUI.onboarding.ready.title)
					.font(.system(size: 42, weight: .semibold))
					.tracking(-1.45)
					.accessibilityAddTraits(.isHeader)
				Text(message)
					.font(.system(size: 17))
					.foregroundStyle(.primary.opacity(0.68))
			}
			.multilineTextAlignment(.center)

			HStack(spacing: 12) { actions }
				.buttonStyle(.arx(.plain))
		}
		.padding(.top, 58)
		.padding(.horizontal, 22)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background { if !reduceMotion { CelebrationHost() } }
		.onAppear {
			withAnimation(reduceMotion ? nil : .spring(duration: 0.66, bounce: 0.18)) {
				appeared = true
			}
		}
	}
}
