import AppKit
import BrowserCore
import Foundation
import MainFeature

// DEV-1505 round 6 (Max, 15 Dec 2026): "it kinda makes sense to disable transparent pages
// automatically in fullscreen since there is no bg behind". A window in macOS full screen has its
// own OS workspace and nothing behind it, so its pages show opaque, the way a site whose page look
// is Dark or Light does, and transparent again as it leaves. A page in page full screen (the HTML
// Fullscreen API) has no card behind it either. Page PiP is never full screen.

extension AppFeature.State {
	/// The tabs whose pages show opaque because their window is in full screen: the tabs of the
	/// space each such window shows, so switching tabs there needs no restyle, and the tabs its
	/// viewer shows, a Split View's from another space too; and the page in page full screen.
	internal func pagesKeptOpaque(inFullScreen windowIDs: Set<UUID>) -> Set<BrowserCore.Tab.ID> {
		var ids: Set<BrowserCore.Tab.ID> = []
		if let pageFullScreen { ids.insert(pageFullScreen.tabID) }
		guard !windowIDs.isEmpty else { return ids }

		let shown = ([main] + windows.elements).filter { windowIDs.contains($0.id) }
		for window in shown {
			ids.formUnion(window.sidebar.organization.tabs(in: window.sidebar.spaceID).map(\.id))
			if let tab = window.viewer.item.tab { ids.insert(tab.id) }
			for pane in window.viewer.panes {
				if let tab = pane.item.tab { ids.insert(tab.id) }
			}
		}
		return ids
	}
}

extension BrowserWindow {
	/// The browser windows in macOS full screen, from the start of the transition in, so the
	/// page is opaque before the window reaches its own workspace, to the end of the way out.
	internal var fullScreenWindowIDs: Set<UUID> {
		let ordinary = [(store.main.id, window)] + additionalWindows.map { ($0.key, Optional($0.value)) }
		let inFullScreen = ordinary.compactMap { id, window in
			window?.styleMask.contains(.fullScreen) == true ? id : nil
		}
		return enteringFullScreenWindows.union(inFullScreen)
	}

	/// Tells both engines which pages show opaque now; only a change reaches them.
	internal func applyOpaquePages() {
		let ids = store.state.pagesKeptOpaque(inFullScreen: fullScreenWindowIDs)
		guard ids != opaquePageIDs else { return }

		opaquePageIDs = ids
		engine.client.setOpaquePages(ids)
	}
}
