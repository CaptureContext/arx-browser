import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
import MainFeature
import PeekFeature
import ViewerFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1424: a Peek's page was sometimes drawn smaller than its card, with an empty strip down
/// the right and along the bottom.
///
/// The card grows out of the clicked link under a SwiftUI scale, which is a layer transform above
/// the page's view. Chromium sizes the view a page gets at a commit from the page's bounds
/// converted to the window, and AppKit's conversion includes that transform, so a page that
/// committed while the card was at 94% got a view 94% of the card's size, which then only
/// followed the card's changes. The pages here size their contents the same way.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekPageSizeTests {
	/// The scale is held here instead of animated, so the commit is sure to land under it: the
	/// card's opening scales it the same way for half a second.
	@Test
	internal func aPageThatCommitsUnderAScaleFillsItsHostOnceTheScaleHasGone() async throws {
		let page = ChromiumLikePage()
		var host: NSView?
		let client = BrowserSurfaceClient(
			attach: { _, view in
				host = view
				Self.mount(page, in: view)
			},
			detach: { _ in }
		)
		let scale = HeldScale()
		let content = NSHostingView(rootView: ScaledSurface(scale: scale, client: client))
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 800, height: 600),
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
		let full = CGSize(width: 800, height: 600)

		// As a card 94% of the way through growing.
		scale.value = 0.94
		try await pollUntil("the scaled host", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			guard let host, page.window === window, host.bounds.size == full else { return false }
			return abs(host.convert(host.bounds, to: nil).width - full.width * 0.94) < 0.5
		}
		page.commit()
		let contents = try #require(page.contents)

		// The scenario: the page's contents were made smaller than the page.
		#expect(abs(contents.frame.width - full.width * 0.94) < 0.5, "\(contents.frame)")

		scale.value = 1
		try await pollUntil("the page's contents fill the host", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return Self.isClose(contents.frame.size, full) && contents.told.last == full
		}
		#expect(Self.isClose(page.frame.size, full), "\(page.frame)")
	}

	@Test
	internal func aPeeksPageIsItsCardsSizeOnceTheCardHasOpened() async throws {
		let peek = try await Self.openPeek()
		defer { peek.close() }

		let card = Self.pageSize(in: peek.window)
		let contents = try #require(peek.page.contents)
		try await pollUntil("the page's contents fill the card", within: .seconds(5)) {
			Self.isClose(contents.frame.size, card) && contents.told.last == card
		}
		#expect(Self.isClose(peek.page.frame.size, card), "\(peek.page.frame)")
		expectNoDifference(peek.page.superview?.bounds.size, card)
	}

	@Test
	internal func thePageFollowsTheCardWhenTheWindowResizes() async throws {
		let peek = try await Self.openPeek()
		defer { peek.close() }

		let contents = try #require(peek.page.contents)
		try await pollUntil("the page's contents fill the card", within: .seconds(5)) {
			contents.told.last == Self.pageSize(in: peek.window)
		}

		peek.window.setContentSize(.init(width: 980, height: 640))
		try await pollUntil("the page's contents fill the resized card", within: .seconds(5)) {
			peek.content.layoutSubtreeIfNeeded()
			return contents.told.last == Self.pageSize(in: peek.window)
		}
		#expect(Self.isClose(contents.frame.size, Self.pageSize(in: peek.window)), "\(contents.frame)")
		#expect(Self.isClose(peek.page.frame.size, Self.pageSize(in: peek.window)), "\(peek.page.frame)")
	}

	/// Whether two sizes are the same to a hundredth of a point: AppKit moves a view between
	/// scaled and unscaled superviews through arithmetic that leaves a size a hair off.
	private static func isClose(
		_ size: CGSize,
		_ other: CGSize
	) -> Bool {
		abs(size.width - other.width) < 0.01 && abs(size.height - other.height) < 0.01
	}

	/// The size of the card's page in a window with no viewer pane: the window-inset card less
	/// the buttons beside it.
	private static func pageSize(in window: NSWindow) -> CGSize {
		// The card is in its pane's tab content (DEV-1529), and the pane fills the window here.
		let size = window.contentView?.bounds.size ?? .zero
		let card = BrowserMetrics.Peek.frame(inPane: CGRect(origin: .zero, size: size))
		let controls = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		return .init(width: card.width - controls, height: card.height)
	}

	/// A window hosting Peek's presentation with a Peek opened from a click, growing out of the
	/// clicked point, and its page.
	private static func openPeek() async throws -> HostedPeek {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		let state = AppFeature.State(main: main)

		let page = ChromiumLikePage()
		page.commit()
		let client = BrowserSurfaceClient(
			// Only the Peek's page: the pane's own tab has none here.
			attach: { id, view in
				guard id != organization.tabs[0].id else { return }
				Self.mount(page, in: view)
			},
			detach: { _ in }
		)
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = client
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		let origin = CGPoint(x: -10_000, y: -10_000)
		let window = NSWindow(
			contentRect: .init(origin: origin, size: .init(width: 1200, height: 800)),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let content = NSHostingView(
			rootView: ViewerView(store: store.scope(state: \.main.viewer, action: \.main.viewer), surface: client)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.modifier(PeekHostPresentation(store: store, windowID: state.main.id, surface: client))
		)
		window.contentView = content
		content.layoutSubtreeIfNeeded()
		window.displayIfNeeded()
		let peek = HostedPeek(window: window, content: content, page: page)

		let source = try #require(state.peekSource(windowID: state.main.id, paneID: state.main.viewer.activePaneID))
		store.send(.peekPresentation(.ui(.peekURLFromSource(
			URL(string: "https://preview.example/")!,
			source,
			origin: .init(x: origin.x + 300, y: origin.y + 500)
		))))
		try await pollUntil("the page's host", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			return page.window === window
		}
		return peek
	}

	/// As `ChromiumBrowserEngine.mount(_:in:)`.
	private static func mount(
		_ page: NSView,
		in host: NSView
	) {
		guard page.superview !== host else { return }
		page.frame = host.bounds
		page.autoresizingMask = [.width, .height]
		host.addSubview(page)
	}
}

