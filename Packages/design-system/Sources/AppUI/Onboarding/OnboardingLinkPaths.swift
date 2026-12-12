import QuartzCore
import SwiftUI

/// The app icons are bundled artwork. No URL handlers are queried or changed.
public struct OnboardingLinkPaths: View {
	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.appearsActive)
	private var active

	@SwiftUI.State
	private var start: CFTimeInterval = CACurrentMediaTime()

	private let names: [String] = ["Mail","Messages","Slack"]
	private let colors: [Color] = [.blue, .green, .pink]

	public init() {}

	private var motion: Bool { !reduceMotion }

	public var body: some View {
		ZStack {
			TimelineView(.animation(minimumInterval: 1 / 40, paused: !motion || !active)) { _ in
				let t = motion ? CACurrentMediaTime() - start : 0
				Canvas { context, _ in
					for i in 0..<3 {
						let shift = CGFloat(i - 1)
						let y0 = 120 + shift * 84
						let y1 = 120 + shift * 25
						let a = CGPoint(x: 76, y: y0)
						let b = CGPoint(x: 204, y: y1)
						var curve = Path()
						curve.move(to: a)
						curve.addCurve(
							to: b,
							control1: CGPoint(x: 137, y: y0),
							control2: CGPoint(x: 137, y: y1)
						)
						let stroke = StrokeStyle(lineWidth: 1.55, lineCap: .round)
						context.stroke(
							curve,
							with: .color(.primary.opacity(0.27)),
							style: stroke
						)
						let delay = Double(i) * 1.04
						let phase = (t + 3.12 - delay).truncatingRemainder(dividingBy: 3.12)
						let u = motion ? UnitCurve.easeInOut.value(at: min(1, phase / 1.1)) : 0.56
						let alpha = motion ? sin(min(1, phase / 1.1) * Double.pi) : 0
						if alpha > 0.001 {
							let section = curve.trimmedPath(from: max(0, u - 0.31), to: u)
							if let p = section.currentPoint {
								context.stroke(
									section,
									with: .linearGradient(
										Gradient(colors: [colors[i].opacity(0), colors[i].opacity(alpha)]),
										startPoint: CGPoint(x: p.x - 30, y: p.y),
										endPoint: p
									),
									style: stroke
								)
								context.drawLayer { halo in
									halo.addFilter(.blur(radius: 5))
									halo.fill(
										Path(ellipseIn: CGRect(
											x: p.x - 5,
											y: p.y - 5,
											width: 10,
											height: 10
										)),
										with: .color(colors[i].opacity(alpha * 0.68))
									)
								}
								context.fill(
									Path(ellipseIn: CGRect(
										x: p.x - 2.7,
										y: p.y - 2.7,
										width: 5.4,
										height: 5.4
									)),
									with: .color(colors[i].opacity(alpha))
								)
							}
						}
						var tip = Path()
						tip.move(to: CGPoint(x: b.x - 6.5, y: b.y - 5.5))
						tip.addLine(to: b)
						tip.addLine(to: CGPoint(x: b.x - 6.5, y: b.y + 5.5))
						context.stroke(
							tip,
							with: .color(.primary.opacity(0.50)),
							style: StrokeStyle(
								lineWidth: 1.65,
								lineCap: .round,
								lineJoin: .round
							)
						)
					}
				}
			}
			ForEach(0..<3, id:\.self) { i in
				OnboardingIcon(names[i], 73).shadow(
					color: .black.opacity(0.10),
					radius: 5,
					y: 3
				)
					.position(x: 36, y: CGFloat(36 + i*84))
			}
			OnboardingIcon("Arx", 130).shadow(
				color: .black.opacity(0.18),
				radius: 16,
				y: 8
			)
				.position(x: 271, y: 120)
		}
		.frame(width: 336, height: 240)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(localized: .appUI.onboarding.defaultBrowser.illustration))
	}
}
