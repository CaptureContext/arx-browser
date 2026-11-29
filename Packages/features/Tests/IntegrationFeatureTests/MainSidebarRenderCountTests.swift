#if DEBUG
// Sidebar bodies are counted only in Debug builds.
import AppKit
@testable import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
@testable import MainFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-937: in the window as it's built, the active tab's navigation re-renders neither the
/// pager nor any space's sidebar, and a tab change in one space re-renders no other space.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized, .enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views"))
internal struct MainSidebarRenderCountTests {
	@Test
	internal func theActiveTabsNavigationRendersNoSidebar() {
		let window = HostedMainWindow()
		defer { window.close() }

		let tab = window.activeTab
		let url = tab.restoration.url
		let title = tab.restoration.title
		let events: [BrowserNavigation] = [
			.init(url: url, title: title, isLoading: true, canGoBack: true),
			.init(url: url, title: title, isLoading: true, canGoBack: true, canGoForward: true),
			.init(url: url, title: title, isLoading: false, canGoBack: true, canGoForward: true),
		]
		for navigation in events {
			let rendered = window.recording { $0.send(.viewer(.item(.event(.navigation(tab.id, 1, navigation))))) }
			#expect(rendered[.pager] == nil, "\(rendered)")
			#expect(!rendered.keys.contains { if case .sidebar = $0 { true } else { false } }, "\(rendered)")
		}
		#expect(window.store.viewer.item.navigation == events.last)
	}

	@Test
	internal func aTabChangeInOneSpaceRendersNoOtherSpace() {
		let window = HostedMainWindow()
		defer { window.close() }

		let tab = window.tab(5, inSpace: 0)
		let rendered = window.recording { $0.send(.sidebar(.ui(.sidebar(.rename(.tab(tab.rawValue), "Renamed"))))) }
		#expect(rendered[.sidebar(HostedMainWindow.names[0])] != nil, "\(rendered)")
		#expect(rendered[.sidebar(HostedMainWindow.names[1])] == nil, "\(rendered)")
		#expect(rendered[.sidebar(HostedMainWindow.names[2])] == nil, "\(rendered)")
	}

	/// DEV-1407: a drag in the space's appearance panel previews on the window's chrome for every
	/// pointer event. The chrome's background takes each one, and neither the pager, a space's
	/// sidebar nor a row is evaluated for it. As the window's own state, the preview re-evaluated
	/// the pager and every mounted sidebar per event.
	@Test
	internal func anAppearancePanelDragRendersTheChromeAndNoSidebar() {
		let window = HostedMainWindow()
		defer { window.close() }

		let space = window.store.sidebar.spaceID
		let events: Int = 60
		var chrome: Int = 0
		var sidebars: [SidebarRenderTrace.Subject: Int] = [:]
		var rows: Int = 0
		var nanoseconds: UInt64 = 0
		for event in 0..<events {
			let rendered = window.recordingAll {
				window.preview.show(.init(
					spaceID: space,
					override: .init(tintHue: Double(event) * 3, tintIntensity: 0.6)
				))
			}
			chrome += rendered.chrome
			sidebars.merge(rendered.views, uniquingKeysWith: +)
			rows += rendered.rows
			nanoseconds += rendered.nanoseconds
		}
		let milliseconds = Double(nanoseconds) / 1_000_000 / Double(events)
		print("DEV-1407 appearance preview x\(events): chrome \(chrome), views \(sidebars), rows \(rows), \(milliseconds) ms of main thread per event for the change and its layout")

		#expect(chrome >= events, "Each preview reaches the chrome's background")
		#expect(sidebars[.pager] == nil, "\(sidebars)")
		#expect(!sidebars.keys.contains { if case .sidebar = $0 { true } else { false } }, "\(sidebars)")
		#expect(rows == 0)

		// The drag's end shows the saved appearance again.
		let ended = window.recordingAll { window.preview.show(nil) }
		#expect(ended.chrome >= 1)
		#expect(ended.views.isEmpty, "\(ended.views)")
	}
}

extension MainSidebarRenderCountTests {
	/// DEV-1423: the same for a drag in the Create a Space page's theme panel, and for the theme
	/// chosen there: the chrome's background takes each, and no pager, sidebar or row does.
	@Test
	internal func aCreateASpaceThemeDragRendersTheChromeAndNoSidebar() {
		let window = HostedMainWindow()
		defer { window.close() }

		let profile = window.store.sidebar.organization.profiles[0].id
		let opened = window.recordingAll {
			window.store.send(.spaceCreation(.ui(.draftChanged(profileID: profile, appearance: nil))))
		}
		#expect(opened.views.isEmpty, "\(opened.views)")

		let events: Int = 60
		var chrome: Int = 0
		var sidebars: [SidebarRenderTrace.Subject: Int] = [:]
		var rows: Int = 0
		for event in 0..<events {
			let rendered = window.recordingAll {
				window.preview.showDraft(.init(tintHue: Double(event) * 3, tintIntensity: 0.6))
			}
			chrome += rendered.chrome
			sidebars.merge(rendered.views, uniquingKeysWith: +)
			rows += rendered.rows
		}
		#expect(chrome >= events, "Each preview reaches the chrome's background")
		#expect(sidebars[.pager] == nil, "\(sidebars)")
		#expect(!sidebars.keys.contains { if case .sidebar = $0 { true } else { false } }, "\(sidebars)")
		#expect(rows == 0)

		// The drag's end, with its choice, and then Cancel.
		let chosen = window.recordingAll {
			window.preview.showDraft(nil)
			window.store.send(.spaceCreation(.ui(.draftChanged(
				profileID: profile,
				appearance: .init(theme: .dark, tintHue: 200, tintIntensity: 0.7)
			))))
		}
		#expect(chosen.chrome >= 1)
		#expect(chosen.views[.pager] == nil, "\(chosen.views)")
		let cancelled = window.recordingAll { window.store.send(.spaceCreation(.ui(.dismissed))) }
		#expect(cancelled.chrome >= 1)
		#expect(cancelled.views[.pager] == nil, "\(cancelled.views)")
	}
}

