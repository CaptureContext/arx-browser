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
	/// pager's slid layers and, with live resize off, never resizes the page. The first frame,
	/// where the slide leaves its end, lays the sidebar out at the Library's width and renders only
	/// the layout above them.
	@Test
	internal func aFrameOfTheSlideRendersOnlyWhatMoves() {
		let window = SlidWindow(pageFollowsLibrary: false)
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

	/// With live resize on, the page takes a new width on every frame of the slide and none at
	/// either end that the frames before didn't lead to, so it doesn't jump as the Library opens
	/// or as it sets out to shut. Its far edge stays at the window's. Nothing more renders than
	/// with it off: the page is laid out again, and only the modifiers that draw the slide run.
	@Test
	internal func withLiveResizeThePageFollowsEveryFrame() throws {
		let window = SlidWindow(pageFollowsLibrary: true)
		defer { window.close() }

		let steps: Int = 20
		let opening: SlideRun = window.slide(from: 0, to: 1, steps: steps)
		let closing: SlideRun = window.slide(from: 1, to: 0, steps: steps)
		for run in [opening, closing] {
			#expect(run.middle["SidebarPager"] == nil, "\(run.middle)")
			#expect(run.middle["BrowserSidebarLayout"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarSlidLayer.update"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarLibraryPage"] == nil, "\(run.middle)")
			#expect(run.middle["SidebarToolbar"] == nil, "\(run.middle)")
			#expect(run.first["SidebarPager"] == nil, "\(run.first)")
			#expect(run.middleResizes == steps - 2, "\(run.pageWidths)")

			// Each frame's change in width is about the same, the slide's two ends included.
			let widths: [CGFloat] = [run.widthBefore] + run.pageWidths
			let changes: [CGFloat] = zip(widths, widths.dropFirst()).map { abs($1 - $0) }
			let step: CGFloat = try #require(changes.sorted().dropFirst(changes.count / 2).first)
			#expect(step > 0, "\(widths)")
			#expect(changes.allSatisfy { $0 <= step * 1.5 + 0.5 }, "\(widths)")

			// The far edge stays at the window's.
			#expect(run.pageMaxX.allSatisfy { abs($0 - run.windowWidth) < 0.5 }, "\(run.pageMaxX)")
		}
		#expect((opening.pageWidths.last ?? 0) < opening.widthBefore, "\(opening.pageWidths)")
		#expect((closing.pageWidths.last ?? 0) > closing.widthBefore, "\(closing.pageWidths)")
	}
	#endif

	/// DEV-1554: a selected tab lays the sidebar out again, and SwiftUI sizes the pager's slid
	/// layers from what it offers them. Before, it asked AppKit for each layer's fitting size,
	/// which AppKit works out from the constraints of every view under the layer, every row of
	/// the sidebar, several times a selection.
	@Test
	internal func selectingATabNeverSizesASlidLayerFromItsConstraints() throws {
		try SlidLayerFitting.install()
		let measured: Int = SlidLayerFitting.count
		let window = SlidWindow(pageFollowsLibrary: false)
		defer { window.close() }

		let layers: [CGRect] = window.slidLayerFrames
		for index in 1...4 { window.selectTab(index) }
		#expect(SlidLayerFitting.count == measured)

		// The pages and the Favorites over them, each as wide as the sidebar and as tall as the
		// pager made it.
		#expect(layers.count >= 2, "\(layers)")
		#expect(layers.allSatisfy { $0.width == SlidWindow.sidebarWidth && $0.height > 0 }, "\(layers)")
		#expect(window.slidLayerFrames == layers)
	}

	/// Prints what selecting a tab costs the sidebar. Off unless `ARX_TAB_SELECT_COST` is set;
	/// `ARX_TAB_SELECT_TABS` lists how many tabs each space has, and `ARX_TAB_SELECT_COST_OUT`
	/// names a file for the report.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_TAB_SELECT_COST"] != nil))
	internal func selectingATab() throws {
		try SlidLayerFitting.install()
		let environment = ProcessInfo.processInfo.environment
		let counts: [Int] = (environment["ARX_TAB_SELECT_TABS"] ?? "10,40,100")
			.split(separator: ",")
			.compactMap { Int($0) }
		let selections: Int = 40
		var lines: [String] = []
		for tabs in counts {
			let window = SlidWindow(tabs: tabs, pageFollowsLibrary: false)
			defer { window.close() }

			for index in 0..<4 { window.selectTab(index % tabs) }
			let measured: Int = SlidLayerFitting.count
			let frames: [SlideFrame] = (0..<selections).map { window.selectTab(($0 * 7 + 1) % tabs) }
			let instructions: [Double] = frames.map(\.instructions).sorted()
			let wall: [Double] = frames.map(\.wall).sorted()
			lines.append(String(
				format: "TAB_SELECT_COST tabs=%d selections=%d instructions median=%.1fM p90=%.1fM | wall median=%.2fms p90=%.2fms | slid layers sized from constraints per selection=%.1f",
				tabs,
				selections,
				instructions[selections / 2],
				instructions[selections * 9 / 10],
				wall[selections / 2],
				wall[selections * 9 / 10],
				Double(SlidLayerFitting.count - measured) / Double(selections)
			))
		}
		let report: String = lines.joined(separator: "\n")
		print(report)
		if let path = environment["ARX_TAB_SELECT_COST_OUT"] {
			try (report + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}

	/// Prints what each frame of the slide costs. Off unless `ARX_LIBRARY_SLIDE_COST` is set;
	/// `ARX_LIBRARY_SLIDE_TABS` sets each space's tabs and `ARX_LIBRARY_SLIDE_STEPS` the frames
	/// of one slide.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_LIBRARY_SLIDE_COST"] != nil))
	internal func slidingTheLibrary() throws {
		let environment = ProcessInfo.processInfo.environment
		let tabs: Int = environment["ARX_LIBRARY_SLIDE_TABS"].flatMap(Int.init) ?? 40
		let steps: Int = environment["ARX_LIBRARY_SLIDE_STEPS"].flatMap(Int.init) ?? 30
		var lines: [String] = []
		for pageFollowsLibrary in [false, true] {
			lines += slideCost(tabs: tabs, steps: steps, pageFollowsLibrary: pageFollowsLibrary)
		}
		let report: String = lines.joined(separator: "\n")
		print(report)
		if let path = environment["ARX_LIBRARY_SLIDE_COST_OUT"] {
			try (report + "\n").write(toFile: path, atomically: true, encoding: .utf8)
		}
	}

	/// One window's slides, with live resize on or off, as report lines.
	private func slideCost(
		tabs: Int,
		steps: Int,
		pageFollowsLibrary: Bool
	) -> [String] {
		let window = SlidWindow(tabs: tabs, pageFollowsLibrary: pageFollowsLibrary)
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
		let resize: String = pageFollowsLibrary ? "live" : "at-rest"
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
				format: "LIBRARY_SLIDE_COST %@ resize=%@ tabs=%d frames=%d instructions median=%.1fM p90=%.1fM max=%.1fM first=%.1fM | wall median=%.2fms p90=%.2fms max=%.2fms | page moves=%d resizes=%d | bodies per slide after its first frame: %@ | first frame: %@",
				name,
				resize,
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
		lines.append(String(
			format: "LIBRARY_SLIDE_COST resize=%@ idle frame instructions median=%.1fM",
			resize,
			idle[idle.count / 2]
		))
		return lines
	}
}

/// Counts how often AppKit works out a slid layer's size from its constraints, which is what
/// SwiftUI asks of a representable's view when the representable doesn't size it. AppKit has no
/// public hook for that, so the layer's class gets its own implementation of the method SwiftUI
/// calls, which counts and hands on to `NSView`'s.
@MainActor
private enum SlidLayerFitting {
	fileprivate nonisolated(unsafe) static var count: Int = 0
	private static var isInstalled: Bool = false

	fileprivate static func install() throws {
		guard !isInstalled else { return }

		typealias Fitting = @convention(c) (NSView, Selector, NSSize, Float, Float) -> NSSize
		let selector = NSSelectorFromString(
			"systemLayoutSizeFittingSize:withHorizontalFittingPriority:verticalFittingPriority:"
		)
		let method: Method = try #require(class_getInstanceMethod(NSView.self, selector))
		let inherited = unsafeBitCast(method_getImplementation(method), to: Fitting.self)
		let counting: @convention(block) (NSView, NSSize, Float, Float) -> NSSize = { view, size, horizontal, vertical in
			count += 1
			return inherited(view, selector, size, horizontal, vertical)
		}
		try #require(class_addMethod(
			SidebarSlidLayerView.self,
			selector,
			imp_implementationWithBlock(counting),
			method_getTypeEncoding(method)
		))
		isInstalled = true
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

	/// The page's width before the slide, and after each of its frames, in points.
	fileprivate var widthBefore: CGFloat
	fileprivate var pageWidths: [CGFloat]

	/// Where the page's far edge was after each frame, in the window, and the window's width.
	fileprivate var pageMaxX: [CGFloat]
	fileprivate var windowWidth: CGFloat

	fileprivate init(
		frames: [SlideFrame],
		middle: [String: Int],
		first: [String: Int],
		pageMoves: Int,
		pageResizes: Int,
		middleResizes: Int,
		widthBefore: CGFloat,
		pageWidths: [CGFloat],
		pageMaxX: [CGFloat],
		windowWidth: CGFloat
	) {
		self.frames = frames
		self.middle = middle
		self.first = first
		self.pageMoves = pageMoves
		self.pageResizes = pageResizes
		self.middleResizes = middleResizes
		self.widthBefore = widthBefore
		self.pageWidths = pageWidths
		self.pageMaxX = pageMaxX
		self.windowWidth = windowWidth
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
	fileprivate let pageFollowsLibrary: Bool

	fileprivate var body: some View {
		BrowserSidebarLayout(
			isPinned: true,
			libraryMotion: inputs.libraryMotion,
			pageFollowsLibrary: pageFollowsLibrary,
			width: SlidWindow.sidebarWidth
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
	fileprivate static let sidebarWidth: CGFloat = 260

	private let inputs: SlideInputs
	private let page: PageProbeView
	private let window: NSWindow
	private let host: NSHostingView<SlidRoot>

	fileprivate init(
		tabs: Int = 40,
		pageFollowsLibrary: Bool
	) {
		self.inputs = .init(tabs: tabs)
		self.page = .init()
		self.host = NSHostingView(rootView: SlidRoot(
			inputs: inputs,
			page: page,
			pageFollowsLibrary: pageFollowsLibrary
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
		let widthBefore: CGFloat = page.frame.width
		var pageWidths: [CGFloat] = []
		var pageMaxX: [CGFloat] = []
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
			pageWidths.append(page.frame.width)
			pageMaxX.append(page.convert(page.bounds, to: nil).maxX)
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
			middleResizes: middleResizes,
			widthBefore: widthBefore,
			pageWidths: pageWidths,
			pageMaxX: pageMaxX,
			windowWidth: Self.size.width
		)
	}

	fileprivate func close() {
		window.close()
	}

	/// Selects another of the first space's tabs and runs the frame that shows it.
	@discardableResult
	fileprivate func selectTab(_ index: Int) -> SlideFrame {
		let wallStart: CFTimeInterval = CACurrentMediaTime()
		let instructionsStart: Double = threadInstructions()
		inputs.spaces[0].selectedID = .tab(uuid(0, index))
		frame()
		return .init(
			wall: (CACurrentMediaTime() - wallStart) * 1_000,
			instructions: threadInstructions() - instructionsStart
		)
	}

	/// Where the pager's slid layers are in the window, in reading order.
	fileprivate var slidLayerFrames: [CGRect] {
		var frames: [CGRect] = []
		func visit(_ view: NSView) {
			if view is SidebarSlidLayerView { frames.append(view.convert(view.bounds, to: nil)) }
			view.subviews.forEach(visit)
		}
		visit(host)
		return frames.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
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
