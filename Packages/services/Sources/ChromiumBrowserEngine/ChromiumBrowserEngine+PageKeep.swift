import BrowserCore
import ChromiumEngine

/// What the engine was last told to keep of a page (DEV-1539).
internal struct KeptPage: Equatable {
	internal var isRunning: Bool
	internal var isDrawn: Bool
}

/// DEV-1539: the hidden pages the memory level keeps out of Chromium's freezing and drawn.
extension ChromiumBrowserEngine {
	/// Applies a plan to the pages open now; `setPage(_:for:)` applies it to each later one.
	internal func keepPages(_ plan: PageKeepPlan) {
		guard keepPlan != plan else { return }
		keepPlan = plan
		pages.keys.forEach(applyKeep)
	}

	internal func applyKeep(to id: Tab.ID) {
		guard runtime.supportsKeepingPages, let page = pages[id] else { return }
		let wanted = KeptPage(isRunning: keepPlan.keepsRunning(id), isDrawn: keepPlan.drawn.contains(id))
		guard keptPages[id] ?? .init(isRunning: false, isDrawn: false) != wanted else { return }

		if runtime.keep(page, running: wanted.isRunning, drawn: wanted.isDrawn) { keptPages[id] = wanted }
	}

	/// A page about to come into a host, in a window yet or not.
	internal func willShow(
		_ id: Tab.ID,
		_ page: ChromiumPage
	) {
		guard page.view.window == nil else { return }
		if runtime.isUnloaded(page) { restoringPages.insert(id) }

		// It kept its compositor and frame, so its layers don't change as it comes back: waiting
		// for them to would leave it out of sight.
		if runtime.holdsFrame(page) { drew(id) }
	}

	/// Whether a page shown again after it was unloaded still has nothing of its own to show.
	internal func isRestoring(_ id: Tab.ID) -> Bool {
		guard restoringPages.contains(id), let page = pages[id] else { return false }
		if runtime.isUnloaded(page) { return true }

		// Painted, or finished without painting, as an empty document or a failed load does. An
		// engine that can't tell waits for the load.
		guard runtime.hasPainted(page) != true, page.navigation.isLoading else {
			restoringPages.remove(id)
			return false
		}
		return true
	}
}
