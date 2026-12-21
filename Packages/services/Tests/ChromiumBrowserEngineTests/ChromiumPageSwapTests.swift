import AppKit
import BrowserCore
import QuartzCore
import ChromiumBridge
import Testing

@testable import BrowserSurfaceClient
@testable import ChromiumBrowserEngine
@testable import ChromiumEngine

/// A host that changes its page keeps the old page on top, drawn, until the new page has drawn
/// (29 Nov 2026). Before, `attach` took the old page out of the window at once, and the card
/// showed nothing until the new page's compositor had a frame: the flash on a space change.
///
/// Chromium's layers are stood in for: each page's view has a signature the test sets, as the
/// page's new compositor's first frame would change it.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct ChromiumPageSwapTests {
	@Test
	internal func aHostKeepsItsPageUntilTheNextOneHasDrawn() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try #require(fixture.view(first).superview === host.view)

		try await fixture.drawn(first, context: 1)
		let entered: ContinuousClock.Instant = .now
		host.show(second)

		#expect(fixture.view(second).superview === host.view, "the new page is in the host")
		#expect(fixture.view(first).window === fixture.window, "the old page is still in the window")
		#expect(fixture.view(first).superview is BrowserLeavingPage)
		#expect(host.view.subviews.first === fixture.view(second), "under the old page")

		// A busy runner can wake the test past the longest hold, when letting go is right (5 Dec).
		try await Task.sleep(for: .milliseconds(80))
		if ContinuousClock.now - entered < ChromiumBrowserEngine.longestHold {
			#expect(fixture.view(first).window === fixture.window, "kept while the new page hasn't drawn")
		}

		fixture.draw(second, context: 2)
		let drawn: ContinuousClock.Instant = .now
		try await fixture.wait { fixture.view(first).superview == nil }

		// A page that drew soon after it came in waits two frames more; one that took longer counts at once.
		if drawn - entered < ChromiumBrowserEngine.settledInWindow {
			#expect(ContinuousClock.now - drawn >= ChromiumBrowserEngine.frameSettle)
		}
		#expect(host.view.subviews == [fixture.view(second)], "the leaving page's view went too")
		#expect(!fixture.engine.isAttached(first))
		#expect(fixture.engine.isAttached(second))
		host.dismantle()
	}

	@Test
	internal func aPageThatNeverDrawsGetsTheHostAtTheDeadline() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		let start: ContinuousClock.Instant = .now
		host.show(second)

		try await fixture.wait(atMost: .seconds(2)) { fixture.view(first).superview == nil }
		#expect(ContinuousClock.now - start >= ChromiumBrowserEngine.longestHold)
		#expect(host.view.subviews == [fixture.view(second)])
		host.dismantle()
	}

	@Test
	internal func aPageShownAgainBeforeTheNextHasDrawnGoesBackToItsHost() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		let page = try #require(fixture.view(first) as? FocusablePage)
		page.windowChanges = []
		host.show(second)
		try #require(fixture.view(first).superview is BrowserLeavingPage)

		host.show(first)
		#expect(fixture.view(first).superview === host.view)
		#expect(fixture.view(first).window === fixture.window)
		#expect(!page.windowChanges.contains { $0 == nil }, "it never left the window on the way: \(page.windowChanges)")
		#expect(!host.view.subviews.contains { $0 is BrowserLeavingPage })
		try await Task.sleep(for: .milliseconds(40))
		#expect(fixture.view(first).superview === host.view)
		host.dismantle()
	}

	/// The hold is on for everyone unless `ARX_PAGE_SWAP_HOLD` turns it off (Max, 29 Nov).
	@Test
	internal func theHoldIsOnByDefault() {
		#expect(FeatureFlag.pageSwapHold.isOnByDefault)
		#expect(!FeatureFlag.offByDefault.contains(.pageSwapHold))
		#expect(FeatureFlag.pageSwapHold.needsRelaunch)
	}

	/// With `ARX_PAGE_SWAP_HOLD` off, the old page leaves its host and the window at once, as on
	/// `develop`, and nothing is kept or watched.
	@Test
	internal func withTheFlagOffTheOldPageLeavesAtOnce() async throws {
		let fixture = try SwapFixture(holdsLeavingPages: false)
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		fixture.draw(first, context: 1)
		try await Task.sleep(for: ChromiumBrowserEngine.settledInWindow + .milliseconds(20))

		host.show(second)
		#expect(fixture.view(first).superview == nil)
		#expect(fixture.view(first).window == nil)
		#expect(host.view.subviews == [fixture.view(second)])
		#expect(fixture.engine.leavingPages.isEmpty)
		#expect(fixture.engine.frameBaselines.isEmpty, "no layers read either")
		host.dismantle()
	}

	/// A page that drew long ago counts as drawn the first time anyone asks, so the first switch
	/// away from it keeps it too.
	@Test
	internal func aPageThatDrewLongAgoIsKeptOnTheFirstSwitch() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		fixture.draw(first, context: 1)
		try await Task.sleep(for: ChromiumBrowserEngine.settledInWindow + .milliseconds(20))

		host.show(second)
		#expect(fixture.view(first).superview is BrowserLeavingPage)
		host.dismantle()
	}

	/// However many pages follow before one draws, the first is let go in time.
	@Test
	internal func keyRepeatDoesNotKeepThePageForever() async throws {
		let fixture = try SwapFixture(pages: 3)
		defer { fixture.close() }
		let tabs = try await fixture.open()
		let host = fixture.host(showing: tabs[0])
		try await fixture.drawn(tabs[0], context: 1)
		let start: ContinuousClock.Instant = .now
		host.show(tabs[1])
		var next = 2
		// The loop sees the page go only when it next looks, and a loaded runner wakes it late:
		// 585 ms on CI on 5 Dec, for a page let go on time. So the bound below allows the longest
		// gap the loop actually left between two looks.
		var lastLook: ContinuousClock.Instant = start
		var longestGap: Duration = .zero
		while fixture.view(tabs[0]).superview != nil {
			try #require(ContinuousClock.now - start < .seconds(1), "still kept")
			try await Task.sleep(for: .milliseconds(30))
			host.show(tabs[next])
			next = next == 2 ? 1 : 2
			let look: ContinuousClock.Instant = .now
			longestGap = max(longestGap, look - lastLook)
			lastLook = look
		}
		#expect(ContinuousClock.now - start < ChromiumBrowserEngine.longestHold + longestGap + .milliseconds(100))
		host.dismantle()
	}

	/// A page kept on its way out never takes the keyboard.
	@Test
	internal func theKeptPageIsNeverFocused() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		host.show(second)
		try #require(fixture.view(first).superview is BrowserLeavingPage)

		fixture.engine.surface.focus(first)
		#expect(fixture.window.firstResponder !== fixture.view(first))
		fixture.engine.surface.focus(second)
		#expect(fixture.window.firstResponder === fixture.view(second), "the new page takes it")
		host.dismantle()
	}

	/// Pressed in a row, each page that never drew leaves at once and the first stays for the last.
	@Test
	internal func switchesInARowKeepThePageThatDrew() async throws {
		let fixture = try SwapFixture(pages: 3)
		defer { fixture.close() }
		let tabs = try await fixture.open()
		let host = fixture.host(showing: tabs[0])
		try await fixture.drawn(tabs[0], context: 1)
		host.show(tabs[1])
		host.show(tabs[2])

		#expect(fixture.view(tabs[0]).superview is BrowserLeavingPage, "the page that drew is kept")
		#expect(fixture.view(tabs[1]).window == nil, "the page that never drew left")
		#expect(fixture.view(tabs[2]).superview === host.view)

		fixture.draw(tabs[2], context: 3)
		try await fixture.wait { fixture.view(tabs[0]).superview == nil }
		#expect(host.view.subviews == [fixture.view(tabs[2])])
		host.dismantle()
	}

	/// A page the stage kept drawing in the window takes the host at once.
	@Test
	internal func aPageAlreadyDrawingTakesTheHostAtOnce() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		let stage = NSView(frame: host.view.frame)
		fixture.window.contentView?.addSubview(stage)
		fixture.engine.stage(second, in: stage)
		try #require(fixture.view(second).superview === stage)
		#expect(!fixture.engine.hasFrame(second), "just came into the window")

		fixture.draw(second, context: 2)
		try await fixture.wait { fixture.engine.hasFrame(second) }
		host.show(second)
		#expect(fixture.view(first).superview == nil)
		#expect(host.view.subviews == [fixture.view(second)])
		host.dismantle()
	}

	/// DEV-1529: each stage keeps its own page, so a Split View coming in between spaces draws
	/// every pane live; letting one stage's page go leaves the other's where it is.
	@Test
	internal func eachStageKeepsItsOwnPage() async throws {
		let fixture = try SwapFixture(pages: 3)
		defer { fixture.close() }
		let tabs = try await fixture.open()
		let host = fixture.host(showing: tabs[0])
		try await fixture.drawn(tabs[0], context: 1)
		let leading = NSView(frame: host.view.frame)
		let trailing = NSView(frame: host.view.frame)
		fixture.window.contentView?.addSubview(leading)
		fixture.window.contentView?.addSubview(trailing)

		fixture.engine.stage(tabs[1], in: leading)
		fixture.engine.stage(tabs[2], in: trailing)
		#expect(fixture.view(tabs[1]).superview === leading)
		#expect(fixture.view(tabs[2]).superview === trailing)
		#expect(fixture.engine.stagedTab(on: leading) == tabs[1])
		#expect(fixture.engine.stagedTab(on: trailing) == tabs[2])

		fixture.engine.stage(nil, in: leading)
		try await fixture.wait { fixture.view(tabs[1]).superview == nil }
		#expect(fixture.view(tabs[2]).superview === trailing, "the other stage's page stays")
		host.dismantle()
	}

	/// A page counts as drawn only once it draws something it didn't as it left its window.
	@Test
	internal func aPageBackInAWindowHasDrawnOnlyOnceItsLayersChange() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, _) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		#expect(fixture.engine.hasFrame(first), "drew in the window and stayed there")

		host.hide()
		#expect(!fixture.engine.hasFrame(first), "out of every window")
		let shown: ContinuousClock.Instant = .now
		host.show(first)
		#expect(fixture.view(first).window === fixture.window)
		try await Task.sleep(for: .milliseconds(30))
		#expect(!fixture.engine.hasFrame(first), "still the old context")

		// Settling lasts until the page has been back `settledInWindow`; a busy machine, such as
		// CI's, may only look once that has passed.
		fixture.draw(first, context: 7)
		let settling = !fixture.engine.hasFrame(first)
		if ContinuousClock.now - shown < ChromiumBrowserEngine.settledInWindow {
			#expect(settling, "settling")
		}
		try await fixture.wait { fixture.engine.hasFrame(first) }
		host.dismantle()
	}

	@Test
	internal func dismantlingTheHostLetsTheKeptPageGo() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)
		host.show(second)
		try #require(fixture.view(first).superview is BrowserLeavingPage)

		host.dismantle()
		#expect(fixture.view(first).superview == nil)
		#expect(fixture.view(second).superview == nil)
		#expect(fixture.engine.leavingPages.isEmpty)
	}

	/// A page keeps no drag types while it's on its way out, so a dropped file reaches the new page.
	@Test
	internal func theKeptPageTakesNoDrags() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		let (first, second) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		fixture.view(first).registerForDraggedTypes([.fileURL])
		try await fixture.drawn(first, context: 1)
		host.show(second)

		#expect(fixture.view(first).registeredDraggedTypes.isEmpty)
		#expect(fixture.view(first).superview?.hitTest(.init(x: 10, y: 10)) == nil)
		fixture.draw(second, context: 2)
		try await fixture.wait { fixture.view(first).superview == nil }
		#expect(fixture.view(first).registeredDraggedTypes == [.fileURL])
		host.dismantle()
	}

	// MARK: - Kept pages (DEV-1539)

	/// Each page hears of its own part of the plan once, a page opened later included.
	@Test
	internal func theKeepPlanReachesPagesOpenNowAndLater() async throws {
		let fixture = try SwapFixture(pages: 3)
		defer { fixture.close() }
		KeptPages.install(on: fixture.runtime)
		let tabs = fixture.tabs
		try await fixture.engine.client.open(tabs[0])
		try await fixture.engine.client.open(tabs[1])
		#expect(KeptPages.calls.isEmpty, "nothing is asked for a page the plan doesn't name")

		let plan = PageKeepPlan(running: [tabs[0].id, tabs[2].id], drawn: [tabs[0].id])
		fixture.engine.client.keepPages(plan)
		#expect(KeptPages.calls == [.init(running: true, drawn: true)])

		fixture.engine.client.keepPages(plan)
		#expect(KeptPages.calls.count == 1)

		try await fixture.engine.client.open(tabs[2])
		#expect(KeptPages.calls.last == .init(running: true, drawn: false))

		fixture.engine.client.keepPages(.init())
		#expect(KeptPages.calls.count == 4)
		#expect(KeptPages.calls.suffix(2) == [.init(running: false, drawn: false), .init(running: false, drawn: false)])
	}

	/// A page that kept its frame comes back with the same layers, which would otherwise read as
	/// one that hasn't drawn yet.
	@Test
	internal func aPageThatHeldItsFrameHasDrawnTheMomentItIsBack() async throws {
		let fixture = try SwapFixture()
		defer { fixture.close() }
		KeptPages.install(on: fixture.runtime)
		let (first, _) = try await fixture.openTwo()
		let host = fixture.host(showing: first)
		try await fixture.drawn(first, context: 1)

		host.dismantle()
		#expect(!fixture.engine.isAttached(first))

		KeptPages.holdsFrame = true
		let back = fixture.host(showing: first)
		#expect(fixture.engine.hasFrame(first))
		#expect(fixture.view(first).alphaValue == 1, "never out of sight")
		back.dismantle()
	}
}

