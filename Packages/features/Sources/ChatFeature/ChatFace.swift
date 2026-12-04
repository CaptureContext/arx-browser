import SwiftUI

/// What the assistant's face is doing, from the turn it's working on.
internal enum ChatFaceMood: Equatable, Sendable {
	case idle
	/// No tool running and nothing written yet, or waiting to retry.
	case thinking
	/// A browser tool is running: the eyes go toward the page.
	case looking
	/// The answer is being written.
	case writing

	internal init(
		turn: ChatTurn?,
		isWriting: Bool
	) {
		guard let turn else {
			self = .idle
			return
		}
		if turn.retry != nil {
			self = .thinking
		} else if !turn.runningTools.isEmpty {
			self = .looking
		} else if isWriting {
			self = .writing
		} else {
			self = .thinking
		}
	}

	internal var isBusy: Bool { self != .idle }
}

/// The assistant's face: a tipped pebble drawn as one ink line, with oval eyes.
///
/// The line is white on dark and black on light, with faint warm and cool fringes that drift
/// around it (a subtle chromatic aberration). The eyes and body follow the mood: glances
/// and breathing at rest, quick looks up while thinking, reading sweeps toward the page while
/// a tool runs, a nod along the line while writing, and two happy hops when a turn ends.
/// Under Reduce Motion it holds one still pose per mood.
internal struct ChatFace: View {
	internal let mood: ChatFaceMood
	internal let size: CGFloat

	/// Where the pointer is, in ``ChatFace/pointerSpace``. Near the face, the eyes follow it.
	internal let pointer: CGPoint?

	/// Holds the still pose as under Reduce Motion, for snapshots.
	internal let forcesStill: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorScheme)
	private var colorScheme

	@SwiftUI.State
	private var shown: Motion.Mood = .idle

	@SwiftUI.State
	private var previous: Motion.Mood = .idle

	@SwiftUI.State
	private var changedAt: Date = .distantPast

	@SwiftUI.State
	private var frame: CGRect = .zero

	internal init(
		mood: ChatFaceMood,
		size: CGFloat,
		pointer: CGPoint? = nil,
		forcesStill: Bool = false
	) {
		self.mood = mood
		self.size = size
		self.pointer = pointer
		self.forcesStill = forcesStill
		// The first frame already shows the mood.
		self._shown = .init(initialValue: Motion.Mood(mood))
		self._previous = .init(initialValue: Motion.Mood(mood))
	}

	/// The coordinate space ``pointer`` is given in.
	internal static let pointerSpace: String = "ChatFace.pointer"

	internal var body: some View {
		Group {
			if reduceMotion || forcesStill {
				canvas(Motion.pose(shown, t: 0, since: 10, still: true), t: 0)
			} else {
				TimelineView(.animation) { timeline in
					let t: Double = timeline.date.timeIntervalSinceReferenceDate
					let since: Double = timeline.date.timeIntervalSince(changedAt)
					let from: Pose = Motion.pose(previous, t: t, since: since + 10, still: false)
					let to: Pose = Motion.pose(shown, t: t, since: since, still: false)
					let blend: Double = Motion.smooth(since / 0.35)
					canvas(following(Pose.mix(from, to, blend)), t: t)
				}
			}
		}
		.frame(width: size, height: size)
		.onGeometryChange(for: CGRect.self) { proxy in
			proxy.frame(in: .named(Self.pointerSpace))
		} action: { value in
			frame = value
		}
		.onChange(of: mood) { old, new in
			previous = shown
			// A turn that ends is celebrated with a hop before the face rests.
			shown = old.isBusy && !new.isBusy ? .done : Motion.Mood(new)
			changedAt = .now
		}
		.accessibilityElement(children: .ignore)
	}

	/// Turns the gaze toward the pointer when it's within reach: fully at rest, halfway while
	/// the agent works, so the work still shows.
	private func following(_ pose: Pose) -> Pose {
		guard let pointer, frame.width > 0, !reduceMotion
		else { return pose }

		let dx: Double = pointer.x - frame.midX
		let dy: Double = pointer.y - frame.midY
		let reach: Double = max(size * 2.5, 110)
		let edge: Double = Motion.smooth((reach - hypot(dx, dy)) / (reach * 0.35))
		let weight: Double = edge * (mood.isBusy ? 0.6 : 1)
		guard weight > 0
		else { return pose }

		let tx: Double = min(1, max(-1, dx / (size * 1.2)))
		let ty: Double = min(1, max(-1, dy / (size * 1.2)))
		var followed: Pose = pose
		followed.gx += (tx - pose.gx) * weight
		followed.gy += (ty - pose.gy) * weight
		followed.lean += tx * 0.06 * weight
		return followed
	}

	private func canvas(
		_ pose: Pose,
		t: Double
	) -> some View {
		Canvas { context, box in
			Painter.paint(
				&context,
				side: min(box.width, box.height),
				center: CGPoint(x: box.width / 2, y: box.height / 2),
				pose: pose,
				t: t,
				dark: colorScheme == .dark
			)
		}
	}
}

