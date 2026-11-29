#if DEBUG
import AppKit
import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `sidebar-reveal` phase, run only when the runner sets
/// `ARX_SIDEBAR_REVEAL_SMOKE`: the sidebar changes merged on 24 November, reported on the
/// overnight ticket (DEV-1355).
///
/// 1. "Duplicate makes a copy below the tab without switching to it": ⌘D once, then Duplicate
///    from the tab's own action until the space has 40 copies of the fixture tab; the selection
///    and the page shown stay on the original each time.
/// 2. "A tab chosen on purpose scrolls into view": ⌘9 selects the last tab, far below, and the
///    list scrolls down to it; Select Tab (the action behind ⌘1–8 and Next Tab) on the original
///    scrolls back up. Neither leaves Show Selected Tab showing.
/// 3. "A round button scrolls back to the selected tab": with the original selected, the list is
///    scrolled to its end, and Show Selected Tab shows in the top half of the list; a click on it
///    scrolls back. With the last tab selected and the list scrolled to its start, it shows in
///    the bottom half, and a click scrolls back down.
///
/// The list is the sidebar's own scroll view, found under the sidebar by hit testing. Its offset
/// is read from its clip view, and the scrolling in step 3 sets that clip view as a scroll would.
/// Every tab the phase opened is closed at the end.
@MainActor
internal enum SidebarRevealSmoke {
	internal static let page: String = "sidebar-reveal.html"
	private static let title: String = "Arx sidebar reveal"
	private static let marker: String = "ARX_SIDEBAR_REVEAL_SMOKE"
	private static let copies: Int = 40

	/// How far the list must have moved to count as a scroll to another part of it: several rows.
	private static let travel: CGFloat = 200

