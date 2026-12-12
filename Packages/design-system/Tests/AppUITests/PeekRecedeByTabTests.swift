import AppKit
@testable import AppUI
import BrowserCore
import Observation
import SwiftUI
import Testing

/// DEV-1528: the page behind a Peek is the Peek's tab, not the pane that shows it. A pane that
/// switches to another tab shows it sharp at once, and coming back to the Peek's tab finds it
/// behind its Peek already, with nothing animating. Only a Peek opening or closing animates it.
@MainActor
@Suite(.renderTurn)
internal struct PeekRecedeByTabTests {
	private static let paneID: UUID = .init(uuidString: "00000000-0000-0000-0000-000000001528")!
	private static let peekTab: BrowserCore.Tab.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000152A")!)
	private static let otherTab: BrowserCore.Tab.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000152B")!)

	@Test
	internal func theRecedingPageIsTheTabWhereverItIsShown() {
		let page: BrowserRecedingPage = .init(paneID: Self.paneID, tabID: Self.peekTab)

		#expect(page.isShown(inPane: Self.paneID, tabID: Self.peekTab))
		#expect(page.isShown(inPane: UUID(), tabID: Self.peekTab))
		#expect(!page.isShown(inPane: Self.paneID, tabID: Self.otherTab))
		#expect(!page.isShown(inPane: Self.paneID, tabID: nil))

		// Over an empty pane there's no tab: the pane is the page.
		let empty: BrowserRecedingPage = .init(paneID: Self.paneID, tabID: nil)
		#expect(empty.isShown(inPane: Self.paneID, tabID: nil))
		#expect(!empty.isShown(inPane: UUID(), tabID: nil))
		#expect(!empty.isShown(inPane: Self.paneID, tabID: Self.otherTab))
	}

	/// The page behind, scaled back, keeps its blur's spread, about the radius past each edge,
	/// inside its pane (Max, 12 Dec 2026). A window's pane recedes to `backgroundScale`; a pane
	/// too small for that, as half of a split or Little Arx, recedes only as far as it needs.
	@Test(arguments: [
		CGSize(width: 1_280, height: 860),
		CGSize(width: 944, height: 784),
		CGSize(width: 470, height: 784),
		CGSize(width: 944, height: 390),
		CGSize(width: 420, height: 300),
		CGSize(width: 160, height: 120),
	])
	internal func theBlurredPageFitsItsPane(size: CGSize) {
		let radius: CGFloat = BrowserMetrics.Peek.backgroundBlurRadius
		let scale: CGFloat = BrowserMetrics.Peek.backgroundScale(in: size)
		#expect(scale <= BrowserMetrics.Peek.backgroundScale)

		// About the pane's centre, as the scale is drawn.
		let page = CGRect(origin: .zero, size: size)
		let scaled = page.insetBy(dx: size.width * (1 - scale) / 2, dy: size.height * (1 - scale) / 2)
		let spread: CGFloat = BrowserMetrics.Peek.blurSpread(radius: radius)
		let blurred = scaled.insetBy(dx: -spread, dy: -spread)
		#expect(page.insetBy(dx: -0.001, dy: -0.001).contains(blurred), "\(blurred) in \(page) at \(scale)")

		// Never further back than the spread needs, unless the pane is tiny.
		let needed: CGFloat = 1 - 2 * spread / min(size.width, size.height)
		#expect(abs(scale - max(BrowserMetrics.Peek.minimumBackgroundScale, min(BrowserMetrics.Peek.backgroundScale, needed))) < 0.0001)
	}

	@Test
	internal func aWindowsPaneRecedesToTheUsualScaleAndASmallOneFurther() {
		// 0.975 is only the bound: a window's pane needs a little further for the spread, and
		// half of a split further still.
		let window: CGFloat = BrowserMetrics.Peek.backgroundScale(in: CGSize(width: 1_280, height: 860))
		expectNoDifferenceScale(window, 1 - 40.0 / 860)
		expectNoDifferenceScale(BrowserMetrics.Peek.backgroundScale(in: CGSize(width: 3_200, height: 2_000)), 0.975)
		let half: CGFloat = BrowserMetrics.Peek.backgroundScale(in: CGSize(width: 470, height: 784))
		expectNoDifferenceScale(half, 1 - 40.0 / 470)
		#expect(half < window, "\(half)")

		// The pinch's page behind follows the same rule, all the way back at rest.
		let open = BrowserPeekPinch.underlay(scale: 1)
		expectNoDifferenceScale(open.scale(in: CGSize(width: 470, height: 784)), half)
		expectNoDifferenceScale(BrowserPeekPinch.underlay(scale: 1, reduceMotion: true).scale(in: CGSize(width: 470, height: 784)), 1)
		expectNoDifferenceScale(BrowserPeekPinch.underlay(scale: 0.5).scale(in: CGSize(width: 470, height: 784)), 1)
	}

