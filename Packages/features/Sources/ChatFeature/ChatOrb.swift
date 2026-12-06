import AgentClient
import SwiftUI

// A compact re-creation of five ThinkingOrbs designs (github.com/haplollc/ThinkingOrbs, MIT,
// itself a port of Jakub Antalik's web thinking-orbs): 3D dot clouds, rotated, depth-shaded,
// z-sorted, grayscale only, at the reference's tuning for small inline status lines.

/// Which orb a turn shows, from what it's doing now.
internal enum ChatOrbDesign: Equatable, Sendable {
	/// Particles on tilted orbits: busy between tools, before writing.
	case working
	/// A scan meridian sweeps a globe: reading or searching a page.
	case searching
	/// A constellation wires itself: any other browser tool.
	case connecting
	/// An undulating sash: writing the answer.
	case composing
	/// A ring slowly morphing: waiting on the model.
	case breathing

	/// The design for the turn's current step. A running tool wins, reading tools as
	/// searching; then an answer with text is composing; a reply that has used tools but
	/// isn't writing yet is working; otherwise, and while waiting to retry, breathing.
	internal init(
		turn: ChatTurn,
		reply: AgentMessage?
	) {
		if turn.retry != nil {
			self = .breathing
		} else if let tool = reply?.tools.last(where: { turn.runningTools.contains($0.id) }) {
			self = Self.reads(tool.name) ? .searching : .connecting
		} else if !turn.runningTools.isEmpty {
			self = .connecting
		} else if reply?.text.isEmpty == false {
			self = .composing
		} else if reply?.tools.isEmpty == false {
			self = .working
		} else {
			self = .breathing
		}
	}

	/// Tools that read or search pages rather than act on them.
	private static let readingTools: Set<String> = [
		"read", "find", "find in page", "links", "inspect", "capture", "pdf", "history", "inventory",
	]

	private static func reads(_ name: String) -> Bool {
		let readable: String = ChatToolName.readable(name).lowercased()
		return readingTools.contains(readable)
			|| ["search", "fetch", "read"].contains { readable.contains($0) }
	}
}

/// The in-progress orb beside "Thinking…". It crossfades when the design changes and holds
/// one still frame under Reduce Motion.
internal struct ChatOrb: View {
	internal let design: ChatOrbDesign
	internal let size: CGFloat

	/// Holds one still frame as under Reduce Motion, for snapshots.
	internal let forcesStill: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorScheme)
	private var colorScheme

	internal init(
		design: ChatOrbDesign,
		size: CGFloat,
		forcesStill: Bool = false
	) {
		self.design = design
		self.size = size
		self.forcesStill = forcesStill
	}

	internal var body: some View {
		ZStack {
			Group {
				if reduceMotion || forcesStill {
					// One still, representative frame.
					canvas(t: 0.6)
				} else {
					TimelineView(.animation) { timeline in
						canvas(t: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3_600) * design.tuning.speed)
					}
				}
			}
			.id(design)
			.transition(.opacity)
		}
		.animation(.easeInOut(duration: 0.3), value: design)
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}

	private func canvas(t: Double) -> some View {
		let dark: Bool = colorScheme == .dark
		let design: ChatOrbDesign = design
		return Canvas { context, box in
			let frame: Frame = design.frame(t: t)
			let scale: Double = min(box.width, box.height) / Geometry.side
			context.translateBy(x: (box.width - Geometry.side * scale) / 2, y: (box.height - Geometry.side * scale) / 2)
			context.scaleBy(x: scale, y: scale)
			for line in frame.lines {
				var path = Path()
				path.move(to: CGPoint(x: line.x1, y: line.y1))
				path.addLine(to: CGPoint(x: line.x2, y: line.y2))
				context.opacity = line.a
				context.stroke(path, with: .color(Self.ink(line.white, dark: dark)), lineWidth: line.w)
			}
			for dot in frame.dots {
				context.opacity = dot.a
				let rect = CGRect(x: dot.x - dot.r, y: dot.y - dot.r, width: dot.r * 2, height: dot.r * 2)
				context.fill(Path(ellipseIn: rect), with: .color(Self.ink(dot.white, dark: dark)))
			}
		}
	}

	/// Matte grayscale, mirrored on a dark ground so near dots read bright.
	private static func ink(
		_ white: Double,
		dark: Bool
	) -> Color {
		let w: Double = min(1, max(0, white))
		return Color(white: dark ? 1 - w : w)
	}
}

