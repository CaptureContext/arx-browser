import AppKit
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

	/// The tab's content coming in with its space during a space transition (DEV-1529): it draws
	/// the Peek parked over the tab, which comes back with it, until the window shows the tab.
	public var isArriving: Bool

	public init(
		paneID: UUID,
		tabID: BrowserCore.Tab.ID,
		headers: BrowserPeekPaneHeaders,
		isArriving: Bool = false
	) {
		self.paneID = paneID
		self.tabID = tabID
		self.headers = headers
		self.isArriving = isArriving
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

// MARK: - Layer-hosted content (DEV-1529)

/// SwiftUI content in a layer-backed view of its own, which a space transition moves by its layer
/// with the page it belongs to (DEV-1529), as it moves the pages' own views: no frame changes and
/// nothing renders on a frame. A tab's Peeks are hosted this way.
///
/// The window's environment is handed to the content on each update, as the hosting view doesn't
/// inherit it; preferences don't leave it, so anything measured for the window is measured outside.
public struct BrowserLayerHosted<Content: View>: NSViewRepresentable {
	/// The tab the content belongs to: a space transition moves it with that tab's page.
	private let tabID: BrowserCore.Tab.ID?

	/// Where the content draws a card, in its own space from the top-left, which darkens with
	/// its page area while it moves.
	private let card: CGRect

	/// The part of the card that darkens with its page area while it moves, and its corners.
	private let shade: CGRect?
	private let shadeCornerRadius: CGFloat

	/// Whether the content draws anything now: until it does, it takes no click and doesn't move.
	private let isActive: Bool

	/// Whether it's coming in with a space transition: out of sight until the transition moves it.
	private let isArriving: Bool
	private let content: Content

	public init(
		tabID: BrowserCore.Tab.ID?,
		card: CGRect,
		shade: CGRect? = nil,
		shadeCornerRadius: CGFloat = 0,
		isActive: Bool,
		isArriving: Bool = false,
		@ViewBuilder content: () -> Content
	) {
		self.isArriving = isArriving
		self.tabID = tabID
		self.card = card
		self.shade = shade
		self.shadeCornerRadius = shadeCornerRadius
		self.isActive = isActive
		self.content = content()
	}

	public func makeNSView(context: Context) -> BrowserLayerHostView {
		let view = BrowserLayerHostView()
		update(view, context: context)
		return view
	}

	public func updateNSView(
		_ view: BrowserLayerHostView,
		context: Context
	) {
		update(view, context: context)
	}

	private func update(
		_ view: BrowserLayerHostView,
		context: Context
	) {
		view.tabID = tabID
		view.card = card
		view.shade = shade ?? card
		view.shadeCornerRadius = shadeCornerRadius
		view.isActive = isActive
		view.isArriving = isArriving
		let environment = context.environment
		view.host.rootView = AnyView(content.transformEnvironment(\.self) { $0 = environment })
	}
}

/// The view `BrowserLayerHosted` draws its content in. `views(under:)` lists those in a window
/// for a space transition.
public final class BrowserLayerHostView: NSView {
	fileprivate let host: NSHostingView<AnyView>

	/// The tab the content belongs to.
	public fileprivate(set) var tabID: BrowserCore.Tab.ID?

	/// Where the content draws its card, from the top-left of this view.
	public fileprivate(set) var card: CGRect = .zero

	/// The part of the card that darkens with its page area while it moves, and its corners.
	public fileprivate(set) var shade: CGRect = .zero
	public fileprivate(set) var shadeCornerRadius: CGFloat = 0

	/// Whether the content draws anything now.
	public fileprivate(set) var isActive: Bool = false

	/// Coming in with a space transition: out of sight until the transition shows it where it
	/// stands (`isShownForTransition`), so it never shows at rest over the page leaving.
	public fileprivate(set) var isArriving: Bool = false {
		didSet { updateOpacity() }
	}

	/// Shown by the space transition moving it in.
	public var isShownForTransition: Bool = false {
		didSet { updateOpacity() }
	}

	private func updateOpacity() {
		let opacity: CGFloat = isArriving && !isShownForTransition ? 0 : 1
		if alphaValue != opacity { alphaValue = opacity }
	}

	public init() {
		self.host = .init(rootView: AnyView(EmptyView()))
		super.init(frame: .zero)
		wantsLayer = true
		host.sizingOptions = []
		host.safeAreaRegions = []
		host.frame = bounds
		host.autoresizingMask = [.width, .height]
		addSubview(host)
	}

	/// A host with nothing in it yet, for its tab and card, as a test or an AppKit owner makes it.
	public convenience init(
		tabID: BrowserCore.Tab.ID?,
		card: CGRect,
		shade: CGRect? = nil,
		shadeCornerRadius: CGFloat = 0,
		isActive: Bool,
		isArriving: Bool = false
	) {
		self.init()
		self.isArriving = isArriving
		self.tabID = tabID
		self.card = card
		self.shade = shade ?? card
		self.shadeCornerRadius = shadeCornerRadius
		self.isActive = isActive

		// Set in an initializer, so its observer hasn't run.
		updateOpacity()
	}

	@available(*, unavailable)
	public required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	public override var isFlipped: Bool { true }

	/// Only the card takes a click, while there is one: elsewhere, the click goes to what's under
	/// it, the page, or the window's click-outside area over it.
	public override func hitTest(_ point: NSPoint) -> NSView? {
		guard isActive, !isArriving, let superview else { return nil }
		let local = convert(point, from: superview)
		guard card.contains(local) else { return nil }
		let hit = super.hitTest(point)
		return hit === self ? nil : hit
	}

	/// Every visible layer-hosted view under `root` that draws something for a tab, back to front.
	public static func views(under root: NSView) -> [BrowserLayerHostView] {
		var found: [BrowserLayerHostView] = []
		func visit(_ view: NSView) {
			if let hosted = view as? BrowserLayerHostView {
				if hosted.isActive, hosted.tabID != nil, !hosted.isHiddenOrHasHiddenAncestor, hosted.window != nil {
					found.append(hosted)
				}
				return
			}
			for child in view.subviews { visit(child) }
		}
		visit(root)
		return found
	}
}

// MARK: - Page pictures (DEV-1529)

/// Pictures of a window's pages, as the engine draws them, for a space transition: a Split
/// View's panes coming back to a space show their last pictures until their pages have drawn
/// (Max, 12 Dec 2026: "it's fine to make a snapshot ... better than displaying empty stuff").
public struct BrowserPagePictures: Sendable {
	/// A picture of the tab's page at most this many pixels wide, or nil when there's none.
	public var picture: @MainActor @Sendable (UUID, Int) async -> CGImage?

	public init(picture: @escaping @MainActor @Sendable (UUID, Int) async -> CGImage?) {
		self.picture = picture
	}
}

extension EnvironmentValues {
	/// Set by the app for each browser window (DEV-1529).
	@Entry
	public var browserPagePictures: BrowserPagePictures? = nil
}
