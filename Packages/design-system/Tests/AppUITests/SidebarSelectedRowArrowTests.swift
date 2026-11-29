import AppKit
@testable import AppUI
import SwiftUI
import Testing

/// The arrow that scrolls back to the selected tab shows only while that tab's row is out of
/// view (DEV-1413). A real sidebar is hosted offscreen with a tracker the test can read, so each
/// case compares the arrow with where the row was laid out in the scroll view AppKit made for
/// the list: under the header, above the footer, under it, and after a change that moves no
/// scroll position.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct SidebarSelectedRowArrowTests {
	/// The report: every row is in view, the selected one last, a little above the footer.
	@Test(arguments: [1, 6, 9])
	internal func aListThatFitsShowsNoArrow(tabs: Int) throws {
		let sidebar = HostedSidebar(tabs: tabs, selected: tabs - 1)
		defer { sidebar.close() }

		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)
	}

	/// The footer takes its height from the page's bottom, and the media stack makes it taller.
	@Test(arguments: [44, 112] as [CGFloat])
	internal func theRowJustAboveTheFooterShowsNoArrowAndUnderItTheArrowDown(footer: CGFloat) throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 30, footer: footer)
		defer { sidebar.close() }

		// Its bottom on the footer's top edge, then its middle just past that edge.
		try sidebar.scroll(selectedRowBottomTo: sidebar.listBottom)
		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)

		try sidebar.scroll(selectedRowBottomTo: sidebar.listBottom + HostedSidebar.pitch / 2 + 4)
		#expect(sidebar.arrow == .below)

		try sidebar.scroll(selectedRowBottomTo: sidebar.listBottom + 400)
		#expect(sidebar.arrow == .below)
	}

	@Test
	internal func theRowJustBelowTheHeaderShowsNoArrowAndUnderItTheArrowUp() throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 30)
		defer { sidebar.close() }

		try sidebar.scroll(selectedRowTopTo: sidebar.listTop)
		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)

		try sidebar.scroll(selectedRowTopTo: sidebar.listTop - HostedSidebar.pitch / 2 - 4)
		#expect(sidebar.arrow == .above)

		try sidebar.scroll(selectedRowTopTo: sidebar.listTop - 400)
		#expect(sidebar.arrow == .above)
	}

	/// Selecting a row that is in view moves nothing, so no scroll says the arrow is out of date.
	@Test
	internal func selectingARowInViewTakesTheArrowAway() throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 50)
		defer { sidebar.close() }
		#expect(sidebar.arrow == .below)

		sidebar.select(2)
		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)
	}

	/// The tab under the footer is selected from elsewhere, as the tab switcher does, and the
	/// list stays where it is.
	@Test
	internal func selectingARowOutOfViewBringsTheArrow() throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 2)
		defer { sidebar.close() }
		#expect(sidebar.arrow == nil)

		sidebar.select(50)
		#expect(sidebar.arrow == .below)
	}

	/// Closing the tabs above the selected one brings it into view without a scroll of the
	/// list's own: the rows move up under a list that already rests at its top.
	@Test
	internal func closingTheTabsAboveTakesTheArrowAway() throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 50)
		defer { sidebar.close() }
		#expect(sidebar.arrow == .below)

		sidebar.closeTabs(0..<46)
		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)
	}

	/// At the list's end with the selected tab last, closing tabs above it shortens the list and
	/// carries the row up with it.
	@Test
	internal func closingTabsAtTheListsEndShowsNoArrow() throws {
		let sidebar = HostedSidebar(tabs: 60, selected: 59)
		defer { sidebar.close() }
		try sidebar.scroll(selectedRowBottomTo: sidebar.listBottom - 12)
		#expect(sidebar.arrow == nil)

		sidebar.closeTabs(40..<59)
		#expect(try sidebar.selectedRowIsInView())
		#expect(sidebar.arrow == nil)
	}
}

/// A sidebar of open tabs alone, in a window far off every screen.
@MainActor
private final class HostedSidebar {
	internal static let size: CGSize = .init(width: 260, height: 640)
	internal static let pitch: CGFloat = BrowserMetrics.Row.height + BrowserMetrics.Row.spacing

	private let model: Model
	private let tracker: SidebarSelectedRowTracker
	private let footer: CGFloat
	private let window: NSWindow
	private let host: NSHostingView<Root>

