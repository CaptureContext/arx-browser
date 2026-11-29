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

/// DEV-1424: while a Peek's page loads, the page behind blurs further, with the one blur it
/// already had, and the card's buttons start half a step below its top edge.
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

	@Test
	internal func theBlurBehindIsFurtherOnlyWhileLoading() async throws {
		expectNoDifference(BrowserMetrics.Peek.backgroundBlurRadius(isLoading: false), BrowserMetrics.Peek.backgroundBlurRadius)
		expectNoDifference(BrowserMetrics.Peek.backgroundBlurRadius(isLoading: true), BrowserMetrics.Peek.loadingBackgroundBlurRadius)
		#expect(BrowserMetrics.Peek.loadingBackgroundBlurRadius > BrowserMetrics.Peek.backgroundBlurRadius)
	}

	/// The page keeps one blur filter whose radius changes; a second one over it would blur twice.
	@Test
	internal func thePageBehindKeepsOneBlurWhoseRadiusChanges() async throws {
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
			BrowserMetrics.Peek.loadingBackgroundBlurRadius,
			BrowserMetrics.Peek.backgroundBlurRadius,
			BrowserMetrics.Peek.loadingBackgroundBlurRadius,
			0,
		] {
			radius.value = value
			try await pollUntil("the page's blur at \(value)", within: .seconds(5)) {
				content.layoutSubtreeIfNeeded()
				return host.map(Self.blurRadii) == (value > 0 ? [value] : [])
			}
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
}

private struct BlurredSurface: View {
	let radius: BlurRadius
	let client: BrowserSurfaceClient

	var body: some View {
		BrowserSurface(tabID: .init(rawValue: UUID(1429)), client: client)
			.environment(\.browserSurfaceBlurRadius, radius.value)
	}
}
