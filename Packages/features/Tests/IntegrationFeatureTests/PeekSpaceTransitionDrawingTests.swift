import AppKit
@testable import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
@testable import MainFeature
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1536, Max's recording of 21 Dec 2026: what the window draws while a space with a Split View
/// and a Peek over each pane comes in and leaves. The real window content, swiped by its sidebar's
/// own track as the fingers do, in a window off every screen, over an engine stand-in that keeps
/// Chromium's hosting rules. Each page is one flat colour, so a pixel says whose page is on top.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekSpaceTransitionDrawingTests {
	/// Out to an empty space and back, twice, as Max did: each Peek over its own pane's page from
	/// the first frame to the last, the page behind it as it is when settled, and nothing popping
	/// at the hand-off. On develop the page pictures and blank cards lay over the Peeks until the
	/// window selected the space.
	@Test(arguments: MemoryLevel.allCases)
	internal func peeksStayOverTheirPagesBothWays(level: MemoryLevel) async throws {
		let scene = try await PeekTransitionScene(level: level)
		defer { scene.close() }
		try await scene.settle()
		let settled = try scene.look("rest")
		try scene.expectPeeksOnTop(settled)
		for round in 0..<2 {
			try await scene.swipe(to: 1, from: 0, samples: [1, 5, 9], tag: "\(round)-out")
			try await scene.swipe(to: 0, from: 1, samples: [1, 3, 5, 7, 9, 10], tag: "\(round)-in", holds: true)
			for turn in 0..<6 {
				let back = try scene.look("\(round)-back-\(turn)")
				try scene.expectPeeksOnTop(back)
				try scene.expectSame(back, as: settled)
				try await Task.sleep(for: .milliseconds(8))
			}
			try await scene.settle()
		}
	}

	/// A swipe that turns back, and one caught and sent on again: the same holds on every frame.
	@Test(arguments: MemoryLevel.allCases)
	internal func peeksStayOverTheirPagesThroughReversedSwipes(level: MemoryLevel) async throws {
		let scene = try await PeekTransitionScene(level: level)
		defer { scene.close() }
		try await scene.settle()
		let settled = try scene.look("rest")

		// Out halfway, and back.
		scene.beginSwipe()
		for step in 1...12 {
			try await scene.swipe(by: step <= 6 ? -0.1 : 0.1)
			try scene.expectPeeksOnTop(try scene.look("reverse-\(step)"))
		}
		scene.release()
		try await scene.settle()
		try scene.expectSame(try scene.look("reverse-rest"), as: settled)

		// Away, then in halfway, out a little, and in.
		try await scene.swipe(to: 1, from: 0, samples: [], tag: "away")
		scene.beginSwipe()
		for (step, delta) in ([CGFloat](repeating: 0.1, count: 5) + [-0.1, -0.1] + [CGFloat](repeating: 0.1, count: 7)).enumerated() {
			try await scene.swipe(by: delta)
			try scene.expectPeeksOnTop(try scene.look("caught-\(step)"))
		}
		scene.release()
		try await scene.land(on: 0)
		for turn in 0..<6 {
			let back = try scene.look("caught-back-\(turn)")
			try scene.expectPeeksOnTop(back)
			try scene.expectSame(back, as: settled)
			try await Task.sleep(for: .milliseconds(8))
		}
	}

	/// A pinch on one pane's Peek leaves the other pane's page behind its own Peek (DEV-1536).
	@Test
	internal func aPinchMovesOnlyItsOwnPanesPageBehind() async throws {
		let scene = try await PeekTransitionScene(level: .kept)
		defer { scene.close() }
		try await scene.settle()
		let pinch = try #require(scene.pinch.motion)
		let left = try #require(scene.store.withState { $0.peeks.first { $0.source.tabID == scene.organization.tabs[0].id }?.id })
		let right = scene.organization.tabs[1].id
		let before = try scene.frame(of: right)
		pinch.track(0.7, owner: left)
		try await scene.settle()
		let during = try scene.frame(of: right)
		#expect(abs(during.width - before.width) < 1, "the right page stays receded: \(before) then \(during)")
		#expect(scene.blurRadius(of: right) == BrowserMetrics.Peek.backgroundBlurRadius)
		let leftPage = try scene.frame(of: scene.organization.tabs[0].id)
		#expect(leftPage.width > before.width + 2, "the left page follows the pinch: \(leftPage)")
		pinch.reset()
	}
}