/// The probe reads Chromium's own layer arrangement: a `CALayerHost` for the compositor's context,
/// under the page view's own layer and a flipped layer (`DisplayCALayerTree`).
@Suite
@MainActor
internal struct BrowserPageFramesTests {
	@Test
	internal func aNewContextIsANewFrame() throws {
		let hostClass = try #require(NSClassFromString("CALayerHost") as? CALayer.Type, "QuartzCore's CALayerHost")
		let page = NSView(frame: .init(x: 0, y: 0, width: 100, height: 100))
		let widget = NSView(frame: page.bounds)
		page.addSubview(widget)
		widget.wantsLayer = true
		let flipped = CALayer()
		try #require(widget.layer).addSublayer(flipped)
		#expect(BrowserPageFrames.signature(of: page).isEmpty, "nothing drawn yet")

		let old = hostClass.init()
		old.setValue(NSNumber(value: UInt32(41)), forKey: "contextId")
		flipped.addSublayer(old)
		let left = BrowserPageFrames.signature(of: page)
		#expect(left == [41])
		#expect(!BrowserPageFrames.hasDrawn(page, since: left), "the old context alone")

		let new = hostClass.init()
		new.setValue(NSNumber(value: UInt32(42)), forKey: "contextId")
		flipped.addSublayer(new)
		old.removeFromSuperlayer()
		#expect(BrowserPageFrames.hasDrawn(page, since: left))
	}
}