	internal init(
		tabs: Int,
		selected: Int,
		footer: CGFloat = 44
	) {
		let model = Model(tabs: Array(0..<tabs), selected: selected)
		let tracker = SidebarSelectedRowTracker()
		let host = NSHostingView(rootView: Root(model: model, tracker: tracker, footer: footer))
		host.safeAreaRegions = []
		host.frame = .init(origin: .zero, size: Self.size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: Self.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		window.orderFrontRegardless()
		self.model = model
		self.tracker = tracker
		self.footer = footer
		self.window = window
		self.host = host
		settle()
	}

	internal func close() {
		window.close()
	}

	/// The list's top and bottom edges, in points down from the window's top: the header's
	/// bottom, which the scroll view reports as its top inset, and the footer's top.
	internal var listTop: CGFloat { scrollView?.contentView.contentInsets.top ?? 0 }

	internal var listBottom: CGFloat { Self.size.height - footer }

	/// The edge the arrow is shown at, or nil while there is none.
	internal var arrow: SidebarSelectedRowSide? {
		tracker.placement.side == .visible ? nil : tracker.placement.side
	}

	/// Whether the selected row's middle lies between the header and the footer, from the frame
	/// the row was laid out at and the scroll view's own bounds.
	internal func selectedRowIsInView() throws -> Bool {
		let row = try #require(selectedRow)
		let middle: CGFloat = (row.lowerBound + row.upperBound) / 2
		return middle >= listTop && middle <= listBottom
	}

	internal func select(_ tab: Int) {
		model.selected = tab
		settle()
	}

	internal func closeTabs(_ range: Range<Int>) {
		model.tabs.removeAll { range.contains($0) }
		settle()
	}

	/// Scrolls until the selected row's top is `y` points below the window's top.
	internal func scroll(selectedRowTopTo y: CGFloat) throws {
		try scroll { $0.lowerBound - y }
	}

	internal func scroll(selectedRowBottomTo y: CGFloat) throws {
		try scroll { $0.upperBound - y }
	}

	/// A row the lazy stack hasn't built has no frame, or its last one: the scroll goes toward
	/// where the list's metrics put it, then by what is left once it is built and measured.
	private func scroll(by distance: (ClosedRange<CGFloat>) -> CGFloat) throws {
		let scrollView = try #require(scrollView)
		let clip = scrollView.contentView
		if selectedRow == nil {
			let index: Int = try #require(model.tabs.firstIndex(of: model.selected))
			let rough: CGFloat = CGFloat(index + 2) * Self.pitch - clip.contentInsets.top - 100
			clip.scroll(to: .init(x: clip.bounds.origin.x, y: rough))
			scrollView.reflectScrolledClipView(clip)
			settle()
		}
		for _ in 0..<4 {
			let row = try #require(selectedRow)
			let delta: CGFloat = distance(row)
			guard abs(delta) > 0.5 else { return }
			clip.scroll(to: .init(x: clip.bounds.origin.x, y: clip.bounds.origin.y + delta))
			scrollView.reflectScrolledClipView(clip)
			settle()
		}
	}

	/// The selected row's top and bottom, in points down from the window's top: its frame in the
	/// list's content, moved by how far the scroll view has scrolled.
	private var selectedRow: ClosedRange<CGFloat>? {
		guard
			let frame = tracker.frame,
			frame.id == .tab(Root.id(model.selected)),
			let clip = scrollView?.contentView
		else { return nil }
		return (frame.frame.minY - clip.bounds.minY) ... (frame.frame.maxY - clip.bounds.minY)
	}

	private var scrollView: NSScrollView? {
		func scrollViews(in view: NSView) -> [NSScrollView] {
			if let scrollView = view as? NSScrollView { return [scrollView] }
			return view.subviews.flatMap(scrollViews(in:))
		}
		return scrollViews(in: host).max { $0.frame.height < $1.frame.height }
	}

	private func settle() {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			host.displayIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
	}

	@MainActor
	@Observable
	internal final class Model {
		internal var tabs: [Int]
		internal var selected: Int

		internal init(
			tabs: [Int],
			selected: Int
		) {
			self.tabs = tabs
			self.selected = selected
		}
	}

	internal struct Root: View {
		internal let model: Model
		internal let tracker: SidebarSelectedRowTracker
		internal let footer: CGFloat

		internal var body: some View {
			BrowserSidebar(
				spaceName: "Space",
				savedItems: [],
				unpinnedTabs: model.tabs.map { tab in
					SidebarItem(
						id: .tab(Self.id(tab)),
						title: "Tab \(tab)",
						isPinned: false
					)
				},
				selectedID: .tab(Self.id(model.selected)),
				pinnedHeight: 96,
				showsPinnedHint: false,
				onAction: { _ in }
			)
			.environment(\.sidebarTabHoverChanged) { _ in }
			.environment(\.sidebarTabDragChanged) { _ in }
			.environment(\.sidebarHoverPreviews, .init(tabs: { _ in [:] }))
			.environment(\.sidebarSelectedRowTracker, tracker)

			// As the pager does: the footer floats over the page's bottom, and the page ends at
			// the footer's top.
			.modifier(SidebarFooterInset(inset: footer))
			.frame(width: HostedSidebar.size.width, height: HostedSidebar.size.height)
		}

		internal static func id(_ tab: Int) -> UUID {
			UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", tab)) ?? UUID()
		}
	}
}
