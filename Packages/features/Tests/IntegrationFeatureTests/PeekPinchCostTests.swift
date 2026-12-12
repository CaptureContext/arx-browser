import AppKit
import BrowserCore
import BrowserSurfaceClient
import Foundation
import Observation
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture

@testable import AppFeature
@testable import AppUI

/// What a frame of a pinch over a Peek costs, and what it renders and resizes (29 Nov 2026). The
/// card is the window's own `PeekCard` with its `PeekView`, whose page is a probe view the
/// surface mounts as the engine mounts a page; beside it the pane it was opened from recedes
/// with its own probe page. The fingers' scale is stepped as the pinch and its spring set it,
/// each step laid out and committed before the next, so a step is the work one display frame
/// of the pinch has to fit. Hosted far off every screen.
///
/// Before (develop at 2901e7f), the scale was `@State` in the card: every frame rendered the
/// card again and resized it, apart and together, and the page behind stayed as it was until
/// the close. Now apart still resizes the page on every frame, by design, but renders only leaf
/// modifiers; together resizes nothing.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.dependencies,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct PeekPinchCostTests {
	private typealias Metrics = BrowserMetrics.Peek.Pinch

	#if DEBUG
	/// Apart: the page grows with the fingers, laid out again on every frame (Max, 29 Nov 2026:
	/// it ends at the tab's size, so a scale would jump), each frame a little wider and never
	/// back; only the leaf modifiers render, never the card's body or its `PeekView` after the
	/// first frame; the page behind is never resized. At the tab's size the card's page is exactly
	/// the pane's, so the tab can take it without a resize. Back, the spring narrows it frame by
	/// frame to the card's own width, never stopping half way.
	@Test(.enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion keeps the card its size"))
	internal func apartThePageFollowsTheFingersAndOnlyTheLeavesRender() throws {
		let window = PinchWindow()
		defer { window.close() }

		let steps: Int = 20
		let run = window.pinch(from: 1, to: Metrics.fullExpansionScale, steps: steps)
		expectNoDifference(run.cardResizes, steps, "\(run.cardWidths)")
		expectNoDifference(run.paneResizes, 0)
		#expect(zip(run.cardWidths, run.cardWidths.dropFirst()).allSatisfy { $1 > $0 }, "\(run.cardWidths)")
		#expect((run.first["PeekCard"] ?? 0) <= 1, "\(run.first)")
		#expect(run.first["PeekView"] == nil, "\(run.first)")
		#expect(run.middle["PeekCard"] == nil, "\(run.middle)")
		#expect(run.middle["PeekView"] == nil, "\(run.middle)")
		#expect(run.middle["PinchRoot"] == nil, "\(run.middle)")
		#expect((run.middle["BrowserPeekCardFrame"] ?? 0) >= steps - 2, "\(run.middle)")
		#expect((run.middle["BrowserPeekPageWindow"] ?? 0) >= steps - 2, "\(run.middle)")

		// Laid out where and as large as the tab will show it.
		let card = try #require(window.cardPage)
		let pane = try #require(window.panePage)
		expectNoDifference(card.frame.size, pane.frame.size)
		expectNoDifference(card.convert(card.bounds, to: nil).minX, window.paneFrame.minX)

		// The spring back narrows it on every frame it moves, to the card's own width.
		let back = window.settle(to: 1, frames: 90)
		expectNoDifference(back.paneResizes, 0)
		let rest: CGFloat = BrowserMetrics.Peek.frame(inPane: window.paneFrame).width - BrowserPeekPinch.controlsWidth
		let widths: [CGFloat] = back.cardWidths.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
		#expect(zip(widths, widths.dropFirst()).allSatisfy { $1 < $0 }, "\(widths)")
		#expect(abs((widths.last ?? 0) - rest) < 0.5, "\(widths)")

		// One resize for each width it takes on the way, within a rounding of the layout.
		#expect(abs(back.cardResizes - widths.count) <= 1, "\(back.cardResizes) resizes for \(widths.count) widths")

		// Reversed mid-way apart: back at the card's width, not left half way.
		_ = window.pinch(from: 1, to: 1.15, steps: 6)
		let reversed = window.pinch(from: 1.15, to: 0.95, steps: 6)
		#expect(abs((reversed.cardWidths.last ?? 0) - rest) < 0.5, "\(reversed.cardWidths)")
	}

	/// Together: nothing is resized, nothing above the leaves renders, and the page behind follows
	/// every frame in its own modifier.
	@Test(.enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion keeps the card its size"))
	internal func togetherNothingIsResizedAndThePageBehindFollowsEveryFrame() {
		let window = PinchWindow()
		defer { window.close() }

		let run = window.pinch(from: 1, to: Metrics.restoredScale, steps: 20)
		expectNoDifference(run.cardResizes, 0)
		expectNoDifference(run.paneResizes, 0)
		// The card renders once as the pinch takes it (its owner), never after.
		#expect((run.first["PeekCard"] ?? 0) <= 1, "\(run.first)")
		#expect(run.first["PeekView"] == nil, "\(run.first)")
		#expect(run.middle["PeekCard"] == nil, "\(run.middle)")
		#expect(run.middle["PeekView"] == nil, "\(run.middle)")
		#expect(run.middle["PinchRoot"] == nil, "\(run.middle)")
		#expect((run.middle["BrowserPeekCardScale"] ?? 0) >= 18, "\(run.middle)")
		#expect((run.middle["BrowserPeekRecedeAmount"] ?? 0) >= 18, "\(run.middle)")

		// Together the card only scales, a transform on its layer: its page keeps its frame.
		let card = window.cardPage
		expectNoDifference(card?.frame.width, BrowserMetrics.Peek.frame(inPane: window.paneFrame).width - BrowserPeekPinch.controlsWidth)
		#expect((card?.convert(card?.bounds ?? .zero, to: nil).width ?? 0) < (card?.frame.width ?? 0), "drawn smaller than laid out")

		// Reversed, back apart and together again: still nothing resized.
		let reversed = window.pinch(from: Metrics.restoredScale, to: 0.95, steps: 10)
		expectNoDifference(reversed.cardResizes, 0)
		expectNoDifference(reversed.paneResizes, 0)
	}

	/// DEV-1528: scrolling the Peek's page, which takes the scroll as the engine's page does,
	/// renders no SwiftUI body and resizes nothing, behind the card or in it: the page behind,
	/// blurred and scaled back, and the card stay as they are, frame after frame.
	/// 12 Dec 2026, Max: closing a Peek with a pinch, "it doesn't get its content blurred
	/// progressively alongside the dismissal". The card's own page blurs with the fingers, frame
	/// by frame, toward the close's radius, and clears as they open again; the first frame
	/// renders the blur's leaf alone, not the card.
	@Test(.enabled(if: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion keeps the card its size"))
	internal func togetherThePeeksPageBlursWithTheFingers() throws {
		let window = PinchWindow()
		defer { window.close() }
		let host = try #require(window.cardPage?.superview)
		#expect(Self.blurRadius(of: host) < 0.1)

		var radii: [CGFloat] = []
		let steps: Int = 8
		for step in 1...steps {
			_ = window.pinch(from: 1 - 0.3 * CGFloat(step - 1) / CGFloat(steps), to: 1 - 0.3 * CGFloat(step) / CGFloat(steps), steps: 1)
			radii.append(Self.blurRadius(of: host))
		}
		#expect(zip(radii, radii.dropFirst()).allSatisfy { $1 >= $0 }, "\(radii)")
		#expect((radii.last ?? 0) > BrowserMetrics.Peek.dismissalBlurRadius * 0.5, "\(radii)")
		#expect((radii.last ?? 0) <= BrowserMetrics.Peek.dismissalBlurRadius + 0.001, "\(radii)")

		_ = window.pinch(from: 0.7, to: 1, steps: 4)
		#expect(Self.blurRadius(of: host) < 0.1)
	}

	/// The engine page's own blur on a host's layer, as BrowserSurfaceClient sets it.
	private static func blurRadius(of host: NSView) -> CGFloat {
		let filter = host.layer?.filters?.first { ($0 as? NSObject)?.value(forKey: "name") as? String == "arxSurfaceBlur" }
		return ((filter as? NSObject)?.value(forKey: "inputRadius") as? CGFloat) ?? 0
	}

	@Test
	internal func scrollingThePeeksPageRendersNothing() throws {
		let window = PinchWindow()
		defer { window.close() }

		let run = try window.scroll(frames: 40)
		expectNoDifference(run.cardResizes, 0)
		expectNoDifference(run.paneResizes, 0)
		expectNoDifference(run.first, [:])
		expectNoDifference(run.middle, [:])
		expectNoDifference(window.cardPage?.scrolls, 40)

		// And with nothing scrolling, an open Peek renders nothing frame after frame.
		let idle = window.run(steps: 30) { _ in }
		expectNoDifference(idle.first, [:])
		expectNoDifference(idle.middle, [:])
	}
	#endif

	/// Prints what each frame of a pinch costs. Off unless `ARX_PEEK_PINCH_COST` is set;
	/// `ARX_PEEK_PINCH_STEPS` sets the frames of one pinch.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_PEEK_PINCH_COST"] != nil))
	internal func pinchingAPeek() throws {
		let environment = ProcessInfo.processInfo.environment
		let steps: Int = environment["ARX_PEEK_PINCH_STEPS"].flatMap(Int.init) ?? 30
		let window = PinchWindow()
		defer { window.close() }

		// Once to warm up, then three times each way.
		_ = window.pinch(from: 1, to: Metrics.fullExpansionScale, steps: steps)
		_ = window.settle(to: 1, frames: 90)
		var runs: [(name: String, run: PinchRun)] = []
		for _ in 0..<3 {
			runs.append(("apart", window.pinch(from: 1, to: Metrics.fullExpansionScale, steps: steps)))
			runs.append(("settle-back", window.settle(to: 1, frames: 90)))
			runs.append(("together", window.pinch(from: 1, to: Metrics.restoredScale, steps: steps)))
			runs.append(("settle-up", window.settle(to: 1, frames: 90)))
		}
		var lines: [String] = []
		for name in ["apart", "settle-back", "together", "settle-up"] {
			let chosen: [PinchRun] = runs.filter { $0.name == name }.map(\.run)
			let frames: [PinchFrame] = chosen.flatMap(\.frames)
			let instructions: [Double] = frames.map(\.instructions).sorted()
			let wall: [Double] = frames.map(\.wall).sorted()
			func percentile(
				_ values: [Double],
				_ share: Double
			) -> Double {
				values.isEmpty ? 0 : values[min(values.count - 1, Int(Double(values.count) * share))]
			}
			let bodies: String = chosen
				.flatMap(\.middle)
				.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
				.map { "\($0.key)=\($0.value / chosen.count)" }
				.sorted()
				.joined(separator: " ")
			lines.append(String(
				format: "PEEK_PINCH_COST %@ frames=%d instructions median=%.1fM p90=%.1fM max=%.1fM | wall median=%.2fms p90=%.2fms max=%.2fms | card resizes=%d pane resizes=%d | bodies per pinch after its first frame: %@",
				name,
				frames.count,
				percentile(instructions, 0.5),
				percentile(instructions, 0.9),
				instructions.last ?? 0,
				percentile(wall, 0.5),
				percentile(wall, 0.9),
				wall.last ?? 0,
				chosen.map(\.cardResizes).reduce(0, +) / chosen.count,
				chosen.map(\.paneResizes).reduce(0, +) / chosen.count,
				bodies.isEmpty ? "none" : bodies
			))
		}
		let idle: [Double] = window.idleFrames(count: 60).sorted()
		lines.append(String(format: "PEEK_PINCH_COST idle frame instructions median=%.1fM", idle[idle.count / 2]))
		let report: String = lines.joined(separator: "\n")
		print(report)
		if let path = environment["ARX_PEEK_PINCH_COST_OUT"] {
			try (report + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}
}

/// One pinch or settle.
private struct PinchRun {
	fileprivate var frames: [PinchFrame]

	/// The bodies rendered by the frames after the first, by name, and by the first.
	fileprivate var middle: [String: Int]
	fileprivate var first: [String: Int]

	/// How often the card's page and the pane's page were resized, in all and after the first frame.
	fileprivate var cardResizes: Int
	fileprivate var middleCardResizes: Int
	fileprivate var paneResizes: Int
	fileprivate var cardWidths: [CGFloat]
}

private struct PinchFrame {
	/// Milliseconds on the clock.
	fileprivate var wall: Double

	/// Millions of instructions the main thread ran.
	fileprivate var instructions: Double
}

/// A page's view, which counts its resizes, and takes a scroll as a page does: its contents move
/// and redraw, and the scroll goes no further.
private final class PageProbeView: NSView {
	fileprivate var resizes: Int = 0
	fileprivate var scrolls: Int = 0

	fileprivate override func scrollWheel(with event: NSEvent) {
		scrolls += 1
		bounds.origin.y += event.scrollingDeltaY
		needsDisplay = true
	}

	fileprivate override func setFrameSize(_ newSize: NSSize) {
		if newSize != frame.size { resizes += 1 }
		super.setFrameSize(newSize)
	}
}

private struct PageProbe: NSViewRepresentable {
	fileprivate let view: PageProbeView

	fileprivate func makeNSView(context: Context) -> PageProbeView { view }

	fileprivate func updateNSView(
		_ view: PageProbeView,
		context: Context
	) {}
}

/// The window as the host builds it: the pane, receding behind the Peek, and the card over it.
private struct PinchRoot: View {
	fileprivate let store: StoreOf<PeekFeature>
	fileprivate let surface: BrowserSurfaceClient
	fileprivate let motion: BrowserPeekPinchMotion
	fileprivate let closeBlurFader: BrowserSurfaceBlurFader
	fileprivate let pane: PageProbeView
	fileprivate let paneFrame: CGRect
	fileprivate let paneID: UUID

	fileprivate var body: some View {
		let _ = RenderTrace.body("PinchRoot")
		ZStack(alignment: .topLeading) {
			PageProbe(view: pane)
				.frame(width: paneFrame.width, height: paneFrame.height)
				.browserRecedesBehindPeek(paneID: paneID, tabID: nil)
				.offset(x: paneFrame.minX, y: paneFrame.minY)
			PeekCard(
				store: store,
				surface: surface,
				motion: motion,
				card: BrowserMetrics.Peek.frame(inPane: paneFrame),
				expanded: BrowserMetrics.Peek.expandedFrame(inPane: paneFrame),
				shortcuts: []
			)
		}
		.frame(width: PinchWindow.size.width, height: PinchWindow.size.height, alignment: .topLeading)
		.environment(\.browserRecedingPage, .init(paneID: paneID, tabID: nil))
		.environment(\.browserPeekPinchMotion, motion)
		.environment(\.browserPeekCloseBlurFader, closeBlurFader)
	}
}

@MainActor
private final class PinchWindow {
	fileprivate static let size: CGSize = .init(width: 1_200, height: 800)

	fileprivate let paneFrame: CGRect = .init(x: 248, y: 8, width: 944, height: 784)
	fileprivate let motion: BrowserPeekPinchMotion = .init()
	fileprivate let closeBlurFader: BrowserSurfaceBlurFader = .init(fraction: 0)
	fileprivate let pane: PageProbeView = .init()
	fileprivate private(set) var cardPage: PageProbeView?
	private let peekID: UUID = UUID(1_425)
	private let window: NSWindow
	private let host: NSHostingView<PinchRoot>

	fileprivate var panePage: PageProbeView? { pane }

	fileprivate init() {
		var mounted: PageProbeView?
		let surface = BrowserSurfaceClient(
			attach: { _, host in
				if let mounted, mounted.superview === host { return }
				let view = mounted ?? PageProbeView(frame: host.bounds)
				view.frame = host.bounds
				view.autoresizingMask = [.width, .height]
				host.addSubview(view)
				mounted = view
			},
			detach: { _ in }
		)
		let tab = BrowserCore.Tab(
			id: .init(rawValue: UUID(1_426)),
			profileID: .init(rawValue: UUID(1)),
			restoration: .init(title: "Peeked", url: URL(string: "https://peek.example")!)
		)
		var state = PeekFeature.State(
			id: peekID,
			source: .init(
				windowID: UUID(1_427),
				paneID: UUID(1_428),
				tabID: nil,
				spaceID: .init(rawValue: UUID(1_429)),
				profileID: tab.profileID,
				identity: "Default"
			),
			tab: tab,
			isTemporary: true
		)
		state.viewer.tab = tab

		// Loaded, so the card's page isn't blurred for its load.
		state.firstLoad = .done
		let store = Store(initialState: state) { PeekFeature() }
		self.host = NSHostingView(rootView: PinchRoot(
			store: store,
			surface: surface,
			motion: motion,
			closeBlurFader: closeBlurFader,
			pane: pane,
			paneFrame: paneFrame,
			paneID: state.source.paneID
		))
		host.frame = CGRect(origin: .zero, size: Self.size)


		// In the window server's list, so its layers are committed, but far off every screen.
		self.window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: Self.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		window.orderFrontRegardless()
		settleWindow()
		cardPage = mounted

		// As the window's Peek host wires it.
		motion.didStep = { [closeBlurFader] scale in
			closeBlurFader.fraction = BrowserPeekPinch.restoration(scale: scale)
		}
	}

	/// Moves the fingers from `start` to `end` in `steps` frames.
	fileprivate func pinch(
		from start: CGFloat,
		to end: CGFloat,
		steps: Int
	) -> PinchRun {
		run(steps: steps) { step in
			self.motion.track(start + (end - start) * CGFloat(step) / CGFloat(steps), owner: self.peekID)
		}
	}

	/// Lets the spring take the card to `target`, a display frame at a time.
	fileprivate func settle(
		to target: CGFloat,
		frames: Int
	) -> PinchRun {
		motion.settleByHand(to: target)
		return run(steps: frames) { step in
			self.motion.stepSettle(at: Double(step) / 120)
		}
	}

	/// Scrolls the card's page, a wheel event a display frame, as a trackpad does, delivered by
	/// the window to the view under the pointer.
	fileprivate func scroll(frames: Int) throws -> PinchRun {
		let page = try #require(cardPage)
		let centre: CGPoint = page.convert(CGPoint(x: page.bounds.midX, y: page.bounds.midY), to: nil)
		let target: NSView? = host.hitTest(host.convert(centre, from: nil))
		#expect(target === page, "the card's page is under the pointer: \(String(describing: target))")
		return run(steps: frames) { _ in
			guard
				let wheel = CGEvent(
					scrollWheelEvent2Source: nil,
					units: .pixel,
					wheelCount: 1,
					wheel1: -8,
					wheel2: 0,
					wheel3: 0
				),
				let event = NSEvent(cgEvent: wheel)
			else { return }

			target?.scrollWheel(with: event)
		}
	}

	fileprivate func run(
		steps: Int,
		move: (Int) -> Void
	) -> PinchRun {
		let card: PageProbeView? = cardPage
		let cardBefore: Int = card?.resizes ?? 0
		let paneBefore: Int = pane.resizes
		var middleCardResizes: Int = 0
		var frames: [PinchFrame] = []
		var middle: [String: Int] = [:]
		var first: [String: Int] = [:]
		var widths: [CGFloat] = []
		for step in 1...steps {
			#if DEBUG
			RenderTrace.startRecording()
			#endif
			let resizesBefore: Int = card?.resizes ?? 0
			let wallStart: CFTimeInterval = CACurrentMediaTime()
			let instructionsStart: Double = threadInstructions()
			move(step)
			frame()
			frames.append(.init(
				wall: (CACurrentMediaTime() - wallStart) * 1_000,
				instructions: threadInstructions() - instructionsStart
			))
			if step > 1 { middleCardResizes += (card?.resizes ?? 0) - resizesBefore }
			widths.append(card?.frame.width ?? 0)
			#if DEBUG
			if step == 1 {
				first = RenderTrace.counts ?? [:]
			} else {
				middle.merge(RenderTrace.counts ?? [:], uniquingKeysWith: +)
			}
			RenderTrace.stopRecording()
			#endif
		}
		settleWindow()
		return .init(
			frames: frames,
			middle: middle,
			first: first,
			cardResizes: (card?.resizes ?? 0) - cardBefore,
			middleCardResizes: middleCardResizes,
			paneResizes: pane.resizes - paneBefore,
			cardWidths: widths
		)
	}

	fileprivate func close() {
		window.close()
	}

	fileprivate func idleFrames(count: Int) -> [Double] {
		(0..<count).map { _ in
			let start: Double = threadInstructions()
			frame()
			return threadInstructions() - start
		}
	}

	/// A display frame: SwiftUI's update, then the layout and the commit that follow it.
	private func frame() {
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(mode: .default, before: .now)
		host.layoutSubtreeIfNeeded()
		host.displayIfNeeded()
		CATransaction.flush()
		RunLoop.main.run(mode: .default, before: .now)
		host.layoutSubtreeIfNeeded()
		CATransaction.flush()
	}

	private func settleWindow() {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}

/// Millions of instructions the calling thread has run, on every kind of core
/// (`PROC_PIDTHREADCOUNTS`, as `LibrarySlideCostTests` reads them).
private func threadInstructions() -> Double {
	var threadID: UInt64 = 0
	pthread_threadid_np(nil, &threadID)
	let flavor: Int32 = 34
	let header: Int = 8
	let record: Int = 40
	var buffer = [UInt8](repeating: 0, count: header + record * 4)
	let size: Int32 = buffer.withUnsafeMutableBytes { bytes in
		proc_pidinfo(getpid(), flavor, threadID, bytes.baseAddress, Int32(bytes.count))
	}
	guard size >= Int32(header + record) else { return 0 }

	return buffer.withUnsafeBytes { bytes in
		let levels = Int(bytes.loadUnaligned(as: UInt16.self))
		var total: UInt64 = 0
		for level in 0..<min(levels, 4) where header + record * (level + 1) <= Int(size) {
			total += bytes.loadUnaligned(fromByteOffset: header + record * level, as: UInt64.self)
		}
		return Double(total) / 1_000_000
	}
}