/// The engine's keep exports, stood in for.
@MainActor
private enum KeptPages {
	fileprivate struct Call: Equatable {
		var running: Bool
		var drawn: Bool
	}

	fileprivate static var calls: [Call] = []
	fileprivate static var holdsFrame: Bool = false

	fileprivate static func install(on runtime: ChromiumRuntime) {
		calls = []
		holdsFrame = false
		runtime.optionalExports.pageKeep = .init(
			setKept: { _, running, drawn in
				MainActor.assumeIsolated {
					KeptPages.calls.append(.init(running: running, drawn: drawn))
					return true
				}
			},
			holdsFrame: { _ in MainActor.assumeIsolated { KeptPages.holdsFrame } },
			hasPainted: { _ in true }
		)
	}
}

@MainActor
private final class SwapFixture {
	fileprivate static var views: [UInt64: NSView] = [:]
	fileprivate let runtime: ChromiumRuntime
	fileprivate let engine: ChromiumBrowserEngine
	fileprivate let window: NSWindow
	fileprivate let tabs: [Tab]
	private var signatures: [ObjectIdentifier: Set<UInt64>] = [:]
	private var viewsByTab: [Tab.ID: NSView] = [:]

	fileprivate init(
		pages: Int = 2,
		holdsLeavingPages: Bool = true
	) throws {
		Self.views = [:]
		var api = ArxEngineAPI()
		api.prepare_private_profile = { _ in true }
		api.create_page = { _, _ in
			MainActor.assumeIsolated {
				let id = UInt64(SwapFixture.views.count + 1)
				SwapFixture.views[id] = FocusablePage()
				return id
			}
		}
		api.page_view = { page in
			let view = MainActor.assumeIsolated { SwapFixture.views[page] }
			return view.map { Unmanaged.passUnretained($0).toOpaque() }
		}
		api.navigate = { _, _ in true }
		api.page_close_generation = { _ in 1 }
		api.destroy_page = { _ in }
		let runtime = ChromiumRuntime(api: api)
		runtime.didBecomeReady()
		let profileID = Profile.ID(rawValue: UUID())
		try runtime.preparePrivateProfile(profileID.rawValue)
		self.runtime = runtime
		self.engine = .init(runtime: runtime, profileID: .init(rawValue: UUID()))
		self.tabs = (0..<pages).map { index in
			.init(
				id: .init(rawValue: UUID()),
				profileID: profileID,
				restoration: .init(title: "Page \(index)", url: URL(string: "https://page\(index).invalid")!)
			)
		}
		self.window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 600, height: 400),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		engine.frameSignature = { [weak self] view in self?.signatures[ObjectIdentifier(view)] ?? [] }
		engine.holdsLeavingPages = holdsLeavingPages
	}

	fileprivate func open() async throws -> [Tab.ID] {
		for tab in tabs {
			try await engine.client.open(tab)
			viewsByTab[tab.id] = try #require(engine.pages[tab.id]?.view)
		}
		return tabs.map(\.id)
	}

	fileprivate func openTwo() async throws -> (Tab.ID, Tab.ID) {
		let ids = try await open()
		return (ids[0], ids[1])
	}

	fileprivate func view(_ id: Tab.ID) -> NSView { viewsByTab[id]! }

	/// The page's compositor drew a frame into a context.
	fileprivate func draw(
		_ id: Tab.ID,
		context: UInt64
	) {
		signatures[ObjectIdentifier(view(id))] = [context]
	}

	/// The page drew and has been showing a while, as a page on screen has.
	fileprivate func drawn(
		_ id: Tab.ID,
		context: UInt64
	) async throws {
		draw(id, context: context)
		try await wait { engine.hasFrame(id) }
	}

	fileprivate func host(showing id: Tab.ID) -> SwapHost {
		let coordinator = BrowserSurface.Coordinator(client: engine.surface)
		let view = coordinator.makeHost()
		view.frame = .init(x: 0, y: 0, width: 600, height: 400)
		window.contentView?.addSubview(view)
		let host = SwapHost(view: view, coordinator: coordinator)
		host.show(id)
		return host
	}

	fileprivate func wait(
		atMost limit: Duration = .seconds(1),
		until condition: () -> Bool
	) async throws {
		let start: ContinuousClock.Instant = .now
		while !condition() {
			try #require(ContinuousClock.now - start < limit, "waited \(limit)")
			try await Task.sleep(for: .milliseconds(4))
		}
	}

	fileprivate func close() {
		engine.closeAll()
		runtime.finish()
		window.close()
	}
}

@MainActor
private final class SwapHost {
	fileprivate let view: NSView
	fileprivate let coordinator: BrowserSurface.Coordinator
	private var shown: Tab.ID?

	fileprivate init(
		view: NSView,
		coordinator: BrowserSurface.Coordinator
	) {
		self.view = view
		self.coordinator = coordinator
		self.shown = nil
	}

	fileprivate func show(_ id: Tab.ID) {
		shown = id
		coordinator.update(tabID: id, isFocused: false, isSuppressed: false, in: view)
	}

	/// Suppressed, as for Peek: the page leaves the host and the window.
	fileprivate func hide() {
		guard let shown else { return }
		coordinator.update(tabID: shown, isFocused: false, isSuppressed: true, in: view)
	}

	fileprivate func dismantle() {
		BrowserSurface.dismantleNSView(view, coordinator: coordinator)
		view.removeFromSuperview()
	}
}

/// Takes the keyboard, as Chromium's page view does, and notes each window it moves to: a page
/// that leaves its window loses its compositor.
private final class FocusablePage: NSView {
	var windowChanges: [ObjectIdentifier?] = []

	override var acceptsFirstResponder: Bool { true }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		windowChanges.append(window.map(ObjectIdentifier.init))
	}
}
