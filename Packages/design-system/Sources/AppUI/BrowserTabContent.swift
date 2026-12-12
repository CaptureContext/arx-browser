import BrowserCore
import SwiftUI

// MARK: - Tab content (DEV-1529)

/// Where a tab's Peeks are drawn: inside the tab's own content in the pane that shows it
/// (DEV-1529), so switching tabs or spaces moves them with their tab, with no parking.
///
/// The page area nests as: the page area (the rounded, clipped viewport), its space content, the
/// split view's panes, one tab portal per pane, and the tab content inside it, which is the tab's
/// page, its developer header and its Peeks. A pane draws its tab's Peeks through the window's
/// `BrowserTabPeekSlot`; the window's Peek host fills it, as ViewerFeature doesn't know Peek.
public struct BrowserTabPeekPlacement: Equatable, Sendable {
	/// The pane showing the tab.
	public var paneID: UUID

	/// The tab the pane shows, whose Peeks are drawn.
	public var tabID: BrowserCore.Tab.ID

	/// The headers the pane draws over its page, which a Peek opened as a tab grows under.
	public var headers: BrowserPeekPaneHeaders

	public init(
		paneID: UUID,
		tabID: BrowserCore.Tab.ID,
		headers: BrowserPeekPaneHeaders
	) {
		self.paneID = paneID
		self.tabID = tabID
		self.headers = headers
	}
}

/// What draws a tab's Peeks in its tab content (`BrowserTabPeekPlacement`). A stack, bottom
/// first: one Peek today, a Peek over a Peek with nested Peeks (DEV-1534), and one per pane of a
/// Split View (DEV-1536), each in its own pane's content.
///
/// Compared by `id` alone, so a window rendering again hands its panes the same slot and none of
/// them renders for it.
public struct BrowserTabPeekSlot: Equatable {
	public let id: UUID
	private let content: @MainActor (BrowserTabPeekPlacement) -> AnyView

	public init(
		id: UUID,
		content: @escaping @MainActor (BrowserTabPeekPlacement) -> AnyView
	) {
		self.id = id
		self.content = content
	}

	@MainActor
	public func callAsFunction(_ placement: BrowserTabPeekPlacement) -> AnyView {
		content(placement)
	}

	public static func == (
		lhs: Self,
		rhs: Self
	) -> Bool {
		lhs.id == rhs.id
	}
}

/// The frame of the front Peek's card in its tab content, for the window's click-outside area,
/// which leaves it out (DEV-1529): the card is inside the page area now, under that area.
public struct BrowserTabPeekCardFrameKey: PreferenceKey {
	public static let defaultValue: Anchor<CGRect>? = nil

	public static func reduce(
		value: inout Anchor<CGRect>?,
		nextValue: () -> Anchor<CGRect>?
	) {
		value = value ?? nextValue()
	}
}

extension EnvironmentValues {
	/// The window's tab Peek slot, which each pane draws its tab's Peeks through (DEV-1529).
	@Entry
	public var browserTabPeekSlot: BrowserTabPeekSlot? = nil
}
