import AppKit
import BrowserEngineClient
import Foundation
import WebKit

// MARK: - Leaving a page

/// Whether a WebKit page lets the tab close or leave it (DEV-1361), as a Chromium page's
/// before-unload decides.
///
/// `WKWebView` has no public before-unload: WebKit runs a page's handlers when the page itself
/// navigates, and asks only through private UI delegate API, which Arx doesn't use. So when Arx
/// closes the tab, quits, or navigates the tab away itself, the page is asked here instead:
/// a `BeforeUnloadEvent` is dispatched on its window, and its frames' windows Arx's script world
/// can reach, from that world, and the HTML spec's cancel signals are read back: the event's
/// default prevented, or a `returnValue` set. A page that cancels gets the same question a
/// Chromium page gets, Leave or Cancel.
///
/// The event runs the site's own `beforeunload` handlers, which may send a beacon or save a draft,
/// so it's dispatched only when a close or a navigation needs the answer, and only on a page the
/// person has clicked, pressed a key in or typed into, as browsers show the question only after
/// the person used the page. `navigator.userActivation` can't tell: WebKit counts Arx's own
/// scripts, this one included, as the person's gestures. A page that doesn't answer within
/// ``WebKitPageUnload/answerTimeLimit`` closes, as Chromium closes one that stopped answering.
///
/// Navigations the page starts itself (a link, a script, its own form) aren't asked: WebKit runs
/// the page's handlers then and goes ahead without asking, and public API can't hold them.
extension WebKitPage {
	/// Asks the page whether the tab may close or leave it; true when it may. A question already
	/// being asked answers every caller, as Chromium's does (DEV-1188).
	public func permitsLeaving() async -> Bool {
		if let asking = unload.asking { return await asking.value }

		let task = Task { @MainActor [weak self] () -> Bool in
			guard let self else { return true }
			return await self.askLeaving()
		}
		unload.asking = task
		defer { if unload.asking == task { unload.asking = nil } }
		return await task.value
	}

	/// Whether loading `url` only scrolls the current document to a fragment, as the HTML spec
	/// navigates to one: the same address apart from a fragment it has. The document stays, so there's
	/// nothing to ask.
	public func staysInDocument(at url: URL) -> Bool {
		guard url.fragment != nil, let current = webView.url else { return false }
		return Self.removingFragment(url) == Self.removingFragment(current)
	}

	private static func removingFragment(_ url: URL) -> URL? {
		guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
		parts.fragment = nil
		return parts.url
	}

	/// Whether a person typed into the page's current document, in any frame: an `input` or `change`
	/// event from the person, not one a script dispatched. Committing another document clears it.
	public var holdsTypedInput: Bool { unload.holdsTypedInput }

	/// What `BrowserEngineClient.formEdits` answers for the page: typed, or clean; nil off the web,
	/// where there's nothing to lose.
	public var formEdits: BrowserFormEdits? {
		guard let url = webView.url, url.hasWebScheme || url.scheme == "data" else { return nil }
		return holdsTypedInput ? .typed : .clean
	}

	/// A Leave holds only for the document it was asked about: when the page committed another one
	/// meanwhile, that one is asked in turn. Cancel always keeps the page.
	private func askLeaving() async -> Bool {
		for _ in 0 ..< 3 {
			let document = unload.document
			guard await askLeavingOnce() else { return false }
			guard unload.document != document else { return true }
		}

		// A page that keeps replacing its document isn't held, as one that doesn't answer.
		return true
	}

	private func askLeavingOnce() async -> Bool {
		guard !unload.requiresUse || unload.wasUsed || holdsTypedInput else { return true }

		let answer: Bool
		do {
			let outcome = try await evaluate(
				Self.leaveProbe,
				in: Self.scriptWorld,
				maximumBytes: 64,
				timeout: unload.answerTimeLimit
			)
			answer = outcome == .value("true")
		} catch {
			// Nothing to ask (a page off the web or already closing), or one that didn't answer.
			return true
		}
		guard answer, webView.navigationDelegate != nil else { return true }

		let host = webView.url?.host() ?? ""
		return await unload.present(unload.question(host), webView.window)
	}

	/// Dispatches the event and answers `true` when the page cancelled it.
	internal static let leaveProbe: String = """
	const windows = [];
	const gather = (view) => {
		windows.push(view);
		for (let index = 0; index < view.frames.length; index += 1) {
			try { if (view.frames[index].document) gather(view.frames[index]); } catch (_) {}
		}
	};
	gather(window);
	for (const view of windows) {
		const event = view.document.createEvent('BeforeUnloadEvent');
		event.initEvent('beforeunload', false, true);
		view.dispatchEvent(event);
		if (event.defaultPrevented || (typeof event.returnValue === 'string' && event.returnValue !== '')) return true;
	}
	return false;
	"""

	// MARK: Typed input

