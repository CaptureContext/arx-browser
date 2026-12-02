import Foundation
import WebKit

// MARK: - Page full screen (#3, #4)

/// A WebKit page's HTML full screen fills the tab's own window, as a Chromium page's does
/// (DEV-949), instead of WebKit's full-screen window.
///
/// WebKit's element full screen moves the web view into a black window of its own and leaves a
/// placeholder in the tab. The router mounts the view back into the tab's host whenever SwiftUI
/// updates it, so that window stayed black while the video played on in the tab (#3), and once
/// WebKit's exit had put the view back through its placeholder the tab showed nothing (#4).
///
/// So the page's own full-screen API is Arx's: the script below answers `requestFullscreen()`,
/// the `webkit` variants and a video's `webkitEnterFullscreen()` by laying the element over the
/// page, as the top layer would, and reports it. The app puts the window in macOS full screen and
/// shows the page alone, the same way as a Chromium page. `document.exitFullscreen()`, Escape,
/// the element leaving the document, another document and Arx's own exit end it.
///
/// Only a page the person is using may take the screen: the request reaches Arx through a
/// listener in Arx's own world, which forwards it only with the window's user activation, which
/// the page can't fake. The page's world never sees Arx's message handler.
extension WebKitPage {
	/// Installs the full-screen scripts, in every frame, and starts listening.
	internal func watchFullScreen() {
		let controller = webView.configuration.userContentController
		controller.addUserScript(WebKitPageFullScreenScript.pageScript)
		controller.addUserScript(WebKitPageFullScreenScript.gateScript)
		controller.add(
			WebKitPageFullScreenMessages(self),
			contentWorld: Self.scriptWorld,
			name: WebKitPageFullScreenScript.handlerName
		)
	}

	internal func stopWatchingFullScreen() {
		webView.configuration.userContentController.removeScriptMessageHandler(
			forName: WebKitPageFullScreenScript.handlerName,
			contentWorld: Self.scriptWorld
		)
		setPageFullScreen(false)
		onFullScreen = nil
		onNativeFullScreenEnded = nil
	}

	/// Takes one of the gate's reports, from the main frame only: a child frame's full screen
	/// reaches the main frame as its frame element's.
	internal func receiveFullScreen(
		_ body: Any,
		isMainFrame: Bool
	) {
		guard isMainFrame, let report = body as? [String: Any], let entered = report["entered"] as? Bool
		else { return }

		setPageFullScreen(entered)
	}

	/// A new document starts out of full screen, as does a page whose content process ended.
	internal func fullScreenDocumentCommitted() {
		setPageFullScreen(false)
	}

	internal func setPageFullScreen(_ isFullScreen: Bool) {
		guard isInPageFullScreen != isFullScreen else { return }

		isInPageFullScreen = isFullScreen
		onFullScreen?(isFullScreen)
	}

	/// Takes the page out of Arx's full screen: the page hears `fullscreenchange` as it would
	/// from Escape. Reported at once, since the app is already leaving.
	internal func leavePageFullScreen() {
		guard isInPageFullScreen else { return }

		setPageFullScreen(false)
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitPageFullScreenScript.leave,
				arguments: [:],
				in: nil,
				contentWorld: WebKitPage.scriptWorld
			)
		}
	}

	/// WebKit's own full-screen window gave the view back (a video's native controls still open
	/// it): the router mounts it in the tab's host again.
	nonisolated internal func nativeFullScreenChanged() {
		MainActor.assumeIsolated {
			guard webView.fullscreenState == .notInFullscreen else { return }

			onNativeFullScreenEnded?()
		}
	}
}

/// The full-screen scripts: the page's API in the page's world, every frame, and the gate in
/// Arx's world, on the main frame.
@MainActor
internal enum WebKitPageFullScreenScript {
	internal static let handlerName: String = "arxFullScreen"

	/// What frames tell each other in `postMessage`, under this key.
	internal static let messageKey: String = "__arxFullScreen"

	/// The page asks: the gate allows it by cancelling this event.
	internal static let requestEvent: String = "arx-fullscreen-request"

