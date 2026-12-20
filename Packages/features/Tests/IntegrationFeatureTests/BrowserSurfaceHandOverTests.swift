import AppKit
import BrowserCore
import BrowserSurfaceClient
import Foundation
import Observation
import SwiftUI
import _ComposableArchitecture
import Testing
import _TestSupport

/// Max, 20 Dec 2026 (DEV-1536): back on a tab with a split, a pane's Peek showed only its card,
/// empty and opaque gray, until a pinch scaled it and its page came in.
@MainActor
@Suite(.renderTurn, .serialized)
internal struct BrowserSurfaceHandOverTests {
	/// Two hosts for one tab, as a Peek's card over its pane and the same card coming in with its
	/// space: the one that attached last has the page. Its going away hands the page to the other
	/// within the window, instead of taking it out and leaving the other empty until something
	/// updates it.
	@Test
	internal func aHostGoingAwayHandsItsPageToAnotherThatShowsTheTab() async throws {
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID(1_536))
		let page = NSView(frame: .init(x: 0, y: 0, width: 10, height: 10))
		var owner: NSView?
		var unmounts: Int = 0

		// As the engine's: attach maps the tab to the host and moves the page across; detach
		// unmounts only a page still mapped to that host.
		let client = BrowserSurfaceClient(
			attach: { _, host in
				// A page in a window waits for a host to join one, then moves straight across.
				if page.window != nil, host.window == nil { return }
				owner = host
				if page.superview !== host {
					page.frame = host.bounds
					host.addSubview(page)
				}
			},
			detach: { host in
				guard owner === host else { return }
				owner = nil
				page.removeFromSuperview()
				unmounts += 1
			}
		)
		let model = HandOverModel()
		let (host, window) = Self.window(HandOverRoot(model: model, tabID: tabID, client: client))
		defer {
			window.contentView = nil
			window.close()
		}
		await waitWhile { page.window == nil }
		let card = try #require(page.superview)

		// The second host comes and takes the page.
		model.showsArrival = true
		host.layoutSubtreeIfNeeded()
		await waitWhile { page.superview === card }
		let arrival = try #require(page.superview)
		#expect(arrival !== card)

		// It goes; the card takes the page back without the page leaving the window.
		model.showsArrival = false
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(50))
		#expect(page.superview === card)
		#expect(page.window === window)
		expectNoDifference(unmounts, 0)
	}

	/// A page coming into a host from outside every window shows nothing of its own until it has
	/// drawn, so the card's glass shows instead of the page's solid background; then it shows.
	@Test
	internal func aPageComingIntoTheWindowStaysOutOfSightUntilItHasDrawn() async throws {
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID(1_537))
		let page = NSView(frame: .init(x: 0, y: 0, width: 10, height: 10))
		let drawn = LockIsolated(false)
		let client = BrowserSurfaceClient(
			attach: { _, host in
				if page.superview !== host {
					page.frame = host.bounds
					host.addSubview(page)
				}
			},
			detach: { _ in page.removeFromSuperview() },
			hasFrame: { _ in drawn.value }
		)
		let model = HandOverModel()
		let (_, window) = Self.window(HandOverRoot(model: model, tabID: tabID, client: client))
		defer {
			window.contentView = nil
			window.close()
		}
		await waitWhile { page.window == nil }
		try await Task.sleep(for: .milliseconds(50))
		expectNoDifference(page.alphaValue, 0)

		drawn.setValue(true)
		await waitWhile { page.alphaValue < 1 }
		expectNoDifference(page.alphaValue, 1)
	}

	/// A page moved from one host to another in its window has drawn: it shows at once.
	@Test
	internal func aPageMovedWithinItsWindowShowsAtOnce() async throws {
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID(1_538))
		let page = NSView(frame: .init(x: 0, y: 0, width: 10, height: 10))
		let client = BrowserSurfaceClient(
			attach: { _, host in
				if page.window != nil, host.window == nil { return }
				if page.superview !== host {
					page.frame = host.bounds
					host.addSubview(page)
				}
			},
			detach: { _ in },
			hasFrame: { _ in false }
		)
		let model = HandOverModel()
		let (host, window) = Self.window(HandOverRoot(model: model, tabID: tabID, client: client))
		defer {
			window.contentView = nil
			window.close()
		}
		await waitWhile { page.window == nil }
		let card = try #require(page.superview)

		// It never draws here, so the first host keeps it out of sight; moved across, it shows.
		model.showsArrival = true
		host.layoutSubtreeIfNeeded()
		await waitWhile { page.superview === card }
		#expect(page.window === window)
		expectNoDifference(page.alphaValue, 1)
	}

	private static func window(_ root: some View) -> (NSHostingView<AnyView>, NSWindow) {
		let host = NSHostingView(rootView: AnyView(root))
		host.frame = .init(x: 0, y: 0, width: 400, height: 300)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		return (host, window)
	}
}

@MainActor
@Observable
private final class HandOverModel {
	var showsArrival: Bool = false
}

private struct HandOverRoot: View {
	let model: HandOverModel
	let tabID: BrowserCore.Tab.ID
	let client: BrowserSurfaceClient

	var body: some View {
		ZStack {
			BrowserSurface(tabID: tabID, client: client)
				.frame(width: 300, height: 200)
			if model.showsArrival {
				BrowserSurface(tabID: tabID, client: client)
					.frame(width: 300, height: 200)
			}
		}
	}
}