	/// Starts listening for the person's input in every frame of every document the page loads.
	internal func watchTypedInput() {
		let controller = webView.configuration.userContentController
		controller.addUserScript(WebKitPageUnload.userScript)
		controller.add(
			WebKitTypedInputMessages(unload),
			contentWorld: Self.scriptWorld,
			name: WebKitPageUnload.handlerName
		)
		unload.onClose = { [weak controller] in
			controller?.removeScriptMessageHandler(
				forName: WebKitPageUnload.handlerName,
				contentWorld: WebKitPage.scriptWorld
			)
		}
	}

	/// A new document in the main frame holds nothing typed yet; one WebKit restores from its
	/// back/forward cache says again what it held.
	internal func didCommitDocument() {
		unload.document &+= 1
		unload.wasUsed = false
		unload.holdsTypedInput = false
	}

	internal func stopWatchingTypedInput() {
		unload.onClose?()
		unload.onClose = nil
		unload.asking?.cancel()
	}
}

/// The texts of the question a WebKit page's before-unload asks. Services have no string catalog,
/// so the app passes them in from AppUI's (DEV-1291).
public struct WebKitLeaveQuestion: Equatable, Sendable {
	public var title: String
	public var message: String
	public var leave: String
	public var stay: String

	public init(
		title: String,
		message: String,
		leave: String,
		stay: String
	) {
		self.title = title
		self.message = message
		self.leave = leave
		self.stay = stay
	}

	/// English, for tests and anything that runs before the app sets its own.
	public static func untranslated(site: String) -> Self {
		.init(
			title: "Leave site?",
			message: site.isEmpty
			? "Changes you made may not be saved."
			: "Changes you made on \(site) may not be saved.",
			leave: "Leave",
			stay: "Cancel"
		)
	}
}

/// A WebKit page's before-unload state (DEV-1361): whether the person typed into it, and the
/// question being asked.
@MainActor
internal final class WebKitPageUnload {
	internal static let handlerName: String = "arxTypedInput"

	/// How long the page's handlers may take to answer.
	internal var answerTimeLimit: Duration = .seconds(2)

	/// Whether the page is asked only once the person used it. Tests turn it off: a windowless
	/// page never has the person's activation.
	internal var requiresUse: Bool = true

	/// Counts the main frame's committed documents, so an answer is held to the one it was about.
	internal var document: UInt64 = 0

	/// The person clicked or pressed a key in the page's current document, in any frame.
	internal var wasUsed: Bool = false
	internal var holdsTypedInput: Bool = false
	internal var asking: Task<Bool, Never>?
	internal var onClose: (@MainActor () -> Void)?

	/// The question's texts for a site, from the app.
	internal var question: @MainActor (_ site: String) -> WebKitLeaveQuestion = { .untranslated(site: $0) }

	/// Shows the question, as a sheet on the page's window when it's in one; true for Leave.
	internal var present: @MainActor (WebKitLeaveQuestion, NSWindow?) async -> Bool = { question, window in
		let alert = NSAlert()
		alert.messageText = question.title
		alert.informativeText = question.message
		alert.addButton(withTitle: question.leave)
		alert.addButton(withTitle: question.stay)
		guard let window, window.isVisible, window.attachedSheet == nil else {
			return alert.runModal() == .alertFirstButtonReturn
		}
		return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
	}

	/// Tells Arx once per document that the person used it (a click or a key) and that they typed
	/// (`input` and `change`), from every frame: trusted events only, so a script's own events don't
	/// count. A document WebKit shows again from its back/forward cache tells again.
	internal static let userScript = WKUserScript(
		source: source,
		injectionTime: .atDocumentStart,
		forMainFrameOnly: false,
		in: WebKitPage.scriptWorld
	)

	internal static let source: String = """
	(() => {
		const handler = window.webkit?.messageHandlers?.\(handlerName);
		if (!handler) return;
		const told = new Set();
		const tell = (kind) => (event) => {
			if (!event.isTrusted || told.has(kind)) return;
			told.add(kind);
			handler.postMessage(kind);
		};
		for (const type of ['mousedown', 'pointerdown', 'keydown']) window.addEventListener(type, tell('used'), true);
		for (const type of ['input', 'change']) window.addEventListener(type, tell('typed'), true);
		window.addEventListener('pageshow', (event) => {
			if (event.persisted) for (const kind of told) handler.postMessage(kind);
		}, true);
	})();
	"""
}

/// The user script's messages, held weakly so the page's controller doesn't keep the state alive.
private final class WebKitTypedInputMessages: NSObject, WKScriptMessageHandler {
	private weak var unload: WebKitPageUnload?

	internal init(_ unload: WebKitPageUnload) {
		self.unload = unload
	}

	internal func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		switch message.body as? String {
		case "used": unload?.wasUsed = true
		case "typed": unload?.holdsTypedInput = true
		default: break
		}
	}
}
