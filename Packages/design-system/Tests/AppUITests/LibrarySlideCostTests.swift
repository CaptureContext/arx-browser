import AppKit
@testable import AppUI
import Foundation
import Observation
import SwiftUI
import Testing

/// What a frame of the Library's slide costs the main thread, and what it renders and lays out
/// (29 Nov 2026). The window is built as the main window builds it: the layout with the docked
/// sidebar, the pager with its Library and a page beside it, hosted far off every screen. The
/// slide's progress is stepped as the track's driver publishes it, each step laid out and
/// committed before the next, so a step is the work a display frame of the slide has to fit.
///
/// In Max's recording of 29 Nov the slide redrew on about one recorded frame in four (15 to 18
/// a second) while a space switch redrew on every one.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct LibrarySlideCostTests {
	#if DEBUG
	/// A frame of the slide renders nothing above the few views that draw it, updates none of the
	/// pager's slid layers and never resizes the page. The first frame, where the slide leaves its
	/// end, lays the sidebar out at the Library's width and renders only the layout above them.
	@Test
	internal func aFrameOfTheSlideRendersOnlyWhatMoves() {
		let window = SlidWindow()
		defer { window.close() }

		let opening: SlideRun = window.slide(from: 0, to: 1, steps: 20)
		let closing: SlideRun = window.slide(from: 1, to: 0, steps: 20)
		for run in [opening, closing] {
			#expect(run.middle["SidebarPager"] == nil, "\(run.middle)")
			#expect(run.middle["BrowserSidebarLayout"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarSlidLayer.update"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarLibraryPage"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarToolbar"] == nil, "\(run.middle)")
			#expect(run.first["SidebarPager"] == nil, "\(run.first)")
			#expect(run.middleResizes == 0)

			// What draws the slide still follows every frame of it.
			#expect((run.middle["SidebarLibraryMotion"] ?? 0) >= 18, "\(run.middle)")
		}

		// Opening, the first frame updates no slid layer either. Closing, the spaces' site
		// icons come back on that frame, which updates the layers that hold them.
		#expect(opening.first["SidebarSlidLayer.update"] == nil, "\(opening.first)")
	}
	#endif

	/// Prints what each frame of the slide costs. Off unless `ARX_LIBRARY_SLIDE_COST` is set;
	/// `ARX_LIBRARY_SLIDE_TABS` sets each space's tabs and `ARX_LIBRARY_SLIDE_STEPS` the frames
	/// of one slide.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_LIBRARY_SLIDE_COST"] != nil))
	internal func slidingTheLibrary() throws {
		let environment = ProcessInfo.processInfo.environment
		let tabs: Int = environment["ARX_LIBRARY_SLIDE_TABS"].flatMap(Int.init) ?? 40
		let steps: Int = environment["ARX_LIBRARY_SLIDE_STEPS"].flatMap(Int.init) ?? 30
		let window = SlidWindow(tabs: tabs)
		defer { window.close() }

		// Once to warm up, then three times each way.
		_ = window.slide(from: 0, to: 1, steps: steps)
		_ = window.slide(from: 1, to: 0, steps: steps)
		var runs: [(name: String, run: SlideRun)] = []
		for _ in 0..<3 {
			runs.append(("open", window.slide(from: 0, to: 1, steps: steps)))
			runs.append(("close", window.slide(from: 1, to: 0, steps: steps)))
		}
		var lines: [String] = []
		for name in ["open", "close"] {
			let chosen: [SlideRun] = runs.filter { $0.name == name }.map(\.run)
			let frames: [SlideFrame] = chosen.flatMap(\.frames)
			let instructions: [Double] = frames.map(\.instructions).sorted()
			let wall: [Double] = frames.map(\.wall).sorted()
			func percentile(
				_ values: [Double],
				_ share: Double
			) -> Double {
				values[min(values.count - 1, Int(Double(values.count) * share))]
			}
			let firstBodies: String = (chosen.first?.first ?? [:])
				.map { "\($0.key)=\($0.value)" }
				.sorted()
				.joined(separator: " ")
			let bodies: String = chosen
				.flatMap(\.middle)
				.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
				.map { "\($0.key)=\($0.value / chosen.count)" }
				.sorted()
				.joined(separator: " ")
			lines.append(String(
				format: "LIBRARY_SLIDE_COST %@ tabs=%d frames=%d instructions median=%.1fM p90=%.1fM max=%.1fM first=%.1fM | wall median=%.2fms p90=%.2fms max=%.2fms | page moves=%d resizes=%d | bodies per slide after its first frame: %@ | first frame: %@",
				name,
				tabs,
				frames.count,
				percentile(instructions, 0.5),
				percentile(instructions, 0.9),
				instructions.last ?? 0,
				chosen.map { $0.frames.first?.instructions ?? 0 }.sorted()[chosen.count / 2],
				percentile(wall, 0.5),
				percentile(wall, 0.9),
				wall.last ?? 0,
				chosen.map(\.pageMoves).reduce(0, +) / chosen.count,
				chosen.map(\.pageResizes).reduce(0, +) / chosen.count,
				bodies.isEmpty ? "none" : bodies,
				firstBodies.isEmpty ? "none" : firstBodies
			))
		}
		let idle: [Double] = window.idleFrames(count: 60).sorted()
		lines.append(String(format: "LIBRARY_SLIDE_COST idle frame instructions median=%.1fM", idle[idle.count / 2]))
		let report: String = lines.joined(separator: "\n")
		print(report)
		if let path = environment["ARX_LIBRARY_SLIDE_COST_OUT"] {
			try (report + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}
}

/// One slide, from one end to the other.
private struct SlideRun {
	/// What each frame cost.
	fileprivate var frames: [SlideFrame]

	/// The bodies rendered by the frames strictly between the ends, after the first, by name, all
	/// frames together.
	fileprivate var middle: [String: Int]

	/// The bodies rendered by the first frame, where the slide leaves its end.
	fileprivate var first: [String: Int]

	/// How often the page's view was moved, and resized, during the slide, its ends included.
	fileprivate var pageMoves: Int
	fileprivate var pageResizes: Int

	/// How often the page's view was resized by the frames strictly between the ends, after the
	/// first: closing, the page takes its width beside the sidebar as the slide sets out
	/// (26 Nov 2026).
	fileprivate var middleResizes: Int

	fileprivate init(
		frames: [SlideFrame],
		middle: [String: Int],
		first: [String: Int],
		pageMoves: Int,
		pageResizes: Int,
		middleResizes: Int
	) {
		self.frames = frames
		self.middle = middle
		self.first = first
		self.pageMoves = pageMoves
		self.pageResizes = pageResizes
		self.middleResizes = middleResizes
	}
}

private struct SlideFrame {
	/// Milliseconds on the clock.
	fileprivate var wall: Double

	/// Millions of instructions the main thread ran.
	fileprivate var instructions: Double

	fileprivate init(
		wall: Double,
		instructions: Double
	) {
		self.wall = wall
		self.instructions = instructions
	}
}

/// Millions of instructions the calling thread has run, on every kind of core
/// (`PROC_PIDTHREADCOUNTS`, as `SidebarScrollCostTests` reads them).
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

private func uuid(
	_ space: Int,
	_ index: Int
) -> UUID {
	UUID(uuidString: String(format: "00000000-0000-0000-%04x-%012x", space, index))!
}

/// The page's own view, which counts how often the layout moves it and resizes it.
private final class PageProbeView: NSView {
	fileprivate var moves: Int = 0
	fileprivate var resizes: Int = 0

	fileprivate override func setFrameOrigin(_ newOrigin: NSPoint) {
		if newOrigin != frame.origin { moves += 1 }
		super.setFrameOrigin(newOrigin)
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

/// The window's state the slide reads.
@MainActor
@Observable
private final class SlideInputs {
	fileprivate var spaces: [SidebarSpace]
	fileprivate var selectedSpaceID: UUID
	fileprivate var isLibraryOpen: Bool

	@ObservationIgnored
	fileprivate let libraryMotion: SidebarLibraryMotion

	fileprivate init(tabs: Int) {
		self.spaces = (0..<4).map { space in
			SidebarSpace(
				id: uuid(space, 0xFFFF),
				name: "Space \(space)",
				profileID: uuid(0xFF, 0),
				favorites: (0..<6).map { SidebarItem(id: .tab(uuid(0xFE, $0)), title: "Favorite \($0)") },
				savedItems: [],
				unpinnedTabs: (0..<tabs).map { index in
					SidebarItem(id: .tab(uuid(space, index)), title: "Tab \(index): a page title long enough to truncate", isPinned: false)
				},
				selectedID: .tab(uuid(space, 0)),
				url: URL(string: "https://example.com/\(space)")
			)
		}
		self.selectedSpaceID = uuid(0, 0xFFFF)
		self.isLibraryOpen = false
		self.libraryMotion = .init()
	}
}

/// Built as `MainView` builds the window's chrome: the slide is state above both the layout and
/// the pager, handed to each.
private struct SlidRoot: View {
	fileprivate let inputs: SlideInputs
	fileprivate let page: PageProbeView

	fileprivate var body: some View {
		BrowserSidebarLayout(
			isPinned: true,
			libraryMotion: inputs.libraryMotion,
			width: 260
		) {
			SidebarPager(
				spaces: inputs.spaces.map(\.summary),
				selectedSpaceID: inputs.selectedSpaceID,
				space: { [inputs] id in inputs.spaces.first { $0.id == id } },
				library: .init(
					isOpen: inputs.isLibraryOpen,
					motion: inputs.libraryMotion,
					sections: [.media, .downloads, .history, .spaces, .archive],
					selection: .history,
					setOpen: { [inputs] in inputs.isLibraryOpen = $0 },
					select: { _ in }
				),
				spaceMenu: { _ in AnyView(EmptyView()) },
				onSelectSpace: { [inputs] in inputs.selectedSpaceID = $0 },
				onAction: { _, _ in },
				onCopyURL: {}
			) {
				Color.clear.frame(height: 40)
			} libraryPanel: {
				ScrollView {
					LazyVStack(spacing: 0) {
						ForEach(0..<60, id: \.self) { index in
							SidebarLibraryRow(
								title: "Visited page \(index)",
								subtitle: "example.com",
								action: {},
								icon: { SidebarLibrarySiteIcon(key: nil) }
							)
						}
					}
				}
			}
		} page: {
			PageProbe(view: page)
		}
		.environment(\.sidebarHoverPreviews, .init(tabs: { _ in [:] }))
		.environment(\.sidebarTabHoverChanged) { _ in }
	}
}

@MainActor
private final class SlidWindow {
	private static let size: CGSize = .init(width: 1_200, height: 800)

	private let inputs: SlideInputs
	private let page: PageProbeView
	private let window: NSWindow
	private let host: NSHostingView<SlidRoot>

	fileprivate init(tabs: Int = 40) {
		self.inputs = .init(tabs: tabs)
		self.page = .init()
		self.host = NSHostingView(rootView: SlidRoot(inputs: inputs, page: page))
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
		settle()
	}

	/// Steps the progress from `start` to `end`, as the track's driver publishes it a frame at a
	/// time, and says what each frame cost and rendered. The Library opens or shuts at the end,
	/// as the track commits where it came to rest.
	fileprivate func slide(
		from start: CGFloat,
		to end: CGFloat,
		steps: Int
	) -> SlideRun {
		let moves: Int = page.moves
		let resizes: Int = page.resizes
		var middleResizes: Int = 0
		var frames: [SlideFrame] = []
		var middle: [String: Int] = [:]
		var first: [String: Int] = [:]
		for step in 1...steps {
			let progress: CGFloat = start + (end - start) * CGFloat(step) / CGFloat(steps)
			let isEnd: Bool = step == steps
			#if DEBUG
			RenderTrace.startRecording()
			SidebarRenderTrace.startRecording()
			#endif
			let wallStart: CFTimeInterval = CACurrentMediaTime()
			let instructionsStart: Double = threadInstructions()
			var transaction = Transaction()
			transaction.disablesAnimations = true
			let resizesBefore: Int = page.resizes
			withTransaction(transaction) {
				inputs.libraryMotion.set(progress, isAtRest: isEnd)
				if isEnd { inputs.isLibraryOpen = end == 1 }
			}
			frame()
			if step > 1, !isEnd { middleResizes += page.resizes - resizesBefore }
			frames.append(.init(
				wall: (CACurrentMediaTime() - wallStart) * 1_000,
				instructions: threadInstructions() - instructionsStart
			))
			#if DEBUG
			var rendered: [String: Int] = [:]
			do {
				for (name, count) in RenderTrace.counts ?? [:] { rendered[name, default: 0] += count }
				for (subject, count) in SidebarRenderTrace.views ?? [:] {
					let name: String = switch subject {
					case .pager: "SidebarPager"
					case .sidebar: "BrowserSidebar"
					case .rowFrame: "SidebarRowFrame"
					}
					rendered[name, default: 0] += count
				}
				let rows: Int = SidebarRenderTrace.counts?.values.reduce(0, +) ?? 0
				if rows > 0 { rendered["SidebarRow", default: 0] += rows }
			}
			if step == 1 {
				first = rendered
			} else if !isEnd {
				middle.merge(rendered, uniquingKeysWith: +)
			}
			RenderTrace.stopRecording()
			SidebarRenderTrace.stopRecording()
			#endif
		}
		settle()
		return .init(
			frames: frames,
			middle: middle,
			first: first,
			pageMoves: page.moves - moves,
			pageResizes: page.resizes - resizes,
			middleResizes: middleResizes
		)
	}

	fileprivate func close() {
		window.close()
	}

	/// What a frame costs when nothing changes, for comparison.
	fileprivate func idleFrames(count: Int) -> [Double] {
		(0..<count).map { _ in
			let start: Double = threadInstructions()
			frame()
			return threadInstructions() - start
		}
	}

	/// A display frame: SwiftUI's update, which it puts off to the run loop's turn, then the
	/// layout and the commit that follow it. The pages' own hosting views take what the pager
	/// hands them a turn later, so that turn is in the frame too.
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

	private func settle() {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}