	private func expectNoDifferenceScale(
		_ value: CGFloat,
		_ expected: CGFloat,
		sourceLocation: SourceLocation = #_sourceLocation
	) {
		#expect(abs(value - expected) < 0.0001, "\(value) is not \(expected)", sourceLocation: sourceLocation)
	}

	/// The pane switches from the Peek's tab to another as the Peek parks: the other tab is sharp
	/// on the first frame, not easing out of the Peek's blur.
	@Test
	internal func switchingAwayShowsTheOtherTabSharpAtOnce() throws {
		let host = try RecedeHost(tab: Self.peekTab, receding: .init(paneID: Self.paneID, tabID: Self.peekTab))
		host.settle()
		#expect(abs(host.opacity - BrowserMetrics.Peek.backgroundOpacity) < 0.01)

		host.model.tab = Self.otherTab
		host.model.receding = nil
		host.step()
		#expect(abs(host.opacity - 1) < 0.01, "page opacity \(host.opacity)")
	}

	/// Back to the Peek's tab: it's behind its Peek on the first frame, not receding again.
	@Test
	internal func comingBackFindsTheTabBehindItsPeek() throws {
		let host = try RecedeHost(tab: Self.otherTab, receding: nil)
		host.settle()
		#expect(abs(host.opacity - 1) < 0.01)

		host.model.tab = Self.peekTab
		host.model.receding = .init(paneID: Self.paneID, tabID: Self.peekTab)
		host.step()
		#expect(abs(host.opacity - BrowserMetrics.Peek.backgroundOpacity) < 0.01, "page opacity \(host.opacity)")
	}

	/// A Peek opening over the tab still recedes it with the open animation.
	@Test
	internal func openingAPeekStillAnimatesThePage() throws {
		let host = try RecedeHost(tab: Self.peekTab, receding: nil)
		host.settle()

		host.model.receding = .init(paneID: Self.paneID, tabID: Self.peekTab)
		host.step()
		#expect(host.opacity > BrowserMetrics.Peek.backgroundOpacity + 0.01, "page opacity \(host.opacity)")

		host.settle()
		#expect(abs(host.opacity - BrowserMetrics.Peek.backgroundOpacity) < 0.01)
	}
}

@MainActor
@Observable
private final class RecedeModel {
	var tab: BrowserCore.Tab.ID
	var receding: BrowserRecedingPage?

	init(
		tab: BrowserCore.Tab.ID,
		receding: BrowserRecedingPage?
	) {
		self.tab = tab
		self.receding = receding
	}
}

private struct RecedeRoot: View {
	let model: RecedeModel
	let page: NSView
	let paneID: UUID

	var body: some View {
		RecedePageStandIn(view: page)
			.frame(width: 200, height: 120)
			.browserRecedesBehindPeek(paneID: paneID, tabID: model.tab)
			.environment(\.browserRecedingPage, model.receding)
	}
}

@MainActor
private final class RecedeHost {
	let model: RecedeModel
	let page: NSView
	private let host: NSHostingView<RecedeRoot>
	private let window: NSWindow

	init(
		tab: BrowserCore.Tab.ID,
		receding: BrowserRecedingPage?
	) throws {
		model = .init(tab: tab, receding: receding)
		page = .init()
		page.wantsLayer = true
		host = NSHostingView(rootView: RecedeRoot(
			model: model,
			page: page,
			paneID: UUID(uuidString: "00000000-0000-0000-0000-000000001528")!
		))
		host.frame = .init(x: 0, y: 0, width: 200, height: 120)
		window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 200, height: 120),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
	}

	isolated deinit {
		window.contentView = nil
		window.close()
	}

	/// One update, a frame later.
	func step() {
		host.layoutSubtreeIfNeeded()
		window.displayIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		host.layoutSubtreeIfNeeded()
		window.displayIfNeeded()
	}

	/// Long enough for any animation to end.
	func settle() {
		for _ in 0..<12 {
			step()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
	}

	/// The page's opacity on screen: every layer's from the page's up to the host's, as presented.
	var opacity: Double {
		var opacity: Double = 1
		var layer: CALayer? = page.layer
		while let current = layer {
			opacity *= Double((current.presentation() ?? current).opacity)
			if current === host.layer { break }
			layer = current.superlayer
		}
		return opacity
	}
}

private struct RecedePageStandIn: NSViewRepresentable {
	let view: NSView

	func makeNSView(context: Context) -> NSView { view }

	func updateNSView(
		_ nsView: NSView,
		context: Context
	) {}
}
