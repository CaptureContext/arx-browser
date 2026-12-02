#if DEBUG
import AppKit
import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `page-picture-top-edge` phase (the PagePiP top-edge gap issue, #7),
/// run only when the runner sets `ARX_PAGE_PICTURE_TOP_EDGE_SMOKE`. Page PiP floats a page, is
/// thrown to the top right corner, and its header hides and shows as when the pointer leaves and
/// comes back (the smokes otherwise keep it shown):
///
/// 1. Pinned to the top edge, the page rises as the header hides, to the page inset below the
///    window's top edge, keeping its size.
/// 2. The header shows again, and the page is back below it.
/// 3. Thrown to the bottom right corner, the page stays where it is as the header hides.
///
/// It measures the page's own view, which a person clicks, in the window.
@MainActor
internal enum PagePictureTopEdgeSmoke {
	internal static let page: String = "page-picture-top-edge.html"
	private static let marker: String = "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let shown = store.main.viewer.item.tab?.id
		let before = Set(store.main.sidebar.organization.tabs.ids)
		defer {
			if store.pagePictureInPicture != nil {
				store.send(.pictureInPicture(.ui(.closePagePictureInPicture(focusesTab: false))))
			}
			for tab in store.main.sidebar.organization.tabs.ids where !before.contains(tab) {
				store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
			}
			if let shown { store.send(.main(.ui(.selectTab(shown)))) }
		}
		try await OvernightHandCheck.makeKey(window)

		let tab = try await OvernightHandCheck.openTab(
			OvernightHandCheck.fixture(page, baseURL: baseURL),
			title: "Arx PiP top edge",
			store: store
		)
		let panel = try await float(tab, store: store)
		let metrics = BrowserMetrics.LittleArx.self

		// 1. Pinned to the top edge, the page rises to the edge as the header hides.
		try await settle(panel, at: .topRight)
		let resting = try pageFrame(in: panel)
		try expect("the header shows above the page", page: resting, gap: metrics.toolbarHeight, in: panel)
		try await header(shows: false, in: panel)
		try await HandCheckSmoke.wait("the page rises to the top edge", context: { describe(panel) }) {
			(try? pageFrame(in: panel)).map { gap(above: $0, in: panel) }.map { abs($0 - metrics.pageInset) < 0.5 } ?? false
		}
		let risen = try pageFrame(in: panel)
		guard abs(risen.height - resting.height) < 0.5, abs(risen.width - resting.width) < 0.5 else {
			throw HandCheckSmoke.Failure("the page changed size as it rose: \(resting) → \(risen)")
		}
		print("\(marker) pinned top: page rose to the edge")

		// 2. The header shows again, and the page goes back down below it.
		try await header(shows: true, in: panel)
		try await HandCheckSmoke.wait("the page goes back below the header", context: { describe(panel) }) {
			(try? pageFrame(in: panel)).map { abs(gap(above: $0, in: panel) - metrics.toolbarHeight) < 0.5 } ?? false
		}
		print("\(marker) header shown: page back down")

		// 3. Pinned to the bottom edge, the page stays where it is.
		try await settle(panel, at: .bottomRight)
		try await header(shows: false, in: panel)
		try await Task.sleep(for: .seconds(BrowserMetrics.PagePictureInPictureChrome.hideDelay + 1))
		try expect("the page stays at a bottom corner", page: try pageFrame(in: panel), gap: metrics.toolbarHeight, in: panel)
		try await header(shows: true, in: panel)
		print("\(marker) pinned bottom: page stayed")

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	/// Floats the tab the window shows with the Picture in Picture command.
	private static func float(
		_ tab: BrowserCore.Tab.ID,
		store: StoreOf<AppFeature>
	) async throws -> NSWindow {
		let target = AppFeature.CommandTarget.window(store.main.id, paneID: store.main.viewer.activePaneID)
		try await HandCheckSmoke.wait("Picture in Picture is enabled") {
			store.state.commandContext(for: target).map { BrowserCommand.pagePictureInPicture.isEnabled(in: $0) } == true
		}
		store.send(.ui(.command(.pagePictureInPicture, target)))
		var panel: NSWindow?
		try await HandCheckSmoke.wait("the tab floats in Page PiP's window") {
			guard let current = store.pagePictureInPicture, current.tabID == tab, current.isFloating else { return false }
			panel = NSApp.windows.first { window in
				window.identifier?.rawValue == PagePictureInPicturePanel.identifier && window.isVisible
			}
			return panel != nil
		}
		guard let panel else { throw HandCheckSmoke.Failure("Page PiP's window went away") }
		return panel
	}

	/// Throws the window towards `corner` and waits for it to rest there.
	private static func settle(
		_ panel: NSWindow,
		at corner: PagePictureInPictureMotion.Corner
	) async throws {
		guard let mover = (panel as? any PagePictureInPictureMoving)?.pictureInPictureMover
		else { throw HandCheckSmoke.Failure("Page PiP's window has no mover") }

		let speed: CGFloat = 6_000
		let isTop = corner == .topLeft || corner == .topRight
		let isRight = corner == .topRight || corner == .bottomRight
		mover.settle(velocity: .init(dx: isRight ? speed : -speed, dy: isTop ? speed : -speed))
		try await HandCheckSmoke.wait("the window rests at \(corner)", context: { describe(panel) }) {
			guard
				mover.corner == corner,
				let rest = PagePictureInPictureMotion.rest(
					for: panel.frame,
					at: corner,
					areas: NSScreen.screens.map(\.visibleFrame)
				)
			else { return false }

			return abs(panel.frame.minX - rest.frame.minX) < 0.5 && abs(panel.frame.minY - rest.frame.minY) < 0.5
		}
	}

	private static func header(
		shows: Bool,
		in panel: NSWindow
	) async throws {
		NotificationCenter.default.post(
			name: PagePictureInPictureHeaderVisibility.smokeRequest,
			object: panel,
			userInfo: ["shows": shows]
		)
		try await Task.sleep(for: .milliseconds(100))
	}

	/// The page's own view, in window points.
	private static func pageFrame(in panel: NSWindow) throws -> NSRect {
		guard
			let root = panel.contentView,
			let surface = HandCheckSmoke.views(under: root).first(where: { String(describing: type(of: $0)) == "SurfaceHost" })
		else { throw HandCheckSmoke.Failure("Page PiP's window shows no page") }

		return surface.convert(surface.bounds, to: nil)
	}

	/// How far the page's top is below the window's top edge.
	private static func gap(
		above page: NSRect,
		in panel: NSWindow
	) -> CGFloat {
		panel.frame.height - page.maxY
	}

	private static func expect(
		_ step: String,
		page: NSRect,
		gap value: CGFloat,
		in panel: NSWindow
	) throws {
		let measured = gap(above: page, in: panel)
		guard abs(measured - value) < 0.5 else {
			throw HandCheckSmoke.Failure("\(step): the gap above the page is \(measured), not \(value) (\(describe(panel)))")
		}
	}

	private static func describe(_ panel: NSWindow) -> String {
		let page = (try? pageFrame(in: panel)).map { "\($0)" } ?? "none"
		return "window=\(panel.frame) page=\(page)"
	}
}
#endif