@MainActor
private final class HostedMainWindow {
	static let names: [String] = ["Work", "Home", "Read"]
	static let size: CGSize = .init(width: 1_000, height: 700)
	private static let tabsPerSpace: Int = 30

	let store: StoreOf<MainFeature>

	/// The appearance panel's preview, set as a drag in the panel sets it.
	let preview: SpaceAppearancePreviewModel = .init()
	private let window: NSWindow
	private let host: NSHostingView<AnyView>

	init() {
		let profile = Profile.ID(rawValue: UUID(1))
		var tabs: [BrowserCore.Tab] = []
		let spaces: [Space] = Self.names.indices.map { space in
			let ids: [BrowserCore.Tab.ID] = (0..<Self.tabsPerSpace).map { index in
				let id = Self.tabID(index, inSpace: space)
				let url = URL(string: "https://example.com/\(space)/\(index)")!
				tabs.append(.init(id: id, profileID: profile, restoration: .init(title: "Tab \(index)", url: url)))
				return id
			}
			return Space(
				id: .init(rawValue: UUID(100 + space)),
				profileID: profile,
				name: Self.names[space],
				unpinnedTabs: ids,
				selectedTabID: ids[0]
			)
		}
		let organization = BrowserOrganization(
			profiles: [.init(id: profile, name: "Default")],
			spaces: spaces,
			tabs: tabs
		)

		// The middle space, so the spaces either side are mounted too.
		var state = MainFeature.State(organization: organization, spaceID: spaces[1].id)
		let active = organization.tabs[id: Self.tabID(0, inSpace: 1)]
		state.viewer.item = .init(tab: active, navigation: .init(url: active?.restoration.url), generation: 1)
		self.store = Store(initialState: state) { MainFeature() } withDependencies: {
			$0.continuousClock = TestClock()
		}

		self.host = NSHostingView(rootView: AnyView(EmptyView()))
		host.frame = CGRect(origin: .zero, size: Self.size)

		// Never shown: the window only gives the hosting view somewhere to lay out.
		self.window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: Self.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		host.rootView = AnyView(
			MainView(
				store: store,
				surface: .init(attach: { _, _ in }, detach: { _ in }),
				appearancePreview: preview,
				downloadsPanel: { EmptyView() },
				mediaPanel: { EmptyView() }
			)
		)
		settleUntilQuiet()
	}

	var activeTab: BrowserCore.Tab {
		store.viewer.item.tab!
	}

	func tab(
		_ index: Int,
		inSpace space: Int
	) -> BrowserCore.Tab.ID {
		Self.tabID(index, inSpace: space)
	}

	func recording(_ change: (StoreOf<MainFeature>) -> Void) -> [SidebarRenderTrace.Subject: Int] {
		SidebarRenderTrace.startRecording()
		defer { SidebarRenderTrace.stopRecording() }
		change(store)
		settle()
		return SidebarRenderTrace.views ?? [:]
	}

	/// The chrome's background, the views above the rows and the rows that `change` evaluated, and
	/// the main thread's own time for the change and the layout pass that follows it. The time
	/// leaves out the settling after, which runs the run loop whatever the change cost.
	func recordingAll(
		_ change: () -> Void
	) -> (chrome: Int, views: [SidebarRenderTrace.Subject: Int], rows: Int, nanoseconds: UInt64) {
		SidebarRenderTrace.startRecording()
		defer { SidebarRenderTrace.stopRecording() }
		var nanoseconds: UInt64 = 0
		let traced = RenderTrace.recording {
			let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
			change()
			host.layoutSubtreeIfNeeded()
			nanoseconds = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
			settle()
		}
		return (
			traced["BrowserChromeBackground.body", default: 0],
			SidebarRenderTrace.views ?? [:],
			SidebarRenderTrace.counts?.values.reduce(0, +) ?? 0,
			nanoseconds
		)
	}

	func close() {
		window.close()
	}

	private static func tabID(
		_ index: Int,
		inSpace space: Int
	) -> BrowserCore.Tab.ID {
		.init(rawValue: UUID(1_000 + space * 100 + index))
	}

	/// Lets the window finish its first layout and the effects its store starts, so none of it
	/// lands in a test's counts on a loaded machine.
	private func settleUntilQuiet() {
		for _ in 0..<10 {
			SidebarRenderTrace.startRecording()
			settle()
			let rendered = SidebarRenderTrace.views ?? [:]
			SidebarRenderTrace.stopRecording()
			if rendered.isEmpty { return }
		}
	}

	private func settle() {
		for _ in 0..<4 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}
#endif