/// How the engine stand-in treats hidden pages, as the memory levels do (DEV-1539).
internal enum MemoryLevel: String, CaseIterable, Sendable {
	/// Hidden pages keep their last frame, and pictures stand in for pages.
	case kept

	/// Hidden pages draw again once they're back, and pictures stand in meanwhile.
	case pictures

	/// Hidden pages draw again, with no pictures.
	case noPictures
}

@MainActor
internal final class PeekTransitionScene {
	let store: StoreOf<AppFeature>
	let organization: BrowserOrganization
	let window: NSWindow
	let content: NSView
	let engine: PagesStandIn
	let level: MemoryLevel
	let pinch: PinchProbe
	private let driver: SidebarTrackDriver
	private var time: TimeInterval = 1_000

	init(level: MemoryLevel) async throws {
		self.level = level
		var organization = IntegrationFeatureTests().fixture()
		organization.splits = [SplitGroup(
			id: .init(rawValue: UUID(60)),
			spaceID: organization.spaces[0].id,
			tabIDs: [organization.tabs[0].id, organization.tabs[1].id],
			orientation: .horizontal,
			fractions: [0.5, 0.5]
		)]
		self.organization = organization
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.panes = [
			.init(id: UUID(61), item: .init(tab: organization.tabs[0], navigation: .init(url: organization.tabs[0].restoration.url), generation: 1)),
			.init(id: UUID(62), item: .init(tab: organization.tabs[1], navigation: .init(url: organization.tabs[1].restoration.url), generation: 1)),
		]
		main.viewer.fractions = [0.5, 0.5]
		main.viewer.activePaneID = UUID(61)
		let engine = PagesStandIn(level: level)
		self.engine = engine
		let store = Store(initialState: AppFeature.State(main: main), reducer: { AppFeature() }) {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.continuousClock = TestClock()
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.command = { _, _ in }
		}
		self.store = store
		let pinch = PinchProbe()
		self.pinch = pinch
		for (index, pane) in [UUID(61), UUID(62)].enumerated() {
			store.send(.peekPresentation(.ui(.peekURL(
				URL(string: "https://peek\(index).example/")!,
				sourceWindowID: store.main.id,
				sourcePaneID: pane
			))))
		}
		let peeks = store.withState { Array($0.peeks) }
		try #require(peeks.count == 2)
		for peek in peeks {
			for isLoading in [true, false] {
				store.send(.peeks(.element(id: peek.id, action: .viewer(.event(.navigation(
					peek.tab.id,
					peek.viewer.generation,
					.init(url: peek.tab.restoration.url, title: "Peek", isLoading: isLoading)
				))))))
			}
		}
		let left = organization.tabs[0].id
		let right = organization.tabs[1].id
		engine.colours = [left: .red, right: .blue]
		for peek in peeks { engine.colours[peek.tab.id] = peek.source.tabID == left ? .green : .yellow }

		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 1_300, height: 900),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let pictures: BrowserPagePictures? = level == .noPictures ? nil : .init { [engine] id, _ in engine.picture(.init(rawValue: id)) }
		let content = NSHostingView(
			rootView: ZStack {
				MainView(
					store: store.scope(state: \.main, action: \.main),
					surface: engine.client,
					downloadsPanel: { EmptyView() },
					mediaPanel: { EmptyView() }
				)
				PinchProbeView(probe: pinch)
			}
				.modifier(PeekHostPresentation(store: store, windowID: store.main.id, surface: engine.client))
				.environment(\.spaceTransitionStyle, .lightweight)
				.environment(\.browserPagePictures, pictures)
		)
		window.contentView = content
		window.orderFrontRegardless()
		content.layoutSubtreeIfNeeded()
		self.window = window
		self.content = content
		var driver: SidebarTrackDriver?
		for _ in 0..<100 where driver == nil {
			try await Task.sleep(for: .milliseconds(20))
			content.layoutSubtreeIfNeeded()
			driver = SidebarTrackView.driver(in: window)
		}
		self.driver = try #require(driver)
	}

	func close() {
		window.contentView = nil
		window.close()
	}

	// MARK: Moving

	func settle() async throws {
		for _ in 0..<40 {
			content.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
	}

	func beginSwipe() {
		#expect(driver.begin(deltaX: -10, deltaY: 0))
	}

	/// Moves the track by `spaces`, positive toward the first space, a frame later.
	func swipe(by spaces: CGFloat) async throws {
		time += 1.0 / 60
		driver.move(by: spaces * driver.track.pageWidth / SidebarTrack.follow, at: time)
		try await Task.sleep(for: .milliseconds(16))
	}

	/// A whole swipe from `origin` to `target`, looked at on the steps `samples` names, held for a
	/// while before letting go when `holds`, as Max's fingers rested on the trackpad.
	func swipe(
		to target: Int,
		from origin: Int,
		samples: Set<Int>,
		tag: String,
		holds: Bool = false
	) async throws {
		beginSwipe()
		let step: CGFloat = target > origin ? -0.1 : 0.1
		for index in 1...10 {
			try await swipe(by: step)
			if samples.contains(index) { try expectPeeksOnTop(try look("\(tag)-\(index)")) }
		}
		if holds {
			try await Task.sleep(for: .milliseconds(300))
			try expectPeeksOnTop(try look("\(tag)-held"))
		}
		release()
		try await land(on: target)
	}

	func release() {
		time += 1
		driver.release(at: time)
	}

	func land(on space: Int) async throws {
		let id = organization.spaces[space].id
		try await pollUntil("the window on space \(space)", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return store.withState { $0.main.sidebar.spaceID == id }
		}
	}

	// MARK: Drawing

	func image() throws -> NSBitmapImageRep {
		// What the next commit would put on screen: laid out, drawn and committed.
		content.layoutSubtreeIfNeeded()
		window.displayIfNeeded()
		CATransaction.flush()
		let layer = try #require(content.layer)
		let size = content.bounds.size
		let rep = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
			bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
			colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		))
		let context = try #require(NSGraphicsContext(bitmapImageRep: rep)).cgContext
		if layer.contentsAreFlipped() {
			context.translateBy(x: 0, y: size.height)
			context.scaleBy(x: 1, y: -1)
		}
		layer.render(in: context)
		return rep
	}

	func write(
		_ image: NSBitmapImageRep,
		_ name: String
	) throws {
		guard let directory = ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] else { return }
		let data = try #require(image.representation(using: .png, properties: [:]))
		try data.write(to: URL(fileURLWithPath: directory).appending(path: "\(level.rawValue)-\(name).png"))
	}

	/// What the window shows of each Peek and the page behind it, and the picture itself.
	struct Look {
		var tag: String
		var image: NSBitmapImageRep

		/// Each Peek's page centre, and a point on the page behind it beside the card, in the
		/// picture, for each pane whose Peek is in the window, and whether each is drawn.
		var points: [(peek: BrowserCore.Tab.ID, centre: CGPoint, behind: CGPoint?, isDrawn: Bool)]
	}

	func look(_ tag: String) throws -> Look {
		let image = try self.image()
		try write(image, tag)
		let root = try #require(content.layer)
		var points: [(BrowserCore.Tab.ID, CGPoint, CGPoint?, Bool)] = []
		for (index, peek) in peekTabs.enumerated() {
			guard let view = engine.pages[peek], view.window != nil, let layer = view.layer else { continue }
			let centre = pixel(layer.convert(CGPoint(x: layer.bounds.midX, y: layer.bounds.midY), to: root))
			var behind: CGPoint?
			var isDrawn: Bool = PagesStandIn.opacity(of: view) > 0.5
			if let page = engine.pages[organization.tabs[index].id], page.window != nil, let pageLayer = page.layer {
				behind = pixel(pageLayer.convert(CGPoint(x: pageLayer.bounds.minX + 10, y: pageLayer.bounds.midY), to: root))
				if PagesStandIn.opacity(of: page) > 0.1 { isDrawn = true }
			}
			points.append((peek, centre, behind, isDrawn))
		}
		return .init(tag: tag, image: image, points: points)
	}

	/// The Peeks' tabs, in their panes' order.
	var peekTabs: [BrowserCore.Tab.ID] {
		store.withState { state in
			organization.tabs.prefix(2).compactMap { tab in state.peeks.first { $0.source.tabID == tab.id }?.tab.id }
		}
	}

	private func pixel(_ point: CGPoint) -> CGPoint {
		let flipped = content.layer?.contentsAreFlipped() == true || content.layer?.isGeometryFlipped == true
		return .init(x: point.x, y: flipped ? point.y : content.bounds.height - point.y)
	}

	/// Each Peek in the page area is drawn over everything there: its page's centre is its colour.
	func expectPeeksOnTop(
		_ look: Look,
		sourceLocation: SourceLocation = #_sourceLocation
	) throws {
		let area = content.bounds.insetBy(dx: 0, dy: 0)
		// A Peek that's drawn, or whose page behind is, is over its pane wherever the page area is.
		for point in look.points where point.isDrawn && point.centre.x > 300 && point.centre.x < area.maxX - 20 {
			let colour = look.image.rgb(at: point.centre)
			let expected = engine.colours[point.peek] ?? .clear
			#expect(
				Self.isColour(colour, expected),
				"\(level.rawValue) \(look.tag): \(engine.names[expected] ?? "?") at \(point.centre) is \(colour)",
				sourceLocation: sourceLocation
			)
		}
	}

	/// The Peeks and the pages behind them look as they do in `settled`.
	func expectSame(
		_ look: Look,
		as settled: Look,
		sourceLocation: SourceLocation = #_sourceLocation
	) throws {
		for point in settled.points {
			for spot in [point.centre, point.behind].compactMap({ $0 }) {
				let now = look.image.rgb(at: spot)
				let then = settled.image.rgb(at: spot)
				let difference = zip(now, then).map { abs($0 - $1) }.max() ?? 0
				#expect(difference <= 24, "\(level.rawValue) \(look.tag) at \(spot): \(now), settled \(then)", sourceLocation: sourceLocation)
			}
		}
	}

	private static func isColour(
		_ rgb: [Int],
		_ colour: NSColor
	) -> Bool {
		let (r, g, b) = (rgb[0], rgb[1], rgb[2])
		switch colour {
		case .green: return g > r + 120 && g > b + 120
		case .yellow: return r > b + 120 && g > b + 120 && abs(r - g) < 40
		default: return false
		}
	}

	func frame(of tab: BrowserCore.Tab.ID) throws -> CGRect {
		let page = try #require(engine.pages[tab])
		return page.convert(page.bounds, to: nil)
	}

	func blurRadius(of tab: BrowserCore.Tab.ID) -> CGFloat? {
		guard let host = engine.pages[tab]?.superview?.layer else { return nil }
		let filter = host.filters?.first { ($0 as? NSObject)?.value(forKey: "name") as? String == "arxSurfaceBlur" } as? NSObject
		return filter?.value(forKey: "inputRadius") as? CGFloat
	}
}