// MARK: - Pose

extension ChatFace {
	/// One frame of the face.
	fileprivate struct Pose {
		/// Gaze, -1...1 on each axis; negative x looks toward the page (leading), negative y up.
		var gx: Double
		var gy: Double
		/// Eye openness, 0 closed ... 1 open.
		var open: Double
		/// 0 plain eyes ... 1 happy ∩ arcs.
		var happy: Double
		/// 0 at rest ... 1 busy: the outline wobbles and the fringes swell.
		var busy: Double
		/// The body leaning, in radians, pivoting on its bottom.
		var lean: Double
		/// The body's vertical offset as a fraction of the side; negative is up.
		var bob: Double
		/// Squash and stretch: positive is taller and narrower.
		var squash: Double

		init(
			gx: Double = 0,
			gy: Double = 0,
			open: Double = 1,
			happy: Double = 0,
			busy: Double = 0,
			lean: Double = 0,
			bob: Double = 0,
			squash: Double = 0
		) {
			self.gx = gx
			self.gy = gy
			self.open = open
			self.happy = happy
			self.busy = busy
			self.lean = lean
			self.bob = bob
			self.squash = squash
		}

		static func mix(
			_ a: Pose,
			_ b: Pose,
			_ f: Double
		) -> Pose {
			func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
			return Pose(
				gx: m(a.gx, b.gx),
				gy: m(a.gy, b.gy),
				open: m(a.open, b.open),
				happy: m(a.happy, b.happy),
				busy: m(a.busy, b.busy),
				lean: m(a.lean, b.lean),
				bob: m(a.bob, b.bob),
				squash: m(a.squash, b.squash)
			)
		}
	}
}

// MARK: - Motion