	internal static func run(
		store: StoreOf<AppFeature>,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let before = Set(store.main.sidebar.organization.tabs.ids)
		let original = try await OvernightHandCheck.openTab(
			OvernightHandCheck.fixture(page, baseURL: baseURL),
			title: title,
			store: store
		)
		defer {
			for tab in store.main.sidebar.organization.tabs.ids where !before.contains(tab) {
				store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
			}
		}
		try await OvernightHandCheck.makeKey(window)

		// 1. Duplicate leaves the selection and the page where they were.
		try HandCheckSmoke.press(.duplicateTab, store: store, window: window)
		try await keepsSelection(original, count: 1, before: before, store: store)
		for count in 2...copies {
			store.send(.main(.ui(.duplicateTab(original))))
			try await keepsSelection(original, count: count, before: before, store: store)
		}
		print("\(marker) duplicates kept the selection")

		let list = try sidebarList(in: window)
		try await HandCheckSmoke.wait("the list is taller than its view", context: { describe(list) }) {
			maximumOffset(list) > 4 * travel
		}

		// 2. ⌘9 scrolls the last tab into view; Select Tab scrolls the original back.
		let top = offset(list)
		try HandCheckSmoke.press(.lastTab, store: store, window: window)
		try await HandCheckSmoke.wait("⌘9 selects another tab") { store.main.sidebar.selectedTab?.id != original }
		try await HandCheckSmoke.wait("the list scrolls down to the last tab", context: { describe(list) }) {
			offset(list) > top + travel && buttonCenter(in: window) == nil
		}
		let last = try require(store.main.sidebar.selectedTab?.id)
		print("\(marker) last tab revealed")

		let bottom = offset(list)
		store.send(.main(.ui(.selectTab(original))))
		try await HandCheckSmoke.wait("the list scrolls back up to the original", context: { describe(list) }) {
			store.main.sidebar.selectedTab?.id == original
			&& offset(list) < bottom - travel
			&& buttonCenter(in: window) == nil
		}
		print("\(marker) selected tab revealed")

		// 3. Scrolled past the selected tab: Show Selected Tab at that edge, and a click scrolls back.
		try await pressButton(.above, list: list, window: window)
		print("\(marker) button above scrolled back")

		store.send(.main(.ui(.selectTab(last))))
		try await HandCheckSmoke.wait("the last tab is selected and in view", context: { describe(list) }) {
			store.main.sidebar.selectedTab?.id == last && buttonCenter(in: window) == nil
		}
		try await pressButton(.below, list: list, window: window)
		print("\(marker) button below scrolled back")

		store.send(.main(.ui(.selectTab(original))))
		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	private enum Edge: String {
		case above
		case below
	}

	/// Scrolls the list away from the selected tab, past `edge`, then checks the button shows at
	/// that edge and a click on it brings the tab back into view.
	private static func pressButton(
		_ edge: Edge,
		list: NSScrollView,
		window: NSWindow
	) async throws {
		let start = offset(list)
		scroll(list, to: edge == .above ? maximumOffset(list) : 0)
		let away = offset(list)
		guard abs(away - start) > travel else {
			throw HandCheckSmoke.Failure("scrolling the list didn't move it: \(describe(list))")
		}

		var center: NSPoint?
		try await HandCheckSmoke.wait("Show Selected Tab shows \(edge.rawValue)", context: { describe(list) }) {
			center = buttonCenter(in: window)
			return center != nil
		}
		guard let center else { return }
		let frame = list.convert(list.bounds, to: nil)
		let isUpper = center.y > frame.midY
		guard isUpper == (edge == .above), frame.insetBy(dx: -1, dy: -1).contains(center) else {
			throw HandCheckSmoke.Failure("Show Selected Tab is at \(center) in a list at \(frame), not \(edge.rawValue)")
		}
		print("\(marker) button \(edge.rawValue) at x=\(Int(center.x - frame.minX)) of \(Int(frame.width))")

		try HandCheckSmoke.click(at: center, in: window)
		try await HandCheckSmoke.wait("Show Selected Tab scrolls back", context: { describe(list) }) {
			abs(offset(list) - away) > travel && buttonCenter(in: window) == nil
		}
	}

	private static func keepsSelection(
		_ original: BrowserCore.Tab.ID,
		count: Int,
		before: Set<BrowserCore.Tab.ID>,
		store: StoreOf<AppFeature>
	) async throws {
		try await HandCheckSmoke.wait("copy \(count) is made", context: {
			"selected=\(store.main.sidebar.selectedTab?.id.rawValue.uuidString ?? "nil")"
		}) {
			store.main.sidebar.organization.tabs.ids.filter { !before.contains($0) }.count == count + 1
		}
		guard
			store.main.sidebar.selectedTab?.id == original,
			store.main.viewer.item.tab?.id == original
		else { throw HandCheckSmoke.Failure("Duplicate \(count) switched away from the tab it copied") }
	}

	/// Show Selected Tab's middle, while it shows.
	private static func buttonCenter(in window: NSWindow) -> NSPoint? {
		OvernightHandCheck.accessibilityCenter(named: String.localized(.appUI.sidebar.showSelectedTab), in: window)
	}

	/// The scroll view under the middle of the sidebar that scrolls vertically.
	private static func sidebarList(in window: NSWindow) throws -> NSScrollView {
		guard let content = window.contentView else { throw HandCheckSmoke.Failure("the window has no content") }

		let point = content.convert(NSPoint(x: 60, y: content.bounds.midY), to: nil)
		var view = HandCheckSmoke.hit(at: point, in: window)
		while let current = view {
			if let scroll = current as? NSScrollView, maximumOffset(scroll) > 0 { return scroll }
			view = current.superview
		}
		throw HandCheckSmoke.Failure(
			"no scrolling list under the sidebar: hit \(HandCheckSmoke.hit(at: point, in: window).map { String(describing: type(of: $0)) } ?? "nil")"
		)
	}

	/// How far the list is scrolled from its top.
	private static func offset(_ list: NSScrollView) -> CGFloat {
		let clip = list.contentView
		guard let document = list.documentView else { return 0 }
		return document.isFlipped ? clip.bounds.minY : document.frame.height - clip.bounds.maxY
	}

	private static func maximumOffset(_ list: NSScrollView) -> CGFloat {
		guard let document = list.documentView else { return 0 }
		return max(0, document.frame.height - list.contentView.bounds.height)
	}

	private static func scroll(
		_ list: NSScrollView,
		to offset: CGFloat
	) {
		let clip = list.contentView
		guard let document = list.documentView else { return }
		let y = document.isFlipped ? offset : document.frame.height - clip.bounds.height - offset
		clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
		list.reflectScrolledClipView(clip)
	}

	private static func describe(_ list: NSScrollView) -> String {
		"offset=\(Int(offset(list))) max=\(Int(maximumOffset(list))) document=\(list.documentView?.frame.size ?? .zero)"
	}

	private static func require<Value>(_ value: Value?) throws -> Value {
		guard let value else { throw HandCheckSmoke.Failure("the last tab has no id") }
		return value
	}
}
#endif