@MainActor
@Observable
private final class HeldScale {
	var value: CGFloat = 1
}

private struct ScaledSurface: View {
	let scale: HeldScale
	let client: BrowserSurfaceClient

	var body: some View {
		BrowserSurface(tabID: .init(rawValue: UUID(1424)), client: client)
			.scaleEffect(scale.value)
	}
}

@MainActor
private struct HostedPeek {
	let window: NSWindow
	let content: NSView
	let page: ChromiumLikePage

	func close() {
		window.contentView = nil
		window.close()
	}
}

/// Stands in for Chromium's `WebContentsViewCocoa`: at a commit it gets a new contents view, sized
/// as `WebContentsImpl::GetSizeForMainFrame` says, its own bounds converted to the window, and
/// resizing with it from then on.
private final class ChromiumLikePage: NSView {
	private(set) var contents: ChromiumLikeContents?
	private(set) var committedSizes: [CGSize] = []

	func commit() {
		contents?.removeFromSuperview()
		let size = window == nil ? bounds.size : convert(bounds, to: nil).size
		let view = ChromiumLikeContents(frame: .init(origin: .zero, size: size))
		view.autoresizingMask = [.width, .height]
		addSubview(view)
		contents = view
		committedSizes.append(size)
	}
}

/// Stands in for Chromium's `RenderWidgetHostViewCocoa`, which tells the page its size from
/// `sendViewBoundsInWindowToHost`: its bounds converted to the window, when its frame changes
/// and when it joins a window.
private final class ChromiumLikeContents: NSView {
	var told: [CGSize] = []

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		tell()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		tell()
	}

	private func tell() {
		guard window != nil else { return }
		let size = convert(bounds, to: nil).size
		told.append(.init(width: (size.width * 100).rounded() / 100, height: (size.height * 100).rounded() / 100))
	}
}