// MARK: - Tuning

extension ChatOrbDesign {
	/// The reference's small-size tuning: fewer and bigger dots.
	fileprivate struct Tuning {
		var speed: Double
		var count: Double
		var radius: Double
		var scanMultiplier: Double
		var bandMultiplier: Double
		var wobbleMultiplier: Double

		init(
			speed: Double,
			count: Double,
			radius: Double,
			scanMultiplier: Double = 1,
			bandMultiplier: Double = 1,
			wobbleMultiplier: Double = 1
		) {
			self.speed = speed
			self.count = count
			self.radius = radius
			self.scanMultiplier = scanMultiplier
			self.bandMultiplier = bandMultiplier
			self.wobbleMultiplier = wobbleMultiplier
		}
	}

	fileprivate var tuning: Tuning {
		switch self {
		case .working: .init(speed: 3.9, count: 0.238, radius: 2.4)
		case .searching: .init(speed: 2.665, count: 0.105, radius: 1.75, scanMultiplier: 4.335)
		case .connecting: .init(speed: 6.63, count: 0.25, radius: 1.52)
		case .composing: .init(speed: 3.12, count: 0.051, radius: 1.073, bandMultiplier: 4.94)
		case .breathing: .init(speed: 3.78, count: 0.028, radius: 1.622, bandMultiplier: 3.968, wobbleMultiplier: 0.565)
		}
	}

	fileprivate func frame(t: Double) -> ChatOrb.Frame {
		switch self {
		case .working: ChatOrb.Geometry.orbits(t, tuning)
		case .searching: ChatOrb.Geometry.globe(t, tuning)
		case .connecting: ChatOrb.Geometry.web(t, tuning)
		case .composing: ChatOrb.Geometry.ribbon(t, tuning, faceOn: false)
		case .breathing: ChatOrb.Geometry.ribbon(t, tuning, faceOn: true)
		}
	}
}

// MARK: - Geometry

extension ChatOrb {
	fileprivate struct Dot {
		var x: Double
		var y: Double
		var z: Double
		var r: Double
		var white: Double
		var a: Double
	}

	fileprivate struct Line {
		var x1: Double
		var y1: Double
		var x2: Double
		var y2: Double
		var white: Double
		var a: Double
		var w: Double
	}

	fileprivate struct Frame {
		var dots: [Dot]
		var lines: [Line]
	}