	/// The page left: the gate tells Arx.
	internal static let exitEvent: String = "arx-fullscreen-exit"

	/// Arx leaves: the page's script takes the element down.
	internal static let leaveEvent: String = "arx-fullscreen-leave"

	internal static let pageScript = WKUserScript(
		source: pageSource,
		injectionTime: .atDocumentStart,
		forMainFrameOnly: false,
		in: .page
	)

	internal static let gateScript = WKUserScript(
		source: gateSource,
		injectionTime: .atDocumentStart,
		forMainFrameOnly: true,
		in: WebKitPage.scriptWorld
	)

	/// Runs in Arx's world on the main frame: tells the page's script to leave.
	internal static let leave: String = """
	document.dispatchEvent(new CustomEvent('\(leaveEvent)'));
	return true;
	"""

	/// Forwards a request only while the window has the person's activation, and every exit.
	internal static let gateSource: String = """
	(() => {
		const handler = window.webkit?.messageHandlers?.\(handlerName);
		if (!handler) return;
		document.addEventListener('\(requestEvent)', (event) => {
			if (!navigator.userActivation?.isActive) return;
			event.preventDefault();
			handler.postMessage({ entered: true });
		}, true);
		document.addEventListener('\(exitEvent)', () => handler.postMessage({ entered: false }), true);
	})();
	"""

