import AppKit
import BrowserCore
import BrowserSurfaceClient
import Foundation
import Observation
import SwiftUI
import Testing
import _TestSupport

/// A Peek's card hands its page to the tab it became (29 Nov 2026): its host neither takes the
/// page back nor lets it go, so the pane's host takes it straight across, whichever of the two
/// SwiftUI updates first, and the card hears once the page has left it.
@MainActor
@Suite(.renderTurn, .serialized)
internal struct BrowserSurfaceYieldTests {
	@Test
	internal func aYieldingHostLetsAnotherTakeItsPageWithoutLettingItGo() async throws {
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID(1_425))
		let page = NSView(frame: .init(x: 0, y: 0, width: 10, height: 10))
		var owner: NSView?
		var attaches: [ObjectIdentifier] = []
		var unmounts: Int = 0

		// As the engine's: attach maps the tab to the host first and moves the page across;
		// detach unmounts only a page still mapped to that host.
		let client = BrowserSurfaceClient(
			attach: { _, host in
				attaches.append(ObjectIdentifier(host))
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
		let model = YieldModel()
		let host = NSHostingView(rootView: YieldRoot(model: model, tabID: tabID, client: client))
		host.frame = .init(x: 0, y: 0, width: 400, height: 300)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer {
			window.contentView = nil
			window.close()
		}
		host.layoutSubtreeIfNeeded()
		await waitWhile { page.window == nil }
		let card = try #require(page.superview)

		// The card yields and the pane shows the tab in the same update.
		var handedOver: [BrowserCore.Tab.ID] = []
		let attachesBeforeYield: Int = attaches.count
		model.yielded = { handedOver.append($0) }
		model.isYielding = true
		model.showsPane = true
		host.layoutSubtreeIfNeeded()
		await waitWhile { handedOver.isEmpty }

		let pane = try #require(page.superview)
		#expect(pane !== card)
		#expect(page.window === window, "the page never left the window")
		expectNoDifference(unmounts, 0)
		expectNoDifference(handedOver, [tabID])

		// Whatever updates the card now, it never takes the page back.
		model.revision += 1
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(50))
		#expect(page.superview === pane)
		#expect(!attaches[attachesBeforeYield...].contains(ObjectIdentifier(card)), "\(attaches.count) attaches")

		// The card goes; its detach finds the page mapped to the pane.
		model.showsCard = false
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(50))
		#expect(page.superview === pane)
		expectNoDifference(unmounts, 0)
		expectNoDifference(handedOver, [tabID])
	}

	/// The page behind a Peek clears its own blur a frame at a time as the fader's fraction falls,
	/// without SwiftUI and with no easing.
	@Test
	internal func theFaderScalesThePagesBlurAtOnce() async throws {
		let fader = BrowserSurfaceBlurFader()
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID(1_426))
		let client = BrowserSurfaceClient(attach: { _, _ in }, detach: { _ in })
		let host = NSHostingView(rootView: BrowserSurface(tabID: tabID, client: client)
			.environment(\.browserSurfaceBlurRadius, 12)
			.environment(\.browserSurfaceBlurFader, fader))
		host.frame = .init(x: 0, y: 0, width: 200, height: 100)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer {
			window.contentView = nil
			window.close()
		}
		host.layoutSubtreeIfNeeded()
		await waitWhile { fader.pageCount == 0 }
		let surface = try #require(Self.surfaceHost(in: host))
		func radius() -> CGFloat? {
			(surface.layer?.filters?.first as? NSObject)?.value(forKey: "inputRadius") as? CGFloat
		}
		guard radius() != nil else {
			// Core Animation's gaussian filter is private; without it the page stays sharp.
			return
		}

		expectNoDifference(radius(), 12)
		fader.fraction = 0.25
		expectNoDifference(radius(), 3)
		#expect(surface.layer?.animationKeys()?.isEmpty ?? true, "stepped, never eased")
		fader.fraction = 0
		#expect((radius() ?? 0) <= 0.01)
	}

	private static func surfaceHost(in view: NSView) -> NSView? {
		if String(describing: type(of: view)).contains("SurfaceHost") { return view }
		for subview in view.subviews {
			if let found = surfaceHost(in: subview) { return found }
		}
		return nil
	}
}

@MainActor
@Observable
private final class YieldModel {
	var isYielding: Bool = false
	var showsPane: Bool = false
	var showsCard: Bool = true
	var revision: Int = 0

	@ObservationIgnored
	var yielded: BrowserSurfaceYieldHandler?
}

private struct YieldRoot: View {
	let model: YieldModel
	let tabID: BrowserCore.Tab.ID
	let client: BrowserSurfaceClient

	var body: some View {
		ZStack {
			if model.showsPane {
				BrowserSurface(tabID: tabID, client: client)
					.frame(width: 300, height: 200)
			}
			if model.showsCard {
				BrowserSurface(tabID: tabID, client: client)
					.frame(width: 300, height: 200)
					.environment(\.yieldingBrowserTabs, model.isYielding ? [tabID] : [])
					.environment(\.browserSurfaceYielded, model.isYielding ? model.yielded : nil)
					// A change that renders the card again, as its Peek's state does.
					.opacity(model.revision % 2 == 0 ? 1 : 0.999)
			}
		}
	}
}