/// The window's pinch motion, read from inside its Peek host.
@MainActor
internal final class PinchProbe {
	var motion: BrowserPeekPinchMotion?
}

private struct PinchProbeView: View {
	let probe: PinchProbe

	@Environment(\.browserPeekPinchMotion)
	private var motion

	var body: some View {
		Color.clear
			.allowsHitTesting(false)
			.onAppear { probe.motion = motion }
	}
}

extension NSBitmapImageRep {
	fileprivate func rgb(at point: CGPoint) -> [Int] {
		let x = min(max(Int(point.x), 0), pixelsWide - 1)
		let y = min(max(Int(point.y), 0), pixelsHigh - 1)
		guard let colour = colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return [0, 0, 0] }
		return [colour.redComponent, colour.greenComponent, colour.blueComponent].map { Int($0 * 255) }
	}
}

/// The engine's hosting rules for page views (`ChromiumBrowserEngine.attach`, `detach`, `mount`,
/// `stage`), and when a page that came back into a window has drawn.
@MainActor
internal final class PagesStandIn {
	let level: MemoryLevel
	var colours: [BrowserCore.Tab.ID: NSColor] = [:]
	let names: [NSColor: String] = [.red: "left page", .blue: "right page", .green: "left peek", .yellow: "right peek"]
	private(set) var pages: [BrowserCore.Tab.ID: NSView] = [:]
	private var hosts: [BrowserCore.Tab.ID: WeakView] = [:]
	private var staged: [ObjectIdentifier: (id: BrowserCore.Tab.ID, view: WeakView)] = [:]
	private var entered: [BrowserCore.Tab.ID: ContinuousClock.Instant] = [:]