	/// The Fullscreen API, answered in the window: the element is laid over the page with the
	/// top layer's own rules, its ancestors lose what would clip or cover it, and the page hears
	/// `fullscreenchange` and `webkitfullscreenchange`. A child frame asks its parent, which shows
	/// the frame element full screen first, up to the main frame, which asks Arx.
	internal static let pageSource: String = """
	(() => {
		const key = '\(messageKey)';
		const D = Document.prototype;
		const E = Element.prototype;
		const V = window.HTMLVideoElement?.prototype;
		const S = window.ShadowRoot?.prototype;
		const isTop = window === window.top;
		const elementMark = 'data-arx-fullscreen';
		const pathMark = 'data-arx-fullscreen-path';
		const backdropMark = 'data-arx-fullscreen-backdrop';
		const css = `
	[${elementMark}] {
		position: fixed !important; inset: 0 !important;
		top: 0 !important; right: 0 !important; bottom: 0 !important; left: 0 !important;
		width: 100% !important; height: 100% !important;
		min-width: 0 !important; min-height: 0 !important; max-width: none !important; max-height: none !important;
		margin: 0 !important; box-sizing: border-box !important; transform: none !important;
		z-index: 2147483647 !important;
	}
	[${backdropMark}] { background-color: #000 !important; }
	video[${elementMark}] { object-fit: contain !important; background-color: #000 !important; }
	iframe[${elementMark}] { border: none !important; padding: 0 !important; }
	[${pathMark}] {
		transform: none !important; filter: none !important; perspective: none !important;
		contain: none !important; will-change: auto !important; clip-path: none !important;
		mask: none !important; -webkit-mask: none !important;
		backdrop-filter: none !important; -webkit-backdrop-filter: none !important;
		opacity: 1 !important; z-index: 2147483647 !important;
	}
	html[${pathMark}], body[${pathMark}] { overflow: hidden !important; }`;

		let current = null;
		let pending = null;
		let marked = [];
		let styles = [];
		let roots = [];
		const parentOf = (node) => {
			if (node.parentElement) return node.parentElement;
			const root = node.getRootNode();
			return window.ShadowRoot && root instanceof ShadowRoot ? root.host : null;
		};
		const mark = (element) => {
			const found = new Set([document]);
			element.setAttribute(elementMark, '');
			if (!(element instanceof HTMLVideoElement)) {
				const background = getComputedStyle(element).backgroundColor;
				if (background === 'transparent' || background === 'rgba(0, 0, 0, 0)') element.setAttribute(backdropMark, '');
			}
			found.add(element.getRootNode());
			marked = [element];
			for (let node = parentOf(element); node; node = parentOf(node)) {
				node.setAttribute(pathMark, '');
				found.add(node.getRootNode());
				marked.push(node);
			}
			roots = [...found];

			// A constructed sheet, which a page's CSP for inline styles doesn't block.
			for (const root of roots) {
				const sheet = new CSSStyleSheet();
				try { sheet.replaceSync(css + pageRules(root)); } catch { sheet.replaceSync(css); }
				root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
				styles.push({ root, sheet });
			}
		};
		// The page's own `:fullscreen` and `:-webkit-full-screen` rules, from the style sheets it can
		// read, rewritten to match the marks, since no element is in WebKit's full screen. A
		// cross-origin sheet can't be read, and its rules don't apply.
		const pseudo = /:-webkit-full-screen-(ancestor|document|controls-hidden)|:(-webkit-|-moz-)?full-?screen\\b/gi;
		const rewrite = (text) => text.replace(pseudo, (match, kind) => {
			if (kind === 'controls-hidden') return ':not(*)';
			return kind ? `[${pathMark}]` : `[${elementMark}]`;
		});
		const adopted = new WeakSet();
		const pageRules = (root) => {
			const sheets = [...(root.styleSheets || []), ...(root.adoptedStyleSheets || [])];
			let text = '';
			for (const sheet of sheets) {
				if (styles.some((style) => style.sheet === sheet)) continue;
				if (adopted.has(sheet)) continue;
				let rules;
				try { rules = sheet.cssRules; } catch { continue; }
				for (const rule of rules || []) {
					pseudo.lastIndex = 0;
					if (pseudo.test(rule.cssText)) text += '\\n' + rewrite(rule.cssText);
				}
			}
			return text;
		};
		const unmark = () => {
			for (const node of marked) {
				node.removeAttribute(elementMark);
				node.removeAttribute(pathMark);
				node.removeAttribute(backdropMark);
			}
			for (const { root, sheet } of styles) {
				root.adoptedStyleSheets = root.adoptedStyleSheets.filter((each) => each !== sheet);
				adopted.add(sheet);
			}
			marked = [];
			styles = [];
			roots = [];
		};
		const fire = (element) => {
			const target = element.isConnected ? element : document;
			for (const type of ['fullscreenchange', 'webkitfullscreenchange']) {
				target.dispatchEvent(new Event(type, { bubbles: true, composed: true }));
			}
			if (V && element instanceof HTMLVideoElement) {
				element.dispatchEvent(new Event('webkitpresentationmodechanged', { bubbles: true }));
			}
		};
		const fail = (element) => {
			const target = element.isConnected ? element : document;
			for (const type of ['fullscreenerror', 'webkitfullscreenerror']) {
				target.dispatchEvent(new Event(type, { bubbles: true, composed: true }));
			}
		};
		const removal = new MutationObserver(() => {
			if (current && !current.isConnected) leave(true, true);
		});
		const tell = (target, kind) => target?.postMessage({ [key]: kind }, '*');

		const enter = (element) => {
			if (current === element) return;
			const previous = current;
			if (previous) {
				current = null;
				unmark();
				if (previous instanceof HTMLIFrameElement) tell(previous.contentWindow, 'exit');
				fire(previous);
			}
			current = element;
			mark(element);
			for (const root of roots) removal.observe(root, { childList: true, subtree: true });
			if (element instanceof HTMLIFrameElement) element.addEventListener('load', reloaded);
			fire(element);
		};

		// The frame shown loaded another document, which never asked for full screen.
		const reloaded = (event) => {
			if (current === event.target) leave(true, false);
		};

		// `up` tells the parent, or Arx from the main frame; `down` tells the frame shown.
		const leave = (up, down) => {
			const element = current;
			if (!element) return;
			current = null;
			unmark();
			removal.disconnect();
			if (element instanceof HTMLIFrameElement) element.removeEventListener('load', reloaded);
			if (down && element instanceof HTMLIFrameElement) tell(element.contentWindow, 'exit');
			if (up) {
				if (isTop) {
					document.dispatchEvent(new CustomEvent('\(exitEvent)'));
				} else {
					tell(window.parent, 'exit');
				}
			}
			fire(element);
		};

		// The main frame asks Arx, through the gate, which allows only what the person started.
		const ask = (element) => {
			const event = new CustomEvent('\(requestEvent)', { cancelable: true });
			document.dispatchEvent(event);
			return event.defaultPrevented;
		};

		// Shows `element`, or asks the parent to show this frame first; `done` hears whether it did.
		const show = (element, done) => {
			if (current === element) return done(true);
			if (isTop) {
				if (!ask(element)) return done(false);
				enter(element);
				return done(true);
			}
			if (pending) pending.done(false);
			pending = {
				element,
				done: (allowed) => {
					if (allowed) enter(element);
					done(allowed);
				}
			};
			tell(window.parent, 'request');
		};

		const request = function () {
			const element = this;
			return new Promise((resolve, reject) => {
				if (!(element instanceof Element) || !element.isConnected || !isEnabled.call(document)) {
					if (element instanceof Element) fail(element);
					return reject(new TypeError('Full screen is not allowed for this element.'));
				}
				show(element, (allowed) => {
					if (allowed) return resolve();
					fail(element);
					reject(new TypeError('Full screen is not allowed.'));
				});
			});
		};
		const exit = function () {
			if (this !== document || !current) return Promise.reject(new TypeError('Not in full screen.'));
			leave(true, true);
			return Promise.resolve();
		};

		// The element `root` shows full screen: the one inside it, or the shadow host holding it.
		const retarget = (root) => {
			let node = current;
			while (node && node.getRootNode() !== root) {
				const host = node.getRootNode().host;
				node = host || null;
			}
			return node;
		};

		const define = (target, name, descriptor) => {
			if (!target) return;
			try {
				Object.defineProperty(target, name, { configurable: true, enumerable: true, ...descriptor });
			} catch {}
		};
		const method = (target, name, value) => define(target, name, { writable: true, value });
		const enabled = Object.getOwnPropertyDescriptor(D, 'fullscreenEnabled')?.get;
		const isEnabled = function () {
			if (this !== document) return false;
			try { return enabled ? enabled.call(this) !== false : true; } catch { return true; }
		};
		const element = function () { return this === document ? retarget(document) : null; };
		const shown = function () { return this === document && current !== null; };

		method(E, 'requestFullscreen', request);
		method(E, 'webkitRequestFullscreen', function () { request.call(this).catch(() => {}); });
		method(E, 'webkitRequestFullScreen', function () { request.call(this).catch(() => {}); });
		method(D, 'exitFullscreen', exit);
		method(D, 'webkitExitFullscreen', function () { exit.call(this).catch(() => {}); });
		method(D, 'webkitCancelFullScreen', function () { exit.call(this).catch(() => {}); });
		define(D, 'fullscreenElement', { get: element });
		define(D, 'webkitFullscreenElement', { get: element });
		define(D, 'webkitCurrentFullScreenElement', { get: element });
		define(D, 'fullscreen', { get: shown });
		define(D, 'webkitIsFullScreen', { get: shown });
		define(D, 'fullscreenEnabled', { get: isEnabled });
		define(D, 'webkitFullscreenEnabled', { get: isEnabled });
		define(S, 'fullscreenElement', { get() { return retarget(this); } });

		if (V) {
			const setMode = V.webkitSetPresentationMode;
			const mode = Object.getOwnPropertyDescriptor(V, 'webkitPresentationMode')?.get;
			const enterVideo = function () { request.call(this).catch(() => {}); };
			const exitVideo = function () { if (current === this) leave(true, true); };
			method(V, 'webkitEnterFullscreen', enterVideo);
			method(V, 'webkitEnterFullScreen', enterVideo);
			method(V, 'webkitExitFullscreen', exitVideo);
			method(V, 'webkitExitFullScreen', exitVideo);
			define(V, 'webkitSupportsFullscreen', { get() { return true; } });
			define(V, 'webkitDisplayingFullscreen', { get() { return current === this; } });
			if (mode) {
				define(V, 'webkitPresentationMode', {
					get() { return current === this ? 'fullscreen' : mode.call(this); }
				});
			}
			if (setMode) {
				method(V, 'webkitSetPresentationMode', function (next) {
					if (next === 'fullscreen') return enterVideo.call(this);
					if (current === this) leave(true, true);
					return setMode.call(this, next);
				});
			}
		}

		// Escape leaves, before the page hears it, as it does a browser's full screen.
		window.addEventListener('keydown', (event) => {
			if (!current || event.key !== 'Escape') return;
			event.preventDefault();
			event.stopImmediatePropagation();
			leave(true, true);
		}, true);

		// This frame's document goes away: its parent stops showing the frame element. The main
		// frame's leaves too, so a document restored from the back/forward cache isn't left laid
		// out for a full screen Arx already ended.
		window.addEventListener('pagehide', () => {
			if (current) leave(!isTop, true);
		});

		// Arx left: the page hears it as after Escape.
		document.addEventListener('\(leaveEvent)', () => leave(false, true), true);

		// Whether the frame's `allow` lets `origin` take full screen: its `fullscreen` allowlist
		// (`'src'` when it names none, `*`, `'self'`, `'src'` or origins), or, without one,
		// `allowfullscreen`, which allows any origin, or else full screen's default, `'self'`.
		const originOf = (address) => {
			try { return new URL(address, document.baseURI).origin; } catch { return null; }
		};
		const frameAllows = (frame, origin) => {
			const directive = (frame.getAttribute('allow') || '').split(';')
				.map((part) => part.trim().split(/\\s+/))
				.find((tokens) => tokens[0]?.toLowerCase() === 'fullscreen');
			if (!directive) {
				return frame.hasAttribute('allowfullscreen')
					|| frame.hasAttribute('webkitallowfullscreen')
					|| origin === location.origin;
			}
			const source = frame.hasAttribute('srcdoc') || !frame.getAttribute('src')
				? location.origin
				: originOf(frame.getAttribute('src'));
			const allowlist = directive.length > 1 ? directive.slice(1) : ["'src'"];
			return allowlist.some((token) => {
				const value = token.toLowerCase();
				if (value === '*') return true;
				if (value === "'self'") return origin === location.origin;
				if (value === "'src'") return origin === source;
				if (value === "'none'") return false;
				return originOf(token) === origin;
			});
		};

		// Every frame element of the document, those in open shadow roots too.
		const frames = (root) => {
			const found = [...root.querySelectorAll('iframe, frame')];
			for (const element of root.querySelectorAll('*')) {
				if (element.shadowRoot) found.push(...frames(element.shadowRoot));
			}
			return found;
		};

		window.addEventListener('message', (event) => {
			const data = event.data;
			if (!data || typeof data !== 'object' || !(key in data)) return;
			const kind = data[key];

			// The parent's answer to this frame's request, or its exit.
			if (!isTop && event.source === window.parent) {
				if ((kind === 'entered' || kind === 'denied') && pending) {
					const waiting = pending;
					pending = null;
					waiting.done(kind === 'entered');
				} else if (kind === 'exit') {
					leave(false, true);
				}
				return;
			}

			// A child frame's request or exit, for the frame element that holds it.
			const frame = frames(document).find((each) => each.contentWindow === event.source);
			if (!frame) {
				// A frame in a closed shadow root, or a window that isn't a frame here.
				if (kind === 'request') tell(event.source, 'denied');
				return;
			}
			if (kind === 'request') {
				const allowed = frameAllows(frame, event.origin);
				if (!allowed) return tell(event.source, 'denied');
				show(frame, (shownHere) => tell(event.source, shownHere ? 'entered' : 'denied'));
			} else if (kind === 'exit' && current === frame) {
				leave(true, false);
			}
		});
	})();
	"""
}

/// The gate's messages, held weakly so the page's controller doesn't keep the page alive.
private final class WebKitPageFullScreenMessages: NSObject, WKScriptMessageHandler {
	private weak var page: WebKitPage?

	internal init(_ page: WebKitPage) {
		self.page = page
	}

	internal func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		MainActor.assumeIsolated {
			page?.receiveFullScreen(message.body, isMainFrame: message.frameInfo.isMainFrame)
		}
	}
}
