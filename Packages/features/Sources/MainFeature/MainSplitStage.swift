import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import SwiftUI

/// A Split View a swipe or a key is bringing in from another space, as its panes will stand once
/// the window shows it (DEV-1529): each pane's page staged at that pane's page, so it draws live
/// on the way in and its host takes it at the same size, with no resize at the hand-off.
internal struct MainIncomingSplit: Equatable, Sendable {
	/// The most panes a Split View lays out. Today's layouts use two or three; built for four.
	internal static let maximumPanes: Int = 4

	internal var cards: MainSpaceTransitionCardContent.SplitCards

	/// The tab each pane shows, in the group's order.
	internal var tabIDs: [BrowserCore.Tab.ID]

	/// How tall each pane's header over its page is: the pane header, or the developer header
	/// over a local page (`BrowserPeekPaneHeaders`).
	internal var headerHeights: [CGFloat]

	internal init(
		group: SplitGroup,
		headers: BrowserPeekPaneHeaders = .init(showsDeveloperHeaders: false, isSplit: true),
		url: (BrowserCore.Tab.ID) -> URL? = { _ in nil }
	) {
		let tabIDs = Array(group.tabIDs.prefix(Self.maximumPanes))
		self.cards = .init(orientation: group.orientation, fractions: Array(group.fractions.prefix(tabIDs.count)))
		self.tabIDs = tabIDs
		self.headerHeights = tabIDs.map { headers.height(over: url($0)) }
	}

	/// Each pane's page in a page area of `size`, from its top-left: its pane's card, below the
	/// header the pane draws over it, as `ViewerView` lays the panes out.
	internal func pageFrames(in size: CGSize) -> [CGRect] {
		cards.frames(in: size).enumerated().map { index, pane in
			let header: CGFloat = min(headerHeights[safe: index] ?? 0, pane.height)
			return CGRect(x: pane.minX, y: pane.minY + header, width: pane.width, height: pane.height - header)
		}
	}
}

/// The stages of a Split View coming in, one per pane, laid out over the page card in AppKit
/// (DEV-1529): nothing about them renders SwiftUI again, so a swipe that starts never loses a
/// frame to layout. Out of sight and transparent unless a space transition shows them.
internal final class MainSplitStageView: NSView {
	private let stages: [NSView]

	/// The Split View whose panes' pages are staged, if any.
	internal var split: MainIncomingSplit? {
		didSet {
			guard split != oldValue else { return }
			layoutStages()
		}
	}

	internal init(stages: [NSView]) {
		self.stages = stages
		super.init(frame: .zero)
		for stage in stages { addSubview(stage) }
		setAccessibilityElement(false)
		setAccessibilityHidden(true)
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override var isFlipped: Bool { true }

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

	internal override func layout() {
		super.layout()
		layoutStages()
	}

	/// Each pane's stage at its pane's page; the stages it doesn't use at none.
	internal func layoutStages() {
		let frames = split?.pageFrames(in: bounds.size) ?? []
		for (index, stage) in stages.enumerated() {
			let frame = frames[safe: index] ?? .zero
			if stage.frame != frame { stage.frame = frame }
		}
	}

	/// Each pane's stage, in the group's order.
	internal var paneStages: [NSView] { stages }
}

/// Over the page card, beside the one-page stage (`MainPageStage`): the stages of a Split View's
/// panes coming in (DEV-1529).
internal struct MainSplitStage: NSViewRepresentable {
	internal let staging: MainPageStaging

	internal func makeNSView(context: Context) -> MainSplitStageView {
		let view = MainSplitStageView(stages: staging.paneControllers.map { $0.makeView() })
		staging.splitStage = view
		return view
	}

	internal func updateNSView(
		_ view: MainSplitStageView,
		context: Context
	) {
		if staging.splitStage !== view { staging.splitStage = view }
	}
}

extension Array {
	fileprivate subscript(safe index: Int) -> Element? {
		indices.contains(index) ? self[index] : nil
	}
}
