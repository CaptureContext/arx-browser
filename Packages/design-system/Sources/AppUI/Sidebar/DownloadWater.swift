import SwiftUI

/// What a download's progress drawing is doing: the sidebar's water and a row's ring share it.
public enum DownloadProgressMood: Equatable, Sendable {
	case running
	case paused
	case complete
}

/// Water that rises with the downloads' progress in a rounded tile, behind the sidebar's
/// downloads button (taken from Radius's download button).
///
/// Progress arrives in steps, a few times a second, so the drawn level follows it with a
/// critically damped spring and a jump stirs the surface a little. Reduce Motion keeps the
/// surface flat with no bubbles, and the level eases to each step.
internal struct DownloadWaterFill: View {
	private let level: Double
	private let mood: DownloadProgressMood
	private let cornerRadius: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var simulation: DownloadWaterSimulation

	internal init(
		level: Double,
		mood: DownloadProgressMood,
		cornerRadius: CGFloat
	) {
		self.level = level
		self.mood = mood
		self.cornerRadius = cornerRadius
		self._simulation = .init(initialValue: .init())
	}

	internal var body: some View {
		// Still water needs only the level's easing, so it draws at a far lower rate.
		TimelineView(.animation(minimumInterval: reduceMotion ? 1 / 12 : 1 / 60)) { timeline in
			DownloadWaterSurface(
				frame: simulation.advance(
					to: timeline.date,
					target: level,
					mood: mood,
					reduceMotion: reduceMotion
				),
				mood: mood
			)
		}
		.clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// One frame of the water, drawn from plain values so a test can render it still.
internal struct DownloadWaterSurface: View {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	private let frame: DownloadWaterSimulation.Frame
	private let mood: DownloadProgressMood

	internal init(
		frame: DownloadWaterSimulation.Frame,
		mood: DownloadProgressMood
	) {
		self.frame = frame
		self.mood = mood
	}

	internal var body: some View {
		Canvas { context, size in
			draw(in: &context, size: size)
		}
	}

	private func draw(
		in context: inout GraphicsContext,
		size: CGSize
	) {
		guard frame.level > 0.002, frame.opacity > 0.005 else { return }

		let isDark: Bool = context.environment.colorScheme == .dark
		let hue: Color = switch mood {
		case .running, .complete: Color(BrowserTheme.accent.resolve(in: context.environment))
		case .paused: BrowserTheme.secondary
		}
		let surface: CGFloat = size.height * (1 - frame.level)

		// Waves calm down near empty and full, so a full tile reads as still water.
		let envelope: Double = sin(.pi * min(max(frame.level, 0), 1))
		let amplitude: CGFloat = Metrics.waveAmplitude * frame.amplitude * max(envelope, 0.25)
		let wavelength: CGFloat = Metrics.wavelength

		let back = Self.wave(
			size: size,
			surface: surface,
			amplitude: amplitude * 0.8,
			wavelength: wavelength * 1.3,
			phase: frame.phase * 0.7 + 1.9
		)
		let frontLine = Self.waveLine(
			size: size,
			surface: surface + amplitude * 0.4,
			amplitude: amplitude,
			wavelength: wavelength,
			phase: -frame.phase
		)
		var front = frontLine
		front.addLine(to: CGPoint(x: size.width, y: size.height))
		front.addLine(to: CGPoint(x: 0, y: size.height))
		front.closeSubpath()

		context.opacity = frame.opacity
		context.fill(back, with: .color(hue.opacity(isDark ? 0.22 : 0.18)))
		context.fill(
			front,
			with: .linearGradient(
				Gradient(colors: [hue.opacity(isDark ? 0.42 : 0.34), hue.opacity(isDark ? 0.55 : 0.46)]),
				startPoint: CGPoint(x: 0, y: surface),
				endPoint: CGPoint(x: 0, y: size.height)
			)
		)

		// A thin brighter line on the surface: what makes it read as water at this size.
		context.stroke(
			frontLine,
			with: .color((isDark ? Color.white : hue).opacity(isDark ? 0.28 : 0.45)),
			lineWidth: 1
		)

		guard !frame.reduceMotion, frame.bubbles > 0.01 else { return }

		let bubble: Color = .white.opacity(isDark ? 0.55 : 0.85)
		for index in 0..<Metrics.bubbleCount {
			let seed: Double = Double(index) * 0.618_034
			let speed: Double = 0.12 + seed.truncatingRemainder(dividingBy: 1) * 0.1
			let travel: Double = (frame.time * speed + seed).truncatingRemainder(dividingBy: 1)
			let x: CGFloat = size.width * (0.12 + 0.76 * (seed * 1.7).truncatingRemainder(dividingBy: 1))
				+ sin(frame.time * 1.3 + seed * 6) * 1.2
			let y: CGFloat = size.height - travel * (size.height - surface)
			guard y > surface + 1.5 else { continue }

			let radius: CGFloat = 0.6 + (seed * 3.1).truncatingRemainder(dividingBy: 1) * 0.7
			let fade: Double = min(travel * 4, 1) * min((y - surface) / 4, 1)
			context.fill(
				Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
				with: .color(bubble.opacity(fade * frame.bubbles))
			)
		}
	}

	private static func wave(
		size: CGSize,
		surface: CGFloat,
		amplitude: CGFloat,
		wavelength: CGFloat,
		phase: Double
	) -> Path {
		var path: Path = waveLine(
			size: size,
			surface: surface,
			amplitude: amplitude,
			wavelength: wavelength,
			phase: phase
		)
		path.addLine(to: CGPoint(x: size.width, y: size.height))
		path.addLine(to: CGPoint(x: 0, y: size.height))
		path.closeSubpath()
		return path
	}

	private static func waveLine(
		size: CGSize,
		surface: CGFloat,
		amplitude: CGFloat,
		wavelength: CGFloat,
		phase: Double
	) -> Path {
		var path: Path = .init()
		var x: CGFloat = 0
		while x <= size.width + 1 {
			let point: CGPoint = .init(x: x, y: surface + amplitude * sin(2 * .pi * x / wavelength + phase))
			if x == 0 {
				path.move(to: point)
			} else {
				path.addLine(to: point)
			}
			x += 1
		}
		return path
	}
}

/// The state behind the water, advanced once per drawn frame.
@MainActor
internal final class DownloadWaterSimulation {
	internal struct Frame: Equatable {
		internal var level: Double
		internal var amplitude: Double
		internal var phase: Double
		internal var bubbles: Double
		internal var time: Double
		internal var opacity: Double
		internal var reduceMotion: Bool

		internal init(
			level: Double,
			amplitude: Double,
			phase: Double,
			bubbles: Double,
			time: Double,
			opacity: Double,
			reduceMotion: Bool
		) {
			self.level = level
			self.amplitude = amplitude
			self.phase = phase
			self.bubbles = bubbles
			self.time = time
			self.opacity = opacity
			self.reduceMotion = reduceMotion
		}
	}

	private var level: Double
	private var velocity: Double
	private var amplitude: Double
	private var stir: Double
	private var phase: Double
	private var bubbles: Double
	private var opacity: Double
	private var time: Double
	private var lastDate: Date?
	private var lastTarget: Double?

	internal init() {
		self.level = 0
		self.velocity = 0
		self.amplitude = 0
		self.stir = 0
		self.phase = 0
		self.bubbles = 0
		self.opacity = 0
		self.time = 0
		self.lastDate = nil
		self.lastTarget = nil
	}

	internal func advance(
		to date: Date,
		target: Double,
		mood: DownloadProgressMood,
		reduceMotion: Bool
	) -> Frame {
		// A long gap, such as a hidden window's, resumes rather than jumping.
		let dt: Double = min(max(date.timeIntervalSince(lastDate ?? date), 0), 1 / 10)
		lastDate = date
		time += dt

		// A step in progress stirs the surface in proportion to its size.
		let jump: Double = target - (lastTarget ?? target)
		if jump > 0.0005, !reduceMotion { stir = min(stir + jump * 8, 0.6) }
		lastTarget = target

		if reduceMotion {
			level += (target - level) * min(dt * 6, 1)
			velocity = 0
		} else {
			let stiffness: Double = 26
			let damping: Double = 2 * stiffness.squareRoot()
			velocity += (stiffness * (target - level) - damping * velocity) * dt
			level += velocity * dt
		}
		level = min(max(level, 0), 1)

		let calm: Double = switch mood {
		case .running: 1
		case .paused: 0.15
		case .complete: 0.35
		}
		amplitude += ((reduceMotion ? 0 : calm + stir) - amplitude) * min(dt * 3, 1)
		stir *= exp(-dt * 1.6)

		// Paused water slows to near still rather than freezing mid-wave.
		phase += dt * (reduceMotion ? 0 : (mood == .paused ? 0.25 : 1.6))

		let wantedBubbles: Double = mood == .running && !reduceMotion ? 1 : 0
		bubbles += (wantedBubbles - bubbles) * min(dt * 2, 1)
		opacity += (1 - opacity) * min(dt * 10, 1)

		return .init(
			level: level,
			amplitude: amplitude,
			phase: phase,
			bubbles: bubbles,
			time: time,
			opacity: opacity,
			reduceMotion: reduceMotion
		)
	}
}
