import AppKit
import AppUI
import SwiftUI
import Testing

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

	// MARK: - Helpers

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