extension ChatFace {
	/// How the face moves: where the eyes look, blinks and the happy squint, and the body.
	fileprivate enum Motion {
		enum Mood: Equatable {
			case idle
			case thinking
			case looking
			case writing
			/// A turn just ended.
			case done

			init(_ mood: ChatFaceMood) {
				switch mood {
				case .idle: self = .idle
				case .thinking: self = .thinking
				case .looking: self = .looking
				case .writing: self = .writing
				}
			}
		}

		static func smooth(_ x: Double) -> Double {
			let c: Double = min(1, max(0, x))
			return c * c * (3 - 2 * c)
		}

		/// The pose for a mood at time `t`, `since` seconds after the face entered it.
		static func pose(
			_ mood: Mood,
			t: Double,
			since: Double,
			still: Bool
		) -> Pose {
			var pose: Pose = eyes(mood, t: t, since: since, still: still)
			if !still { body(&pose, mood, t: t, since: since) }
			return pose
		}

		private static func hash(
			_ a: Double,
			_ b: Double
		) -> Double {
			let h: Double = sin(a * 12.9898 + b * 78.233) * 43758.5453
			return h - h.rounded(.down)
		}

		/// Eyes hop between points the way real eyes do: a quick move, then a hold.
		private static func saccade(
			_ t: Double,
			every interval: Double,
			seed: Double,
			x: ClosedRange<Double>,
			y: ClosedRange<Double>
		) -> (x: Double, y: Double) {
			func point(_ k: Double) -> (x: Double, y: Double) {
				(
					x.lowerBound + (x.upperBound - x.lowerBound) * hash(k, seed),
					y.lowerBound + (y.upperBound - y.lowerBound) * hash(k, seed + 3.7)
				)
			}
			let k: Double = (t / interval).rounded(.down)
			let f: Double = smooth((t / interval - k) / 0.2)
			let a = point(k - 1)
			let b = point(k)
			return (a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)
		}

		/// A blink every few seconds, at slightly irregular times.
		private static func blink(_ t: Double) -> Double {
			let period: Double = 3.9
			let k: Double = (t / period).rounded(.down)
			let phase: Double = t - k * period - hash(k, 9.1) * 1.8
			guard phase > 0, phase < 0.16
			else { return 1 }

			return 1 - sin(phase / 0.16 * Double.pi)
		}

		/// The body breathes at rest, leans the way it looks, bobs while it thinks, nods while
		/// it writes and hops when a turn ends.
		private static func body(
			_ pose: inout Pose,
			_ mood: Mood,
			t: Double,
			since: Double
		) {
			switch mood {
			case .idle:
				pose.squash = 0.014 * sin(t * 1.7)
				pose.lean = pose.gx * 0.07

			case .thinking:
				pose.lean = pose.gx * 0.13
				pose.bob = 0.018 * sin(t * 2.6)
				pose.squash = 0.025 * sin(t * 2.6 + 1.2)

			case .looking:
				pose.lean = -0.1 + 0.04 * pose.gx
				pose.bob = 0.008 * sin(t * 6.9)

			case .writing:
				let nod: Double = abs(sin(t * 4.4))
				pose.bob = 0.022 * nod
				pose.squash = -0.03 * nod
				pose.lean = pose.gx * 0.06

			case .done:
				// Two hops that settle, stretching up and squashing on landing.
				let hop: Double = abs(sin(since * Double.pi * 2.2)) * exp(-since * 2.4)
				let rest: Double = smooth((since - 1.4) / 0.5)
				pose.bob = -0.13 * hop
				pose.squash = 0.12 * hop - 0.05 * exp(-since * 3) * (1 - hop)
				pose.squash = pose.squash * (1 - rest) + 0.014 * sin(t * 1.7) * rest
				pose.lean = pose.gx * 0.07 * rest
			}
		}

		private static func eyes(
			_ mood: Mood,
			t: Double,
			since: Double,
			still: Bool
		) -> Pose {
			if still {
				switch mood {
				case .idle: return Pose(gx: 0.1, gy: 0.05)
				case .thinking: return Pose(gx: 0.5, gy: -0.6, busy: 1)
				case .looking: return Pose(gx: -0.8, gy: -0.1, busy: 1)
				case .writing: return Pose(gx: 0, gy: 0.6, busy: 1)
				case .done: return Pose(gx: 0.1, gy: 0.05)
				}
			}

			let open: Double = blink(t)
			switch mood {
			case .idle:
				let gaze = saccade(t, every: 2.6, seed: 1.3, x: -0.15...0.3, y: -0.1...0.15)
				return Pose(gx: gaze.x, gy: gaze.y, open: open)

			case .thinking:
				// Pondering: up and around.
				let gaze = saccade(t, every: 1.1, seed: 4.2, x: -0.7...0.75, y: -0.8...(-0.25))
				return Pose(gx: gaze.x, gy: gaze.y, open: open, busy: 1)

			case .looking:
				// Reading toward the page: short sweeps along three lines.
				let line: Double = (t / 0.9).rounded(.down)
				let f: Double = t / 0.9 - line
				let x: Double = -1 + 0.3 * smooth(f / 0.85)
				let y: Double = -0.2 + 0.15 * Double(Int(line.truncatingRemainder(dividingBy: 3)))
				return Pose(gx: x, gy: y, open: open, busy: 1)

			case .writing:
				// Looking down at the line being written, leading to trailing, then back.
				let f: Double = t / 1.4 - (t / 1.4).rounded(.down)
				let sweep: Double = f < 0.85 ? f / 0.85 : 1 - (f - 0.85) / 0.15
				return Pose(gx: -0.5 + sweep, gy: 0.6, open: open, busy: 1)

			case .done:
				let happy = Pose(gx: 0, gy: -0.1, happy: 1)
				let rest: Pose = eyes(.idle, t: t, since: since, still: false)
				return Pose.mix(happy, rest, smooth((since - 1.4) / 0.5))
			}
		}
	}
}

