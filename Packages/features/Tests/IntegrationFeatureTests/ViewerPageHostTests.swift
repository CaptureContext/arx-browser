import AppKit
import BrowserCore
import BrowserSurfaceClient
import Foundation
import SwiftUI
import Testing
@testable import ViewerFeature
import ViewerItemFeature
import _ComposableArchitecture
import _TestSupport

/// A page alone in the viewer keeps one host when another space's page takes its place
/// (29 Nov 2026). Each space's pane has its own identity, so on `main` a space change made a new
/// host and took the old one out of the window, page and all, before the new page had drawn: the
/// page card was empty for a few frames. In one host the engine keeps the old page over the new
/// one until the new one has drawn.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct ViewerPageHostTests {
	@Test(arguments: [true, false])
	internal func anotherSpacesPageTakesTheSameHost(keepsHost: Bool) throws {
		let organization = IntegrationFeatureTests().fixture()
		let first = organization.tabs[0]
		let second = try #require(organization.tabs.first { $0.id != first.id })
		let log = SurfaceLog()
		let surface = BrowserSurfaceClient(
			attach: { id, host in log.attached.append((id, ObjectIdentifier(host))) },
			detach: { host in log.detached.append(ObjectIdentifier(host)) }
		)
		let shown = ShownViewer(Self.store(pane: organization.spaces[0].id.rawValue, showing: first))
		let window = Self.host(ViewerSwitch(shown: shown, surface: surface, keepsHost: keepsHost))
		defer { Self.close(window) }
		let firstHost = try #require(log.attached.last { $0.0 == first.id }?.1)

		shown.store = Self.store(pane: organization.spaces[1].id.rawValue, showing: second)
		Self.settle()

		let secondHost = try #require(log.attached.last { $0.0 == second.id }?.1)
		if keepsHost {
			#expect(secondHost == firstHost, "the same host")
			#expect(!log.detached.contains(firstHost), "the host never let its page go")
		} else {
			// With `ARX_PAGE_SWAP_HOLD` off, each space's pane has a host of its own, as on `develop`.
			#expect(secondHost != firstHost, "a host of its own")
			#expect(log.detached.contains(firstHost), "the old host went")
		}
	}

	/// Split, each pane keeps its own host, as before.
	@Test
	internal func splitPanesKeepTheirOwnHosts() throws {
		let organization = IntegrationFeatureTests().fixture()
		let tabs = Array(organization.tabs.prefix(2))
		try #require(tabs.count == 2)
		let log = SurfaceLog()
		let surface = BrowserSurfaceClient(
			attach: { id, host in log.attached.append((id, ObjectIdentifier(host))) },
			detach: { host in log.detached.append(ObjectIdentifier(host)) }
		)
		var state = ViewerFeature.State()
		state.panes = .init(uniqueElements: tabs.map { tab in
			.init(id: UUID(), item: .init(tab: tab, navigation: .init(url: tab.restoration.url), generation: 1))
		})
		state.activePaneID = state.panes[0].id
		state.fractions = [0.5, 0.5]
		let shown = ShownViewer(Store(initialState: state) { ViewerFeature() })
		let window = Self.host(ViewerSwitch(shown: shown, surface: surface, keepsHost: true))
		defer { Self.close(window) }

		let hosts = Set(tabs.compactMap { tab in log.attached.last { $0.0 == tab.id }?.1 })
		#expect(hosts.count == 2)
	}

	private static func store(
		pane: UUID,
		showing tab: BrowserCore.Tab
	) -> StoreOf<ViewerFeature> {
		var state = ViewerFeature.State()
		state.panes = [.init(id: pane, item: .init(tab: tab, navigation: .init(url: tab.restoration.url), generation: 1))]
		state.activePaneID = pane
		return Store(initialState: state) { ViewerFeature() }
	}

	private static func host(_ view: some View) -> NSWindow {
		let size: CGSize = .init(width: 800, height: 600)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			// No title bar: nothing here needs one, and AppKit lays a title bar out as windows close.
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		settle()
		return window
	}

	private static func close(_ window: NSWindow) {
		window.contentView = nil
		window.close()
	}

	private static func settle() {
		for _ in 0..<8 {
			RunLoop.main.run(until: .now.addingTimeInterval(0.025))
		}
	}
}

@MainActor
private final class SurfaceLog {
	var attached: [(BrowserCore.Tab.ID, ObjectIdentifier)] = []
	var detached: [ObjectIdentifier] = []
}

@MainActor
@Observable
private final class ShownViewer {
	var store: StoreOf<ViewerFeature>

	init(_ store: StoreOf<ViewerFeature>) {
		self.store = store
	}
}

/// The viewer as the window shows it, given another space's viewer state when the space changes.
private struct ViewerSwitch: View {
	let shown: ShownViewer
	let surface: BrowserSurfaceClient
	let keepsHost: Bool

	var body: some View {
		ViewerView(store: shown.store, surface: surface)
			.environment(\.browserPageSwapKeepsHost, keepsHost)
	}
}
