import AppKit
import AppUI
import BrowserCore
import SwiftUI

/// The tab content of the space coming in during a space transition, over each of its panes
/// (DEV-1529): what of a tab is drawn by SwiftUI rather than by its page, its Peek parked over it.
/// Each is drawn in a layer of its own (`BrowserLayerHosted`), out of sight until the transition
/// moves it in with its page from where the page area coming in stands, and goes as the window
/// shows the space, when the tab's own content in its pane takes over.
///
/// It reads the arrival only, which changes once a transition, never a frame.
internal struct MainIncomingTabContent: View {
	internal let showsDeveloperHeaders: Bool

	@Environment(\.browserPageAreaMotion)
	private var pageAreaMotion

	@Environment(\.browserTabPeekSlot)
	private var tabPeekSlot

	internal var body: some View {
		GeometryReader { geometry in
			ZStack(alignment: .topLeading) {
				if let tabPeekSlot, let pageAreaMotion, let arrival = pageAreaMotion.arrival {
					ForEach(Self.panes(of: arrival, card: pageAreaMotion.cardFrame), id: \.tabID) { pane in
						let frame = Self.local(pane.frame, card: pageAreaMotion.cardFrame)
						tabPeekSlot(.init(
							paneID: pane.tabID,
							tabID: .init(rawValue: pane.tabID),
							headers: .init(showsDeveloperHeaders: showsDeveloperHeaders, isSplit: !arrival.panes.isEmpty),
							isArriving: true
						))
						.frame(width: frame.width, height: frame.height)
						.offset(x: frame.minX, y: frame.minY)
					}
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	/// A pane's frame here, over the viewer, which is the page card: from the card's own top-left,
	/// both measured from the window content's top-left, rather than from SwiftUI's global origin,
	/// which put the Peek coming in some 15 points above where its pane then put it (12 Dec 2026,
	/// Max's recording rec-1933, f48 against f53).
	internal static func local(
		_ frame: CGRect,
		card: CGRect?
	) -> CGRect {
		guard let card else { return frame }
		return frame.offsetBy(dx: -card.minX, dy: -card.minY)
	}

	/// Each pane coming in, from the window content's top-left: a Split View's, or the page card
	/// for a page alone.
	internal static func panes(
		of arrival: BrowserPageAreaArrival,
		card: CGRect?
	) -> [BrowserPageAreaArrival.Pane] {
		if !arrival.panes.isEmpty { return arrival.panes }
		guard let tabID = arrival.tabID, let card else { return [] }
		return [.init(tabID: tabID, frame: card)]
	}
}