// MARK: - Painter

extension ChatFace {
	fileprivate enum Painter {
		/// Where the eyes rest, as a fraction of the side, and how far they travel.
		private static let eyeRest: CGPoint = .init(x: 0.02, y: -0.02)
		private static let eyeRange: CGSize = .init(width: 0.24, height: 0.18)

		/// An oval eye's width and height, and the distance between the eyes' centres.
		private static let eyeSize: CGSize = .init(width: 0.11, height: 0.16)
		private static let eyeSpacing: Double = 0.2

		static func paint(
			_ context: inout GraphicsContext,
			side: Double,
			center c: CGPoint,
			pose: Pose,
			t: Double,
			dark: Bool
		) {
			// Room for hops, squashes and the fringes.
			let s: Double = side * 0.8

			// The whole face leans, bobs and squashes, pivoting on the bottom of the body.
			let anchor = CGPoint(x: c.x, y: c.y + s * 0.48)
			context.translateBy(x: anchor.x, y: anchor.y + pose.bob * side)
			context.rotate(by: .radians(pose.lean))
			context.scaleBy(x: 1 - pose.squash * 0.6, y: 1 + pose.squash)
			context.translateBy(x: -anchor.x, y: -anchor.y)

			let ink: Color = dark ? .white : .black
			let lineWidth: Double = max(1, s * 0.04)
			let body: Path = pebble(center: c, s: s, t: t, busy: pose.busy)
			let eyeCenter = CGPoint(
				x: c.x + eyeRest.x * s + pose.gx * eyeRange.width * s,
				y: c.y + eyeRest.y * s + pose.gy * eyeRange.height * s
			)

			// Faint colour fringes peeking out from behind the plain ink line and eyes, fainter
			// still at small sizes, where half a point is a large part of the line.
			let fringeOpacity: Double = 0.7 * min(1, max(0.5, side / 44))
			for fringe in fringes(s: s, t: t, busy: pose.busy, dark: dark) {
				var layer: GraphicsContext = context
				layer.blendMode = dark ? .plusLighter : .multiply
				layer.opacity = fringeOpacity
				layer.translateBy(x: fringe.offset.width, y: fringe.offset.height)
				layer.stroke(body, with: .color(fringe.color), lineWidth: lineWidth)
				eyes(&layer, s: s, center: eyeCenter, pose: pose, color: fringe.color)
			}
			context.stroke(body, with: .color(ink), lineWidth: lineWidth)
			eyes(&context, s: s, center: eyeCenter, pose: pose, color: ink)
		}

		/// An egg, fuller at the bottom and tipped a little, whose outline wobbles while busy.
		private static func pebble(
			center c: CGPoint,
			s: Double,
			t: Double,
			busy: Double
		) -> Path {
			let tilt: Double = -0.14
			let steps: Int = 96
			var path = Path()
			for i in 0...steps {
				let a: Double = Double(i) / Double(steps) * 2 * Double.pi
				let jelly: Double = 1 + busy * (0.018 * sin(3 * a + t * 3.1) + 0.01 * sin(5 * a - t * 2.3))
				let x: Double = 0.47 * s * cos(a) * jelly * (1 + 0.07 * sin(a))
				let y: Double = 0.43 * s * sin(a) * jelly
				let point = CGPoint(
					x: c.x + x * cos(tilt) - y * sin(tilt),
					y: c.y + x * sin(tilt) + y * cos(tilt) + 0.02 * s
				)
				if i == 0 {
					path.move(to: point)
				} else {
					path.addLine(to: point)
				}
			}
			path.closeSubpath()
			return path
		}

		/// Two colour fringes offset in opposite directions by about half a point, drifting
		/// around the line and swelling a little while busy. Warm and cool on dark grounds,
		/// their subtractive partners on light ones.
		private static func fringes(
			s: Double,
			t: Double,
			busy: Double,
			dark: Bool
		) -> [(color: Color, offset: CGSize)] {
			let angle: Double = t * 0.9 + 0.6 * sin(t * 0.37)
			// At least about 0.6 pt, so the fringe survives at small sizes.
			let amount: Double = max(0.6, s * 0.008) * (1 + 0.35 * sin(t * 1.7)) * (1 + 0.6 * busy)
			let offset = CGSize(width: cos(angle) * amount, height: sin(angle) * amount)
			let colors: [Color] = dark
				? [Color(red: 1, green: 0.15, blue: 0.3), Color(red: 0.1, green: 0.75, blue: 1)]
				: [Color(red: 0.1, green: 0.85, blue: 1), Color(red: 1, green: 0.2, blue: 0.55)]
			return [
				(colors[0], offset),
				(colors[1], CGSize(width: -offset.width, height: -offset.height)),
			]
		}

		/// Two oval eyes. They narrow when the face turns, flatten when blinking and become
		/// ∩ arcs when happy.
		private static func eyes(
			_ context: inout GraphicsContext,
			s: Double,
			center: CGPoint,
			pose: Pose,
			color: Color
		) {
			let squeeze: Double = 1 - 0.28 * abs(pose.gx)
			let w: Double = eyeSize.width * s * squeeze
			let minimumHeight: Double = eyeSize.width * s * 0.45
			let h: Double = max(minimumHeight, eyeSize.height * s * pose.open * (1 - min(1, pose.happy * 1.6)))
			let arcRadius: Double = eyeSize.width * s * 0.85
			for side in [-1.0, 1.0] {
				let x: Double = center.x + side * eyeSpacing * s / 2 * squeeze
				if pose.happy < 0.99 {
					var layer: GraphicsContext = context
					layer.opacity = 1 - min(1, pose.happy * 2)
					layer.fill(
						Path(ellipseIn: CGRect(x: x - w / 2, y: center.y - h / 2, width: w, height: h)),
						with: .color(color)
					)
				}
				if pose.happy > 0.5 {
					var arc = Path()
					arc.addArc(
						center: CGPoint(x: x, y: center.y + arcRadius * 0.65),
						radius: arcRadius,
						startAngle: .degrees(205),
						endAngle: .degrees(335),
						clockwise: false
					)
					var layer: GraphicsContext = context
					layer.opacity = (pose.happy - 0.5) * 2
					layer.stroke(arc, with: .color(color), style: .init(lineWidth: 0.045 * s, lineCap: .round))
				}
			}
		}
	}
}

