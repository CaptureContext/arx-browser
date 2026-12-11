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
	@Test
	internal func aPeekIsLoadingUntilItsPageHasLoadedOrFailed() async throws {
		var peek = Self.peek(isTemporary: true)
		#expect(peek.isLoadingPage, "a new page the engine hasn't reported yet")

		peek.viewer.navigation = .init(url: peek.tab.restoration.url, isLoading: true)
		#expect(peek.isLoadingPage)

		peek.viewer.navigation.isLoading = false
		#expect(!peek.isLoadingPage)

		peek.viewer.navigation.isLoading = true
		peek.viewer.failure = "The page didn't load."
		#expect(!peek.isLoadingPage, "a failed page isn't loading")

		peek.viewer.failure = nil
		peek.phase = .releasing
		#expect(!peek.isLoadingPage, "a Peek on its way out isn't loading")

		// A tab shown in a Peek has its page already.
		#expect(!Self.peek(isTemporary: false).isLoadingPage)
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
		var state = Self.peek(isTemporary: true)
		if !isLoading {
			state.viewer.tab = state.tab
			state.viewer.navigation.url = state.tab.restoration.url
			state.viewer.navigation.isLoading = false
		}
		#expect(state.isLoadingPage == isLoading)
		var host: NSView?
		let client = BrowserSurfaceClient(attach: { _, view in host = view }, detach: { _ in })
		state.viewer.tab = state.tab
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
		let expected: [CGFloat] = isLoading ? [BrowserMetrics.Peek.loadingContentBlurRadius] : []
		try await pollUntil("the card's page blur", within: .seconds(5)) {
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