	fileprivate enum Geometry {
		/// The canvas the designs are laid out in; drawn scaled to the view.
		static let side: Double = 20

		static func hash(
			_ a: Double,
			_ b: Double
		) -> Double {
			let h: Double = sin(a * 12.9898 + b * 78.233) * 43758.5453
			return h - h.rounded(.down)
		}

		static func noise(
			_ x: Double,
			_ y: Double
		) -> Double {
			let xi: Double = x.rounded(.down)
			let yi: Double = y.rounded(.down)
			var fx: Double = x - xi
			var fy: Double = y - yi
			fx = fx * fx * (3 - 2 * fx)
			fy = fy * fy * (3 - 2 * fy)
			let a: Double = hash(xi, yi)
			let b: Double = hash(xi + 1, yi)
			let c: Double = hash(xi, yi + 1)
			let d: Double = hash(xi + 1, yi + 1)
			return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
		}

		/// Even directions on a unit sphere.
		static func fibonacci(
			_ i: Int,
			_ n: Int
		) -> (x: Double, y: Double, z: Double) {
			let golden: Double = Double.pi * (3 - 5.0.squareRoot())
			let y: Double = 1 - (2 * (Double(i) + 0.5)) / Double(n)
			let radius: Double = (1 - y * y).squareRoot()
			let a: Double = Double(i) * golden
			return (radius * cos(a), y, radius * sin(a))
		}

		static func angleDelta(
			_ a: Double,
			_ b: Double
		) -> Double {
			atan2(sin(a - b), cos(a - b))
		}

		static func fraction(_ x: Double) -> Double { x - x.rounded(.down) }

		/// JavaScript's `Math.round`, as the reference counts with it.
		static func roundHalfUp(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

		/// Dot radii were tuned for a 300 pt frame and scale sub-linearly.
		static var radiusScale: Double { pow(side / 300, 0.6) }

		/// A list count scaled linearly.
		static func count(
			_ base: Double,
			_ scale: Double
		) -> Int {
			max(1, Int(roundHalfUp(base * scale)))
		}

		/// A 2-D lattice: each side takes √scale so the total scales by `scale`.
		static func lattice(
			_ a: Double,
			_ b: Double,
			_ scale: Double
		) -> (Int, Int) {
			let root: Double = scale.squareRoot()
			return (max(2, Int(roundHalfUp(a * root))), max(2, Int(roundHalfUp(b * root))))
		}

		struct Projector {
			let st: Double
			let ct: Double
			let sy: Double
			let cy: Double
			let scale: Double

			init(
				yaw: Double,
				tilt: Double,
				scale: Double
			) {
				self.st = sin(tilt)
				self.ct = cos(tilt)
				self.sy = sin(yaw)
				self.cy = cos(yaw)
				self.scale = scale
			}

			func callAsFunction(
				_ x: Double,
				_ y: Double,
				_ z: Double
			) -> (x: Double, y: Double, z: Double) {
				let x1: Double = x * cy + z * sy
				let z1: Double = -x * sy + z * cy
				let y1: Double = y * ct - z1 * st
				let z2: Double = y * st + z1 * ct
				return (side / 2 + x1 * scale, side / 2 - y1 * scale, z2)
			}
		}

		/// Drops invisible marks, clamps radii and sorts far to near.
		static func finalize(_ frame: Frame) -> Frame {
			let dots: [Dot] = frame.dots.enumerated()
				.filter { $0.element.a >= 0.02 }
				.sorted { $0.element.z != $1.element.z ? $0.element.z < $1.element.z : $0.offset < $1.offset }
				.map { pair in
					var dot: Dot = pair.element
					dot.r = max(0.3, dot.r)
					return dot
				}
			return Frame(dots: dots, lines: frame.lines.filter { $0.a >= 0.02 })
		}

		/// Working: particles running on tilted orbits over their faint paths.
		static func orbits(
			_ t: Double,
			_ tuning: ChatOrbDesign.Tuning
		) -> Frame {
			let ring: Double = (side / 2) * 0.82
			let project = Projector(yaw: t * 0.12, tilt: 0.3, scale: 1)
			let orbitCount: Int = count(12, tuning.count)
			let ghostCount: Int = count(40, tuning.count)
			let particles: Int = 3
			var frame = Frame(dots: [], lines: [])

			for orbit in 0..<orbitCount {
				let h1: Double = hash(Double(orbit), 1.7)
				let h2: Double = hash(Double(orbit), 5.2)
				let h3: Double = hash(Double(orbit), 8.9)
				let orbitRadius: Double = ring * (0.45 + 0.52 * h1)
				let theta: Double = h1 * 2 * Double.pi
				let phi: Double = acos(2 * h2 - 1)
				let nx: Double = sin(phi) * cos(theta)
				let ny: Double = cos(phi)
				let nz: Double = sin(phi) * sin(theta)
				let length: Double = max(1e-6, (ny * ny + nx * nx).squareRoot())
				let ux: Double = -ny / length
				let uy: Double = nx / length
				let uz: Double = 0
				let vx: Double = ny * uz - nz * uy
				let vy: Double = nz * ux - nx * uz
				let vz: Double = nx * uy - ny * ux
				let speed: Double = (0.25 + 0.55 * h3) * (h3 > 0.5 ? 1 : -1)

				func point(_ a: Double) -> (x: Double, y: Double, z: Double) {
					project(
						(ux * cos(a) + vx * sin(a)) * orbitRadius,
						(uy * cos(a) + vy * sin(a)) * orbitRadius,
						(uz * cos(a) + vz * sin(a)) * orbitRadius
					)
				}

				for k in 0..<ghostCount {
					let p = point(Double(k) / Double(ghostCount) * 2 * Double.pi)
					let depth: Double = (p.z / orbitRadius + 1) / 2
					frame.dots.append(.init(
						x: p.x, y: p.y, z: p.z,
						r: 0.9 * tuning.radius * radiusScale,
						white: 0.72,
						a: 0.5 * (0.4 + 0.6 * depth)
					))
				}
				for m in 0..<particles {
					let p = point(t * speed + Double(m) / Double(particles) * 2 * Double.pi + h2 * 6)
					let depth: Double = (p.z / orbitRadius + 1) / 2
					frame.dots.append(.init(
						x: p.x, y: p.y, z: p.z,
						r: (1.2 + 1.6 * depth) * tuning.radius * radiusScale,
						white: 0.3 - 0.22 * depth,
						a: 1
					))
				}
			}
			return finalize(frame)
		}

		/// Searching: a dotted globe; a meridian sweeps it as a ripple of bigger, darker dots.
		static func globe(
			_ t: Double,
			_ tuning: ChatOrbDesign.Tuning
		) -> Frame {
			let spin: Double = 0.5
			let project = Projector(yaw: t * spin, tilt: 0.4 + 0.06 * sin(t * 0.35), scale: (side / 2) * 0.82)
			let scan: Double = t * (spin + (1.7 - spin) * tuning.scanMultiplier)
			let dim: Double = 0.45
			let (latitudeRings, longitudeDensity) = lattice(17, 44, tuning.count)
			var frame = Frame(dots: [], lines: [])

			for li in 0...latitudeRings {
				let latitude: Double = -Double.pi / 2 + Double(li) / Double(latitudeRings) * Double.pi
				let longitudes: Int = max(1, Int(roundHalfUp(abs(cos(latitude)) * Double(longitudeDensity))))
				for lj in 0..<longitudes {
					let longitude: Double = Double(lj) / Double(longitudes) * 2 * Double.pi
					let p = project(cos(latitude) * cos(longitude), sin(latitude), cos(latitude) * sin(longitude))
					let depth: Double = (p.z + 1) / 2
					let d: Double = angleDelta(longitude + t * spin, scan)
					let boost: Double = exp(-(d * d) / 0.18) * max(0, p.z)
					frame.dots.append(.init(
						x: p.x, y: p.y, z: p.z,
						r: ((0.6 + 1.7 * depth) * tuning.radius + boost) * radiusScale,
						white: 0.62 - 0.54 * depth,
						a: dim + (1 - dim) * min(1, boost)
					))
				}
			}
			return finalize(frame)
		}

		/// Connecting: wandering nodes, edges between neighbours, packets running along them.
		static func web(
			_ t: Double,
			_ tuning: ChatOrbDesign.Tuning
		) -> Frame {
			let project = Projector(yaw: t * 0.12, tilt: 0.32, scale: (side / 2) * 0.8)
			let nodeCount: Int = count(30, tuning.count)
			let signals: Int = count(5, tuning.count)
			let threshold: Double = 0.72
			let nodeRadius: Double = 1.4 * tuning.radius
			let nodeRadiusDepth: Double = 1.8 * tuning.radius
			var frame = Frame(dots: [], lines: [])

			let nodes: [(x: Double, y: Double, z: Double)] = (0..<nodeCount).map { i in
				let fi: Double = Double(i)
				let d = fibonacci(i, nodeCount)
				let x: Double = d.x + 0.6 * (noise(fi * 0.31 + 9, t * 0.24) - 0.5)
				let y: Double = d.y + 0.6 * (noise(fi * 0.53 + 27, t * 0.21) - 0.5)
				let z: Double = d.z + 0.6 * (noise(fi * 0.77 + 55, t * 0.27) - 0.5)
				let l: Double = (x * x + y * y + z * z).squareRoot()
				return (x / l, y / l, z / l)
			}

			for i in 0..<nodeCount {
				for j in (i + 1)..<max(i + 1, nodeCount) {
					let dx: Double = nodes[i].x - nodes[j].x
					let dy: Double = nodes[i].y - nodes[j].y
					let dz: Double = nodes[i].z - nodes[j].z
					let distance: Double = (dx * dx + dy * dy + dz * dz).squareRoot()
					guard distance < threshold
					else { continue }

					let a = project(nodes[i].x, nodes[i].y, nodes[i].z)
					let b = project(nodes[j].x, nodes[j].y, nodes[j].z)
					let depth: Double = ((a.z + b.z) / 2 + 1) / 2
					frame.lines.append(.init(
						x1: a.x, y1: a.y, x2: b.x, y2: b.y,
						white: 0.42,
						a: (1 - distance / threshold) * (0.3 + 0.55 * depth),
						w: max(0.6, 0.8 * radiusScale)
					))
				}
			}
			for (i, node) in nodes.enumerated() {
				let p = project(node.x, node.y, node.z)
				let depth: Double = (p.z + 1) / 2
				let pulse: Double = 1 + 0.25 * sin(t * 1.4 + Double(i) * 2.7)
				frame.dots.append(.init(
					x: p.x, y: p.y, z: p.z,
					r: (nodeRadius + nodeRadiusDepth * depth) * pulse * radiusScale,
					white: 0.55 - 0.45 * depth,
					a: 1
				))
			}
			for s in 0..<signals {
				let fs: Double = Double(s)
				let segment: Double = (t * 0.55 + fs * 7.31).rounded(.down)
				let a: Int = Int((hash(segment, fs * 3.1 + 1.7) * Double(nodeCount)).rounded(.down))
				let b: Int = Int((hash(segment, fs * 5.7 + 4.2) * Double(nodeCount)).rounded(.down))
				guard a != b
				else { continue }

				let f: Double = fraction(t * 0.55 + fs * 7.31)
				let x: Double = nodes[a].x + (nodes[b].x - nodes[a].x) * f
				let y: Double = nodes[a].y + (nodes[b].y - nodes[a].y) * f
				let z: Double = nodes[a].z + (nodes[b].z - nodes[a].z) * f
				let l: Double = max(1e-6, (x * x + y * y + z * z).squareRoot())
				let p = project(x / l, y / l, z / l)
				let depth: Double = (p.z + 1) / 2
				frame.dots.append(.init(
					x: p.x, y: p.y, z: p.z,
					r: (nodeRadius * 1.5 + nodeRadiusDepth * depth) * radiusScale,
					white: 0.05,
					a: 0.5 + 0.5 * depth
				))
			}
			return finalize(frame)
		}

		/// Composing: a multi-lane sash undulating around a ghost sphere. Breathing (`faceOn`):
		/// the same band seen face-on as a ring whose radius breathes.
		static func ribbon(
			_ t: Double,
			_ tuning: ChatOrbDesign.Tuning,
			faceOn: Bool
		) -> Frame {
			let radius: Double = (side / 2) * 0.78
			let cameraTilt: Double = 0.3
			let project = Projector(yaw: 0, tilt: cameraTilt, scale: 1)
			var frame = Frame(dots: [], lines: [])

			if !faceOn {
				let ghostCount: Int = count(150, tuning.count)
				for i in 0..<ghostCount {
					let d = fibonacci(i, ghostCount)
					let p = project(d.x * radius, d.y * radius, d.z * radius)
					let depth: Double = (p.z / radius + 1) / 2
					frame.dots.append(.init(x: p.x, y: p.y, z: p.z, r: 0.8 * radiusScale, white: 0.78, a: 0.1 + 0.22 * depth))
				}
			}

			// The band's plane. The reference freezes its spin for both designs.
			let planeTilt: Double = faceOn ? -cameraTilt : 0.55
			let vy: Double = cos(planeTilt)
			let vz: Double = sin(planeTilt)
			let ny: Double = -vz
			let nz: Double = vy

			let wobbleAmplitude: Double = 0.23 * tuning.wobbleMultiplier
			let baseRadius: Double = faceOn ? radius / (1 + 0.85 * wobbleAmplitude) : radius
			let (lanes0, segments) = lattice(5, 88, tuning.count)
			let lanes: Int = max(1, Int(roundHalfUp(Double(lanes0) * tuning.bandMultiplier)))
			let middle: Double = Double(lanes - 1) / 2

			for lane in 0..<lanes {
				let fl: Double = Double(lane)
				let laneOffset: Double = (fl - middle) * 0.075
				let edge: Double = abs(fl - middle) / max(1, middle)
				for k in 0..<segments {
					let a: Double = Double(k) / Double(segments) * 2 * Double.pi
					let wobble: Double = (0.16 * sin(a * 3 - t * 1.7 + fl * 0.22) + 0.07 * sin(a * 5 + t * 1.1))
						* tuning.wobbleMultiplier
					let radial: Double = faceOn ? 1 + wobble : 1
					let offset: Double = faceOn ? laneOffset : laneOffset + wobble
					let x: Double = cos(a)
					let y: Double = vy * sin(a) + ny * offset
					let z: Double = vz * sin(a) + nz * offset
					let l: Double = (x * x + y * y + z * z).squareRoot()
					let r: Double = baseRadius * radial
					let p = project(x / l * r, y / l * r, z / l * r)
					let depth: Double = (p.z / radius + 1) / 2
					frame.dots.append(.init(
						x: p.x, y: p.y, z: p.z,
						r: (1.1 + 1.7 * depth) * tuning.radius * (1 - 0.25 * edge) * radiusScale,
						white: 0.52 - 0.44 * depth + 0.18 * edge,
						a: 0.4 + 0.6 * depth
					))
				}
			}
			return finalize(frame)
		}
	}
}