	private struct WeakView {
		weak var view: NSView?
	}

	init(level: MemoryLevel) { self.level = level }

	var client: BrowserSurfaceClient {
		.init(
			attach: { [self] in attach($0, to: $1) },
			detach: { [self] in detach($0) },
			stage: { [self] in stage($0, in: $1) },
			hasFrame: { [self] in hasFrame($0) },
			holdsFrame: { [self] _ in level == .kept }
		)
	}

	func hasFrame(_ id: BrowserCore.Tab.ID) -> Bool {
		guard pages[id]?.window != nil else { return false }
		if level == .kept { return true }
		guard let entered = entered[id] else { return true }
		return .now - entered > .milliseconds(60)
	}

	func picture(_ id: BrowserCore.Tab.ID) -> CGImage? {
		let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
		context?.setFillColor((colours[id] ?? .clear).cgColor)
		context?.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
		return context?.makeImage()
	}

	private func attach(_ id: BrowserCore.Tab.ID, to host: NSView) {
		let existing = hosts[id]?.view
		if existing !== host, existing?.window != nil, existing?.window !== host.window { return }
		for other in Array(hosts.keys) where other != id && hosts[other]?.view === host {
			pages[other]?.removeFromSuperview()
			hosts[other] = nil
		}
		hosts[id] = .init(view: host)
		for (key, entry) in staged where entry.id == id { staged[key] = nil }
		let page = page(id)
		guard page.superview !== host else { return }
		if page.window != nil, host.window == nil { return }
		if page.window == nil { entered[id] = .now }
		page.frame = host.bounds
		host.addSubview(page)
	}

