import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
import MainFeature
import PeekFeature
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
/// followed the card's changes. The page here sizes its contents the same way.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekPageSizeTests {
	@Test
	internal func aPageThatCommitsWhileTheCardGrowsEndsAtTheCardsSize() async throws {
		let peek = try await Self.openPeek(commitsWhileGrowing: true)
		defer { peek.close() }

		// The scenario: the page's contents were made smaller than the card.
		let card = Self.pageSize(in: peek.window)
		let contents = try #require(peek.page.contents)
		#expect(try #require(peek.page.committedSizes.last).width < card.width - 1)

		try await pollUntil("the page's contents fill the card", within: .seconds(5)) {
			contents.frame.size == card && contents.told.last == card
		}
		expectNoDifference(peek.page.frame.size, card)
		expectNoDifference(peek.page.superview?.bounds.size, card)
	}

	@Test
	internal func thePageFollowsTheCardWhenTheWindowResizes() async throws {
		let peek = try await Self.openPeek(commitsWhileGrowing: false)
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
		expectNoDifference(contents.frame.size, Self.pageSize(in: peek.window))
		expectNoDifference(peek.page.frame.size, Self.pageSize(in: peek.window))
	}

	/// The size of the card's page in a window with no viewer pane: the window-inset card less
	/// the buttons beside it.
	private static func pageSize(in window: NSWindow) -> CGSize {
		let size = window.contentView?.bounds.size ?? .zero
		let inset = BrowserMetrics.Peek.inset(in: size)
		let controls = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		return .init(width: size.width - 2 * inset.width - controls, height: size.height - 2 * inset.height)
	}

	/// A window hosting Peek's presentation with a Peek opened from a click, and its page, which
	/// commits either while the card is still growing or before it's shown.
	private static func openPeek(commitsWhileGrowing: Bool) async throws -> HostedPeek {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		let state = AppFeature.State(main: main)

		let page = ChromiumLikePage()
		if !commitsWhileGrowing { page.commit() }
		var host: NSView?
		let client = BrowserSurfaceClient(
			attach: { _, view in
				host = view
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
			rootView: Color.gray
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
		guard commitsWhileGrowing else { return peek }

		// As a navigation to another site does, some way into the card's growth.
		try await pollUntil("the growing card", within: .seconds(5)) {
			content.layoutSubtreeIfNeeded()
			guard let host, host.bounds.width > 0 else { return false }
			return host.convert(host.bounds, to: nil).width < host.bounds.width - 1
		}
		page.commit()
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
