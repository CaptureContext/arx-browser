import AppKit
import BrowserCore
import BrowserSurfaceClient
import ChromiumEngine

/// The page a host showed until another page took it, kept on top in the same host until the
/// new page has drawn (29 Nov 2026).
///
/// A page that comes into a window has nothing to draw until its new compositor's first frame
/// (`BrowserPageFrames`), 30 to 90 ms after it's attached and longer for a page hidden a while.
/// Taking the old page out at once, as a space change or ⌃Tab did, showed the empty page card
/// for those frames: the page's content disappeared and came back.
@MainActor
internal final class LeavingPage {
	internal let id: Tab.ID
	internal let view: BrowserLeavingPage

	/// The page that took the host, which this one waits for.
	internal var incoming: Tab.ID

	/// When it started waiting for `incoming`, which a page pressed in a row moves on.
	internal var since: ContinuousClock.Instant

	/// When it was first kept: however many pages follow, it's let go by `longestHold` after.
	internal let started: ContinuousClock.Instant
	internal var watch: Task<Void, Never>?

	internal init(
		id: Tab.ID,
		view: BrowserLeavingPage,
		incoming: Tab.ID
	) {
		self.id = id
		self.view = view
		self.incoming = incoming
		self.since = .now
		self.started = .now
		self.watch = nil
	}
}

extension ChromiumBrowserEngine {
	/// How long a page seen drawing waits before it counts as drawn: two frames at 120 Hz, as its
	/// first frame may be only its background.
	internal static let frameSettle: Duration = .milliseconds(17)

	/// A page that has been in its window this long and drew there counts as drawn when first
	/// asked, as a page shown for a while or pressed before its click is.
	internal static let settledInWindow: Duration = .milliseconds(100)

	/// How long a host keeps its old page for a new page that hasn't drawn.
	internal static let longestHold: Duration = .milliseconds(400)

	/// How long it waits for the new page to arrive in the host at all, as when it's still being
	/// made, before it lets the old one go.
	internal static let arrivalWait: Duration = .milliseconds(32)

	/// Whether the page has drawn since it last came into a window, so showing it shows its
	/// content. A page that stayed in one has; a page out of every window hasn't.
	internal func hasFrame(_ id: Tab.ID) -> Bool {
		guard let page = pages[id], page.view.window != nil else { return false }
		guard let baseline = frameBaselines[id] else { return true }

		let now: ContinuousClock.Instant = .now
		if let seen = framesSeen[id] {
			guard now - seen >= Self.frameSettle else { return false }
			drew(id)
			return true
		}
		guard !frameSignature(page.view).isSubset(of: baseline) else { return false }
		InteractionSignposts.incomingFrame()
		if let entered = windowEntries[id], now - entered >= Self.settledInWindow {
			drew(id)
			return true
		}
		framesSeen[id] = now
		return false
	}

	internal func drew(_ id: Tab.ID) {
		frameBaselines[id] = nil
		framesSeen[id] = nil
		windowEntries[id] = nil
	}

	/// A page about to come into a window from outside one: what it drew as it left is stale.
	internal func willEnterWindow(
		_ id: Tab.ID,
		_ page: ChromiumPage
	) {
		guard page.view.window == nil, !runtime.holdsFrame(page) else { return }
		if frameBaselines[id] == nil { frameBaselines[id] = frameSignature(page.view) }
		framesSeen[id] = nil
		windowEntries[id] = .now
	}

	/// A page leaving its window keeps its layers, which draw nothing once it's back.
	internal func didLeaveWindow(
		_ id: Tab.ID,
		_ page: ChromiumPage
	) {
		frameBaselines[id, default: []].formUnion(frameSignature(page.view))
		framesSeen[id] = nil
		windowEntries[id] = nil
	}

	/// Keeps `outgoing` on top in its host while `incoming` takes the host, until `incoming` has
	/// drawn. Returns whether it did; otherwise the caller takes `outgoing` out as before.
	///
	/// Nothing is kept for a page that will draw only once it has loaded again (unloaded,
	/// discarded or crashed), whose empty page and progress are the honest thing to show, nor
	/// beside docked DevTools, which shares the host.
	internal func keepLeaving(
		_ outgoing: Tab.ID,
		in host: NSView,
		for incoming: Tab.ID
	) -> Bool {
		let key = ObjectIdentifier(host)
		guard
			let window = host.window,
			let leavingPage = pages[outgoing],
			leavingPage.view.superview === host,
			let page = pages[incoming],
			!runtime.isUnloaded(page),
			dockedDeveloperTools[outgoing] == nil,
			dockedDeveloperTools[incoming] == nil
		else { return false }

		// The page coming back is the one kept here: `attach` moves it straight back into the host,
		// within the window, and only then lets its wrapper go. Letting it go now would take it out
		// of the window and cost it its compositor, the very flash this avoids.
		if let current = leavingPages[key], current.id == incoming { return false }

		// Already drawing, as a page the stage held is: nothing need stay over it.
		if page.view.window != nil, hasFrame(incoming) {
			if let current = leavingPages[key] { letGo(current) }
			return false
		}

		if let current = leavingPages[key] {
			// The page leaving now never drew: the one kept before waits for the new one instead.
			guard hasFrame(outgoing) else {
				current.incoming = incoming
				current.since = .now
				return false
			}
			letGo(current)
		}
		guard hasFrame(outgoing) else { return false }

		// Typing goes to the page taking the host, not the one on its way out.
		if let responder = window.firstResponder as? NSView,
		   responder === leavingPage.view || responder.isDescendant(of: leavingPage.view) {
			window.makeFirstResponder(nil)
		}

		// Within the window, so the page keeps its compositor and goes on showing its last frame.
		let view = BrowserLeavingPage(frame: host.bounds)
		host.addSubview(view)
		leavingPage.view.frame = view.bounds
		leavingPage.view.autoresizingMask = [.width, .height]
		view.addSubview(leavingPage.view)

		let leaving = LeavingPage(id: outgoing, view: view, incoming: incoming)
		leavingPages[key] = leaving
		leaving.watch = Task { @MainActor [weak self, weak host, weak leaving] in
			while !Task.isCancelled {
				try? await Task.sleep(for: BrowserPageFrames.pollInterval)
				guard !Task.isCancelled, let self, let leaving, self.leavingPages[key] === leaving else { return }
				if self.isDone(leaving, in: host) {
					self.letGo(leaving)
					return
				}
			}
		}
		return true
	}

	private func isDone(
		_ leaving: LeavingPage,
		in host: NSView?
	) -> Bool {
		let elapsed: Duration = .now - leaving.since
		guard let host, host.window != nil, leaving.view.superview === host else { return true }
		guard .now - leaving.started < Self.longestHold else { return true }
		guard let page = pages[leaving.incoming], page.view.superview === host else {
			return elapsed >= Self.arrivalWait
		}
		return hasFrame(leaving.incoming)
	}

	/// Takes the kept page out of its window, unless it went to a host again meanwhile.
	internal func letGo(_ leaving: LeavingPage) {
		if let entry = leavingPages.first(where: { $0.value === leaving }) {
			leavingPages[entry.key] = nil
		}
		leaving.watch?.cancel()
		leaving.watch = nil
		if pages[leaving.id]?.view.superview === leaving.view { unmount(leaving.id) }
		leaving.view.removeFromSuperview()
	}
}
