import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import SwiftUI
import Testing
import WebKit

@testable import MainFeature

/// DEV-1463: the chat panel is a sidebar that runs the window's full height, flush with its top,
/// bottom and trailing edges, while the page card's margin pads the page beside it.
@MainActor
@Suite
internal struct MainChatPanelRowLayoutTests {
	private static let size: CGSize = .init(width: 1_000, height: 600)
	private static let inset: CGFloat = BrowserMetrics.PageCard.inset

	@Test
	internal func theOpenPanelTakesTheWindowsFullHeight() throws {
		let frames = try Self.frames(isOpen: true, isDocked: true)
		let panel = try #require(frames.panel)
		#expect(panel.minY == 0)
		#expect(panel.height == Self.size.height)
		#expect(panel.maxX == Self.size.width)
		#expect(panel.width == 360)

		// The page keeps the card's margin on its top and bottom, and the gap before the panel.
		#expect(frames.page.minY == Self.inset)
		#expect(frames.page.maxY == Self.size.height - Self.inset)
		#expect(frames.page.maxX == panel.minX - Self.inset)
	}

	@Test
	internal func withThePanelShutThePageKeepsItsTrailingMargin() throws {
		let frames = try Self.frames(isOpen: false, isDocked: true)
		#expect(frames.panel == nil)
		#expect(frames.page.minY == Self.inset)
		#expect(frames.page.maxX == Self.size.width - Self.inset)
	}

	@Test
	internal func withTheSidebarHiddenThePageAndPanelReachEveryEdge() throws {
		let frames = try Self.frames(isOpen: true, isDocked: false)
		let panel = try #require(frames.panel)
		#expect(frames.page.minY == 0)
		#expect(frames.page.height == Self.size.height)
		#expect(panel.height == Self.size.height)
		#expect(panel.maxX == Self.size.width)
	}

	/// DEV-1476: a page beside the open panel lays out at the width it's shown at, so nothing of
	/// it is under the chat. A web view mounted in `BrowserSurface`'s host as the engines mount a page
	/// (filling it, resizing with it) reports `window.innerWidth` equal to the page card's width, after the
	/// panel opens with its animation, resizes and closes.
	@Test
	internal func thePageBesideThePanelLaysOutAtItsShownWidth() async throws {
		let model = ChatRowModel()
		let page = PageHost()
		let host = NSHostingView(rootView: ModelRow(model: model, page: page))
		host.frame = CGRect(origin: .zero, size: Self.size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: Self.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }

		await page.load()
		await Self.settle(host)
		let shut = try await page.innerWidth()
		#expect(shut == Int(page.host.frame.width))
		#expect(Int(page.host.frame.width) == Int(Self.size.width - Self.inset))

		withAnimation(.smooth(duration: 0.25)) { model.isOpen = true }
		await Self.settle(host, seconds: 0.8)
		let open = try await page.innerWidth()
		let shownWidth = Int(Self.size.width - 360 - Self.inset)
		#expect(Int(page.host.frame.width) == shownWidth)
		#expect(Int(page.webView.frame.width) == shownWidth)
		#expect(open == shownWidth)

		model.width = 480
		await Self.settle(host, seconds: 0.5)
		#expect(try await page.innerWidth() == Int(Self.size.width - 480 - Self.inset))

		withAnimation(.smooth(duration: 0.25)) { model.isOpen = false }
		await Self.settle(host, seconds: 0.8)
		#expect(try await page.innerWidth() == shut)
	}

	// MARK: - Helpers

	/// A web view mounted in `BrowserSurface`'s host as the engines mount a page: at the host's
	/// bounds, resizing with it.
	@MainActor
	private final class PageHost {
		let webView: WKWebView = .init()
		var host: NSView { webView.superview ?? webView }

		lazy var client: BrowserSurfaceClient = .init(
			attach: { [webView] _, host in
				guard webView.superview !== host else { return }
				webView.frame = host.bounds
				webView.autoresizingMask = [.width, .height]
				host.addSubview(webView)
			},
			detach: { [webView] host in
				if webView.superview === host { webView.removeFromSuperview() }
			}
		)

		func load() async {
			webView.loadHTMLString("<html><body>Page</body></html>", baseURL: nil)
			for _ in 0..<100 where webView.isLoading {
				try? await Task.sleep(for: .milliseconds(50))
			}
		}

		func innerWidth() async throws -> Int {
			let value = try await webView.evaluateJavaScript("window.innerWidth")
			return (value as? NSNumber)?.intValue ?? -1
		}
	}

	private struct ModelRow: View {
		let model: ChatRowModel
		let page: PageHost

		var body: some View {
			MainChatPanelRow(
				isOpen: model.isOpen,
				isDocked: true,
				width: model.width,
				onWidthCommitted: { _ in }
			) {
				BrowserSurface(tabID: .init(rawValue: UUID()), client: page.client)
			} panel: {
				Color.blue
			}
			.frame(width: MainChatPanelRowLayoutTests.size.width, height: MainChatPanelRowLayoutTests.size.height)
		}
	}

	private static func settle(
		_ host: NSView,
		seconds: TimeInterval = 0.2
	) async {
		let end = Date.now.addingTimeInterval(seconds)
		while Date.now < end {
			host.layoutSubtreeIfNeeded()
			try? await Task.sleep(for: .milliseconds(20))
		}
	}

	private final class Frames {
		var page: CGRect = .zero
		var panel: CGRect?
	}

	private static func frames(
		isOpen: Bool,
		isDocked: Bool
	) throws -> (page: CGRect, panel: CGRect?) {
		let frames: Frames = .init()
		let row = MainChatPanelRow(
			isOpen: isOpen,
			isDocked: isDocked,
			width: 360,
			onWidthCommitted: { _ in }
		) {
			Color.red.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("row")) }) { frames.page = $0 }
		} panel: {
			Color.blue.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("row")) }) { frames.panel = $0 }
		}
		.coordinateSpace(.named("row"))
		.frame(width: size.width, height: size.height)

		let host = NSHostingView(rootView: row)
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<4 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
		window.close()
		return (frames.page, frames.panel)
	}
}

/// The row's inputs, changed as a window's state changes them.
@MainActor
@Observable
internal final class ChatRowModel {
	internal var isOpen: Bool = false
	internal var width: Double = 360
}
