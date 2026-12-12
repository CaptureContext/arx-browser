import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import CustomDump
import Foundation
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1424: while a Peek's page loads, its card's page is blurred and comes into focus once it
/// has loaded (Max, 12 Dec 2026; before, the page behind blurred further), and the card's buttons
/// start half a step below its top edge.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekLoadingTests {
	/// DEV-1533: only the Peek's first page blurs, from opening until the engine reports it
	/// loaded. Navigating inside the Peek afterwards keeps the page on screen sharp.
	@Test
	internal func onlyThePeeksFirstLoadBlurs() async throws {
		let store = Self.store(isTemporary: true)
		#expect(store.isLoadingPage, "a new page the engine hasn't reported yet")

		Self.report(store, url: store.tab.restoration.url, isLoading: true)
		#expect(store.isLoadingPage)
		#expect(store.firstLoad == .loading)

		Self.report(store, url: store.tab.restoration.url, isLoading: false)
		#expect(!store.isLoadingPage)
		#expect(store.firstLoad == .done)

		// A link followed inside the Peek, and a reload.
		let next = URL(string: "https://arx.example/changelog/0.6.0")!
		Self.report(store, url: next, isLoading: true)
		#expect(!store.isLoadingPage, "a later load in the same Peek doesn't blur")
		Self.report(store, url: next, isLoading: false)
		Self.report(store, url: next, isLoading: true)
		#expect(!store.isLoadingPage)
	}

	@Test
	internal func aFailedFirstLoadEndsTheBlurForGood() async throws {
		let store = Self.store(isTemporary: true)
		Self.report(store, url: store.tab.restoration.url, isLoading: true)
		#expect(store.isLoadingPage)

		store.send(.viewer(.event(.failed(store.tab.id, store.viewer.generation, "The page didn't load."))))
		#expect(!store.isLoadingPage, "a failed page isn't loading")
		#expect(store.firstLoad == .done)

		store.send(.viewer(.ui(.dismissFailure)))
		Self.report(store, url: store.tab.restoration.url, isLoading: true)
		#expect(!store.isLoadingPage, "trying again isn't the first load")
	}

	@Test
	internal func aPeekOfALoadedTabNeverBlurs() async throws {
		let store = Self.store(isTemporary: false)
		#expect(!store.isLoadingPage)

		Self.report(store, url: store.tab.restoration.url, isLoading: true)
		#expect(!store.isLoadingPage, "the tab's page is on screen as it loads again")
	}

	@Test
	internal func aStaleReportDoesntEndTheFirstLoad() async throws {
		let store = Self.store(isTemporary: true)
		store.send(.viewer(.event(.navigation(store.tab.id, store.viewer.generation - 1, .init(url: store.tab.restoration.url)))))
		#expect(store.firstLoad == .pending)
		#expect(store.isLoadingPage)
	}

	@Test
	internal func aPeekOnItsWayOutIsntLoading() async throws {
		var peek = Self.peek(isTemporary: true)
		#expect(peek.isLoadingPage)
		peek.phase = .releasing
		#expect(!peek.isLoadingPage)
		peek.phase = .dismissing
		#expect(!peek.isLoadingPage)
	}

	/// Max's values (12 Dec 2026): the page behind at 0.975 and 10 points whether or not the
	/// Peek's page is loading, and the Peek's own page at 24 points while it loads.
	@Test
	internal func thePageBehindKeepsItsBlurAndThePeeksPageBlursWhileLoading() {
		expectNoDifference(BrowserMetrics.Peek.backgroundScale, 0.975)
		expectNoDifference(BrowserMetrics.Peek.backgroundBlurRadius, 10)
		expectNoDifference(BrowserMetrics.Peek.loadingContentBlurRadius, 24)
	}

	/// The card's engine page carries the loading blur while it's on its way, and none once it
	/// has loaded.
	@Test(arguments: [true, false])
	internal func theCardsPageBlursOnlyWhileItLoads(isLoading: Bool) async throws {
		try await Self.expectPageBlur(isLoading ? [BrowserMetrics.Peek.loadingContentBlurRadius] : []) { state in
			if !isLoading {
				state.viewer.navigation.url = state.tab.restoration.url
				state.viewer.navigation.isLoading = false
				state.firstLoad = .done
			}
			#expect(state.isLoadingPage == isLoading)
		}
	}

	/// DEV-1533: the card's engine page blurs as the card closes, whether or not its first load
	/// has finished, and a later load doesn't blur it.
	@Test
	internal func theCardsPageBlursAsItClosesAndNotOnALaterLoad() async throws {
		try await Self.expectPageBlur([BrowserMetrics.Peek.dismissalBlurRadius]) { state in
			state.phase = .dismissing
			state.isDismissed = true
		}
		try await Self.expectPageBlur([]) { state in
			state.firstLoad = .done
			state.viewer.navigation = .init(url: URL(string: "https://arx.example/next")!, isLoading: true)
		}
	}

	private static func expectPageBlur(
		_ expected: [CGFloat],
		sourceLocation: SourceLocation = #_sourceLocation,
		_ prepare: (inout PeekFeature.State) -> Void
	) async throws {
		var state = Self.peek(isTemporary: true)
		state.viewer.tab = state.tab
		prepare(&state)
		var host: NSView?
		let client = BrowserSurfaceClient(attach: { _, view in host = view }, detach: { _ in })
		let store = Store(initialState: state) { PeekFeature() }
		let content = NSHostingView(rootView: PeekView(store: store, surface: client).frame(width: 600, height: 400))
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 600, height: 400),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = content
		defer {
			window.contentView = nil
			window.close()
		}
		try await pollUntil("the card's page blur at \(expected)", within: .seconds(5), sourceLocation: sourceLocation) {
			content.layoutSubtreeIfNeeded()
			return host.map(Self.blurRadii) == expected
		}
	}

	/// The page keeps one blur filter whose radius changes; a second one over it would blur twice.
	@Test
	internal func thePageKeepsOneBlurWhoseRadiusChanges() async throws {
		var host: NSView?
		let client = BrowserSurfaceClient(attach: { _, view in host = view }, detach: { _ in })
		let radius = BlurRadius()
		let content = NSHostingView(rootView: BlurredSurface(radius: radius, client: client))
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 320, height: 200),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = content
		defer {
			window.contentView = nil
			window.close()
		}

		for value in [
			BrowserMetrics.Peek.loadingContentBlurRadius,
			BrowserMetrics.Peek.dismissalBlurRadius,
			BrowserMetrics.Peek.loadingContentBlurRadius,
			0,
		] {
			radius.value = value
			try await pollUntil("the page's blur at \(value)", within: .seconds(5)) {
				content.layoutSubtreeIfNeeded()
				return host.map(Self.blurRadii) == (value > 0 ? [value] : [])
			}
		}
	}

	/// Easing into focus, the page keeps its filter, easing to nothing, and loses it once it's
	/// sharp; blurred again meanwhile, it keeps it.
	@Test
	internal func aPageEasesIntoFocusThenLosesItsFilter() async throws {
		var host: NSView?
		let client = BrowserSurfaceClient(attach: { _, view in host = view }, detach: { _ in })
		let radius = BlurRadius()
		radius.easesOut = true
		let content = NSHostingView(rootView: BlurredSurface(radius: radius, client: client))
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 320, height: 200),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = content
		window.orderFrontRegardless()
		defer {
			window.contentView = nil
			window.close()
		}
		radius.value = BrowserMetrics.Peek.loadingContentBlurRadius
		try await pollUntil("the loading blur", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return host.map(Self.blurRadii) == [BrowserMetrics.Peek.loadingContentBlurRadius]
		}

		radius.value = 0
		content.layoutSubtreeIfNeeded()
		let easing = try #require(host)
		#expect(Self.blurRadii(of: easing) == [0], "the filter stays as the page eases into focus")
		#expect(easing.layer?.animationKeys()?.isEmpty == false, "it eases")
		try await pollUntil("the filter gone once the page is sharp", within: .seconds(5)) {
			CATransaction.flush()
			return Self.blurRadii(of: easing).isEmpty
		}
	}

	@Test
	internal func theButtonsStartHalfAStepBelowTheCardsTop() async throws {
		let step = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.Control.spacing
		expectNoDifference(BrowserMetrics.Peek.Control.topInset, step / 2)
		expectNoDifference(BrowserMetrics.Peek.Control.topInset, 23)
	}

	private static func store(isTemporary: Bool) -> StoreOf<PeekFeature> {
		var state = Self.peek(isTemporary: isTemporary)
		state.viewer = .init(tab: state.tab, generation: 3)
		return Store(initialState: state) { PeekFeature() }
	}

	private static func report(_ store: StoreOf<PeekFeature>, url: URL, isLoading: Bool) {
		store.send(.viewer(.event(.navigation(
			store.tab.id,
			store.viewer.generation,
			.init(url: url, title: "Changelog", isLoading: isLoading)
		))))
	}

	/// The radius of every Gaussian blur on the page host's layer.
	private static func blurRadii(of host: NSView) -> [CGFloat] {
		(host.layer?.filters ?? []).compactMap { ($0 as? NSObject)?.value(forKey: "inputRadius") as? CGFloat }
	}

	private static func peek(isTemporary: Bool) -> PeekFeature.State {
		let tab = BrowserCore.Tab(
			id: .init(rawValue: UUID(1424)),
			profileID: .init(rawValue: UUID(1)),
			restoration: .init(title: "Changelog", url: URL(string: "https://arx.example/changelog")!)
		)
		return .init(
			id: UUID(1425),
			source: .init(
				windowID: UUID(1426),
				paneID: UUID(1427),
				tabID: nil,
				spaceID: .init(rawValue: UUID(1428)),
				profileID: tab.profileID,
				identity: "Default"
			),
			tab: tab,
			isTemporary: isTemporary
		)
	}
}

@MainActor
@Observable
private final class BlurRadius {
	var value: CGFloat = 0
	var easesOut: Bool = false
}

private struct BlurredSurface: View {
	let radius: BlurRadius
	let client: BrowserSurfaceClient

	var body: some View {
		BrowserSurface(tabID: .init(rawValue: UUID(1429)), client: client)
			.environment(\.browserSurfaceBlurRadius, radius.value)
			.environment(\.browserSurfaceBlurEasesOut, radius.easesOut)
	}
}