	private func detach(_ host: NSView) {
		for id in Array(hosts.keys) where hosts[id]?.view === host {
			pages[id]?.removeFromSuperview()
			hosts[id] = nil
		}
	}

	private func stage(_ id: BrowserCore.Tab.ID?, in stage: NSView) {
		let key = ObjectIdentifier(stage)
		if let previous = staged[key], previous.id != id {
			staged[key] = nil
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(300))
				guard !staged.values.contains(where: { $0.id == previous.id }) else { return }
				if pages[previous.id]?.superview === stage { pages[previous.id]?.removeFromSuperview() }
			}
		}
		guard let id, staged[key] == nil, stage.window != nil else { return }
		let page = page(id)
		guard page.window == nil || page.superview === stage else { return }
		staged[key] = (id, .init(view: stage))
		guard page.superview !== stage else { return }
		entered[id] = .now
		page.frame = stage.bounds
		stage.addSubview(page)
	}

	private func page(_ id: BrowserCore.Tab.ID) -> NSView {
		if let page = pages[id] { return page }
		let page = NSView(frame: .zero)
		page.wantsLayer = true
		page.autoresizingMask = [.width, .height]
		page.layer?.backgroundColor = (colours[id] ?? .magenta).cgColor
		pages[id] = page
		return page
	}

	static func opacity(of view: NSView) -> Double {
		sequence(first: view.layer, next: { $0?.superlayer }).reduce(1) { $0 * Double($1?.opacity ?? 1) }
	}
}