// MARK: - Shimmer

extension View {
	/// The working label's shimmer: the text at about half strength, with a brighter band
	/// sweeping across it every two seconds. Still and at full strength under Reduce Motion
	/// or Increase Contrast.
	internal func chatShimmer() -> some View {
		modifier(ChatShimmer())
	}
}

private struct ChatShimmer: ViewModifier {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorSchemeContrast)
	private var contrast

	@Environment(\.colorScheme)
	private var colorScheme

	internal init() {}

	internal func body(content: Content) -> some View {
		let still: Bool = reduceMotion || contrast == .increased
		content
			.opacity(still ? 1 : (colorScheme == .dark ? 0.5 : 0.45))
			.overlay {
				if !still {
					TimelineView(.animation) { timeline in
						band(content, at: timeline.date.timeIntervalSinceReferenceDate)
					}
				}
			}
	}

	private func band(
		_ content: Content,
		at seconds: Double
	) -> some View {
		let progress: Double = seconds / 2 - (seconds / 2).rounded(.down)
		return content
			.mask {
				GeometryReader { proxy in
					let width: CGFloat = proxy.size.width
					LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
						.frame(width: width * 0.8)
						.offset(x: -width + 3 * width * progress - width * 0.4)
				}
			}
			.accessibilityHidden(true)
	}
}
