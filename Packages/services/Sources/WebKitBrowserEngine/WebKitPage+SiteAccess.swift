import AppKit
import BrowserCore
import Foundation
import WebKit

// MARK: - Location, notifications and the clipboard (DEV-1374)

/// A page's notification, as its shim hands it over.
internal struct WebKitPageNotification: Equatable, Sendable {
	/// The shim's identifier for its `Notification` object.
	internal var id: String
	internal var title: String
	internal var body: String
	internal var tag: String
	internal var isSilent: Bool

	/// The notifying frame's origin.
	internal var origin: String
}

/// What a WebKit page's site-access shim asks Arx for. Location, notifications and clipboard reads
/// follow the profile's site settings on WebKit pages, as on Chromium pages, which WebKit can't do
/// on its own: it never asks the app about location, has no web notifications in a `WKWebView`,
/// and answers clipboard reads with its own Paste button.
///
/// The shim replaces `navigator.geolocation`, `Notification`, `navigator.clipboard.read()` and
/// `readText()`, and the Permissions API's answer for those three, in every frame. It has to live
/// in the page's own world to replace them, so the page can call its message handler too: every
/// decision is made here, from the origin WebKit gives the message's frame, never from what the
/// message says. A frame of another site than the page gets none of them, as Chromium's default
/// permissions policy has it for a frame without an `allow` attribute.
extension WebKitPage {
	/// Installs the shim in every frame of every document the page loads.
	internal func watchSiteAccess() {
		let controller = webView.configuration.userContentController
		controller.addUserScript(WebKitSiteAccessScript.userScript)
		controller.addScriptMessageHandler(
			WebKitSiteAccessMessages(self),
			contentWorld: .page,
			name: WebKitSiteAccessScript.handlerName
		)
	}

	internal func stopWatchingSiteAccess() {
		webView.configuration.userContentController.removeScriptMessageHandler(
			forName: WebKitSiteAccessScript.handlerName,
			contentWorld: .page
		)
		sitePermission = nil
		locate = nil
		notify = nil
		closeNotification = nil
		notificationFrames = [:]
	}

	/// A new document has no notifications of its own yet.
	internal func siteAccessDocumentCommitted() {
		siteAccessDocument &+= 1
		notificationFrames = [:]
	}

	/// The profile's site settings changed: the page's `Notification.permission` and its
	/// permission statuses read them again.
	internal func siteAccessChanged() {
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitSiteAccessScript.refresh,
				arguments: [:],
				in: nil,
				contentWorld: .page
			)
		}
	}

	/// The person clicked the page's notification `id`: its `click` event fires in the frame that
	/// showed it.
	internal func notificationClicked(_ id: String) {
		let frame = notificationFrames[id]
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitSiteAccessScript.click,
				arguments: ["id": id],
				in: frame,
				contentWorld: .page
			)
		}
	}

	// MARK: - Messages

	/// The frame's origin when it may have what it asks for: its page's own site.
	private func siteAccessOrigin(of frame: WKFrameInfo) -> String? {
		guard let origin = WebKitSitePermissions.origin(of: frame.securityOrigin) else { return nil }
		if frame.isMainFrame { return origin }

		let page = webView.url.flatMap(WebKitSitePermissions.origin(of:))
		return origin == page ? origin : nil
	}

	/// The state of `permission` for the frame, asking the person when `asks` and the site is set
	/// to ask.
	private func siteAccessState(
		_ permission: SitePermission,
		frame: WKFrameInfo,
		asks: Bool
	) async -> WebKitSiteAccessState {
		guard let sitePermission, let origin = siteAccessOrigin(of: frame) else { return .denied }
		return await sitePermission(permission, origin, asks)
	}

	/// Answers one message from the shim.
	internal func receiveSiteAccess(
		_ body: Any,
		frame: WKFrameInfo
	) async -> Any? {
		guard let message = body as? [String: Any], let operation = message["op"] as? String else { return nil }

		switch operation {
		case "state", "request":
			guard let permission = (message["name"] as? String).flatMap(WebKitSiteAccessScript.permission(named:))
			else { return WebKitSiteAccessState.denied.rawValue }
			return await siteAccessState(permission, frame: frame, asks: operation == "request").rawValue

		case "locate":
			return await position(
				precise: message["precise"] as? Bool ?? false,
				maximumAge: (message["maximumAge"] as? NSNumber)?.doubleValue ?? 0,
				frame: frame
			)

		case "notify":
			return await showNotification(message, frame: frame)

		case "closeNotification":
			guard let id = message["id"] as? String else { return false }
			notificationFrames[id] = nil
			closeNotification?(id)
			return true

		case "readClipboard":
			guard await siteAccessState(.clipboard, frame: frame, asks: true) == .granted else { return ["ok": false] }
			return readClipboard(items: message["kind"] as? String == "items")

		default:
			return nil
		}
	}

	private func position(
		precise: Bool,
		maximumAge: Double,
		frame: WKFrameInfo
	) async -> [String: Any] {
		func failure(_ code: WebKitLocationFailure, _ message: String) -> [String: Any] {
			["error": code.rawValue, "message": message]
		}

		guard await siteAccessState(.location, frame: frame, asks: true) == .granted
		else { return failure(.denied, "User denied Geolocation") }
		guard let locate else { return failure(.unavailable, "Position unavailable") }

		do {
			let age: Duration = maximumAge.isFinite ? .milliseconds(max(maximumAge, 0)) : .seconds(86400 * 365)
			let position = try await locate(precise, age)
			var reply: [String: Any] = [
				"latitude": position.latitude,
				"longitude": position.longitude,
				"accuracy": position.accuracy,
				"timestamp": position.timestamp.timeIntervalSince1970 * 1000,
			]
			reply["altitude"] = position.altitude
			reply["altitudeAccuracy"] = position.altitudeAccuracy
			reply["heading"] = position.heading
			reply["speed"] = position.speed
			return reply
		} catch .denied {
			return failure(.denied, "Location Services are off for Arx")
		} catch {
			return failure(.unavailable, "Position unavailable")
		}
	}

	private func showNotification(
		_ message: [String: Any],
		frame: WKFrameInfo
	) async -> Bool {
		guard
			let id = message["id"] as? String,
			let notify,
			let origin = siteAccessOrigin(of: frame),
			await siteAccessState(.notifications, frame: frame, asks: false) == .granted
		else { return false }

		let notification = WebKitPageNotification(
			id: id,
			title: message["title"] as? String ?? "",
			body: message["body"] as? String ?? "",
			tag: message["tag"] as? String ?? "",
			isSilent: message["silent"] as? Bool ?? false,
			origin: origin
		)
		notificationFrames[id] = frame
		let shown = await notify(notification)
		if !shown { notificationFrames[id] = nil }
		return shown
	}

	/// The pasteboard's text, or its items as `ClipboardItem` types: plain text, HTML and a PNG.
	private func readClipboard(items: Bool) -> [String: Any] {
		guard items else { return ["ok": true, "text": pasteboard.string(forType: .string) ?? ""] }

		var parts: [[String: Any]] = []
		if let text = pasteboard.string(forType: .string) { parts.append(["type": "text/plain", "text": text]) }
		if let html = pasteboard.string(forType: .html) { parts.append(["type": "text/html", "text": html]) }
		if let png = pasteboard.data(forType: .png) ?? Self.png(fromTIFF: pasteboard.data(forType: .tiff)) {
			parts.append(["type": "image/png", "base64": png.base64EncodedString()])
		}
		return ["ok": true, "items": parts]
	}

	private static func png(fromTIFF data: Data?) -> Data? {
		data.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
	}
}

/// The shim's messages, held weakly so the page's controller doesn't keep the page alive.
private final class WebKitSiteAccessMessages: NSObject, WKScriptMessageHandlerWithReply {
	private weak var page: WebKitPage?

	internal init(_ page: WebKitPage) {
		self.page = page
	}

	@MainActor
	internal func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) async -> (Any?, String?) {
		guard let page else { return (nil, nil) }
		return (await page.receiveSiteAccess(message.body, frame: message.frameInfo), nil)
	}
}

/// The site-access shim: in the page's world, where the APIs it replaces live, in every frame.
@MainActor
internal enum WebKitSiteAccessScript {
	internal static let handlerName: String = "arxSiteAccess"

	internal static let userScript = WKUserScript(
		source: source,
		injectionTime: .atDocumentStart,
		forMainFrameOnly: false,
		in: .page
	)

	/// The shim's names for the permissions, which its messages use.
	internal static func permission(named name: String) -> SitePermission? {
		switch name {
		case "geolocation": .location
		case "notifications": .notifications
		case "clipboard": .clipboard
		default: nil
		}
	}

	/// Reads the permission states again.
	internal static let refresh: String = """
	await window[Symbol.for('arx.siteAccess')]?.refresh();
	return true;
	"""

	/// Fires a notification's `click`; `id` is an argument.
	internal static let click: String = """
	return window[Symbol.for('arx.siteAccess')]?.clicked(id) ?? false;
	"""

	/// Captures the handler before any page script runs, and keeps its own entry point on the
	/// window where the page can neither replace nor remove it.
	internal static let source: String = """
	(() => {
		const key = Symbol.for('arx.siteAccess');
		const handler = window.webkit?.messageHandlers?.\(handlerName);
		if (!handler || Object.hasOwn(window, key)) return;
		const post = handler.postMessage.bind(handler);
		const call = (body) => post(body);
		const define = (target, name, value) => Object.defineProperty(target, name, {
			value, configurable: true, writable: true, enumerable: false
		});
		const randomID = () => globalThis.crypto?.randomUUID?.() ?? `${Date.now()}-${Math.random()}`;

		// Permission states: Notification.permission is read synchronously, so it's kept, and
		// read again when Arx says the settings changed and when the page comes back into view.
		let notificationState = 'default';
		const statuses = new Set();
		const statusUpdates = new WeakMap();
		const asNotificationState = (state) => state === 'prompt' ? 'default' : state;
		const refresh = async () => {
			notificationState = asNotificationState(await call({ op: 'state', name: 'notifications' }));
			for (const reference of [...statuses]) {
				const status = reference.deref();
				if (!status) { statuses.delete(reference); continue; }
				const update = statusUpdates.get(status);
				update(await call({ op: 'state', name: update.permission }));
			}
		};
		refresh().catch(() => {});
		document.addEventListener('visibilitychange', () => {
			if (document.visibilityState === 'visible') refresh().catch(() => {});
		});

		// Location.
		if (window.isSecureContext && typeof Geolocation === 'function') {
			const prototypeOf = (type) => typeof type === 'function' ? type.prototype : Object.prototype;
			const positionError = (code, message) => {
				const error = Object.create(prototypeOf(globalThis.GeolocationPositionError));
				Object.defineProperty(error, 'code', { value: code, enumerable: true });
				Object.defineProperty(error, 'message', { value: message, enumerable: true });
				return error;
			};
			const position = (reply) => {
				const values = {
					latitude: reply.latitude,
					longitude: reply.longitude,
					accuracy: reply.accuracy,
					altitude: reply.altitude ?? null,
					altitudeAccuracy: reply.altitudeAccuracy ?? null,
					heading: reply.heading ?? null,
					speed: reply.speed ?? null
				};
				const coords = Object.create(prototypeOf(globalThis.GeolocationCoordinates));
				for (const [name, value] of Object.entries(values)) {
					Object.defineProperty(coords, name, { value, enumerable: true });
				}
				define(coords, 'toJSON', () => ({ ...values }));
				const result = Object.create(prototypeOf(globalThis.GeolocationPosition));
				Object.defineProperty(result, 'coords', { value: coords, enumerable: true });
				Object.defineProperty(result, 'timestamp', { value: reply.timestamp, enumerable: true });
				define(result, 'toJSON', () => ({ coords: { ...values }, timestamp: reply.timestamp }));
				return result;
			};
			const report = (callback, value) => {
				if (typeof callback !== 'function') return;
				try { callback(value); } catch (error) { setTimeout(() => { throw error; }); }
			};

			// Asks for the permission first, so the timeout counts from the answer, as the
			// specification has it.
			const once = (options, success, failure) => {
				let done = false;
				let timer = 0;
				const finish = (callback, value) => {
					if (done) return;
					done = true;
					clearTimeout(timer);
					report(callback, value);
				};
				call({ op: 'request', name: 'geolocation' }).then((state) => {
					if (state !== 'granted') return finish(failure, positionError(1, 'User denied Geolocation'));
					const timeout = options?.timeout;
					if (timeout !== undefined && timeout !== null && Number.isFinite(Number(timeout))) {
						timer = setTimeout(() => finish(failure, positionError(3, 'Timeout expired')), Math.max(0, Number(timeout)));
					}
					return call({
						op: 'locate',
						precise: !!options?.enableHighAccuracy,
						maximumAge: options?.maximumAge === Infinity ? Infinity : Number(options?.maximumAge) || 0
					}).then((reply) => {
						if (reply?.error) finish(failure, positionError(reply.error, reply.message || ''));
						else finish(success, position(reply));
					});
				}).catch(() => finish(failure, positionError(2, 'Position unavailable')));
			};
			const requireCallback = (callback, name) => {
				if (typeof callback !== 'function') {
					throw new TypeError(`Failed to execute '${name}' on 'Geolocation': The callback provided as parameter 1 is not a function.`);
				}
			};
			const watches = new Set();
			let nextWatch = 1;
			const geolocation = Object.create(Geolocation.prototype);
			define(geolocation, 'getCurrentPosition', function getCurrentPosition(success, failure, options) {
				requireCallback(success, 'getCurrentPosition');
				once(options, success, failure);
			});
			define(geolocation, 'watchPosition', function watchPosition(success, failure, options) {
				requireCallback(success, 'watchPosition');
				const id = nextWatch++;
				watches.add(id);
				let last = null;
				const interval = options?.enableHighAccuracy ? 1000 : 5000;
				const tick = () => {
					if (!watches.has(id)) return;
					once({ ...options, maximumAge: 0 }, (result) => {
						if (!watches.has(id)) return;
						const coords = result.coords;
						const key = `${coords.latitude},${coords.longitude},${coords.accuracy}`;
						if (key !== last) {
							last = key;
							report(success, result);
						}
						setTimeout(tick, interval);
					}, (error) => {
						if (!watches.has(id)) return;
						report(failure, error);
						if (error.code === 1) watches.delete(id);
						else setTimeout(tick, interval);
					});
				};
				tick();
				return id;
			});
			define(geolocation, 'clearWatch', function clearWatch(id) { watches.delete(id); });
			Object.defineProperty(Navigator.prototype, 'geolocation', {
				get() { return geolocation; }, configurable: true, enumerable: true
			});
		}

		// Notifications.
		const notifications = new Map();
		const fields = new WeakMap();
		class Notification extends EventTarget {
			constructor(title, options = {}) {
				if (arguments.length === 0) {
					throw new TypeError("Failed to construct 'Notification': 1 argument required, but only 0 present.");
				}
				super();
				options = options ?? {};
				const id = randomID();
				const values = {
					id,
					title: String(title),
					body: String(options.body ?? ''),
					tag: String(options.tag ?? ''),
					icon: options.icon ? new URL(String(options.icon), location.href).href : '',
					badge: options.badge ? new URL(String(options.badge), location.href).href : '',
					image: options.image ? new URL(String(options.image), location.href).href : '',
					lang: String(options.lang ?? ''),
					dir: ['ltr', 'rtl'].includes(options.dir) ? options.dir : 'auto',
					silent: options.silent ?? null,
					requireInteraction: !!options.requireInteraction,
					renotify: !!options.renotify,
					data: options.data ?? null,
					timestamp: Number(options.timestamp ?? Date.now()),
					actions: []
				};
				fields.set(this, values);
				setTimeout(async () => {
					try {
						if (notificationState !== 'granted') await refresh();
						if (notificationState !== 'granted') return this.dispatchEvent(new Event('error'));
						notifications.set(id, this);
						const shown = await call({
							op: 'notify', id, title: values.title, body: values.body, tag: values.tag,
							silent: values.silent === true
						});
						if (shown) return this.dispatchEvent(new Event('show'));
						notifications.delete(id);
						this.dispatchEvent(new Event('error'));
					} catch {
						notifications.delete(id);
						this.dispatchEvent(new Event('error'));
					}
				});
			}
			static get permission() { return notificationState; }
			static get maxActions() { return 0; }
			static requestPermission(callback) {
				return call({ op: 'request', name: 'notifications' }).then((state) => {
					notificationState = asNotificationState(state);
					if (typeof callback === 'function') callback(notificationState);
					return notificationState;
				});
			}
			close() {
				const values = fields.get(this);
				if (!values || !notifications.has(values.id)) return;
				notifications.delete(values.id);
				call({ op: 'closeNotification', id: values.id }).catch(() => {});
				this.dispatchEvent(new Event('close'));
			}
		}
		for (const name of [
			'title', 'body', 'tag', 'icon', 'badge', 'image', 'lang', 'dir', 'silent',
			'requireInteraction', 'renotify', 'data', 'timestamp', 'actions'
		]) {
			Object.defineProperty(Notification.prototype, name, {
				get() { return fields.get(this)?.[name]; }, configurable: true, enumerable: true
			});
		}
		for (const type of ['click', 'show', 'error', 'close']) {
			const handlers = new WeakMap();
			Object.defineProperty(Notification.prototype, `on${type}`, {
				get() { return handlers.get(this) ?? null; },
				set(handler) {
					const previous = handlers.get(this);
					if (previous) this.removeEventListener(type, previous);
					if (typeof handler === 'function') {
						handlers.set(this, handler);
						this.addEventListener(type, handler);
					} else {
						handlers.delete(this);
					}
				},
				configurable: true,
				enumerable: true
			});
		}
		define(window, 'Notification', Notification);

		// Clipboard reads. Writes stay WebKit's own: a copy the person clicked, as in Chromium.
		if (window.isSecureContext && typeof Clipboard === 'function') {
			const denied = () => new DOMException('Read permission denied.', 'NotAllowedError');
			define(Clipboard.prototype, 'readText', async function readText() {
				const reply = await call({ op: 'readClipboard', kind: 'text' });
				if (!reply?.ok) throw denied();
				return reply.text ?? '';
			});
			define(Clipboard.prototype, 'read', async function read() {
				const reply = await call({ op: 'readClipboard', kind: 'items' });
				if (!reply?.ok) throw denied();
				const parts = {};
				for (const item of reply.items ?? []) {
					parts[item.type] = item.base64 !== undefined
						? new Blob([Uint8Array.from(atob(item.base64), (character) => character.charCodeAt(0))], { type: item.type })
						: new Blob([item.text ?? ''], { type: item.type });
				}
				return Object.keys(parts).length ? [new ClipboardItem(parts)] : [];
			});
		}

		// The Permissions API answers for the three as the site settings do.
		if (typeof Permissions === 'function') {
			const names = { geolocation: 'geolocation', notifications: 'notifications', 'clipboard-read': 'clipboard' };
			const original = Permissions.prototype.query;
			define(Permissions.prototype, 'query', async function query(descriptor) {
				const name = descriptor?.name;
				if (typeof name !== 'string' || !Object.hasOwn(names, name)) return original.call(this, descriptor);
				let state = await call({ op: 'state', name: names[name] });
				const status = new EventTarget();
				Object.setPrototypeOf(status, typeof PermissionStatus === 'function' ? PermissionStatus.prototype : EventTarget.prototype);
				Object.defineProperty(status, 'name', { value: name, enumerable: true });
				Object.defineProperty(status, 'state', { get: () => state, enumerable: true });
				let onchange = null;
				Object.defineProperty(status, 'onchange', {
					get: () => onchange,
					set(handler) {
						if (onchange) status.removeEventListener('change', onchange);
						onchange = typeof handler === 'function' ? handler : null;
						if (onchange) status.addEventListener('change', onchange);
					},
					enumerable: true
				});
				const update = (next) => {
					if (next === state) return;
					state = next;
					status.dispatchEvent(new Event('change'));
				};
				update.permission = names[name];
				statusUpdates.set(status, update);
				statuses.add(new WeakRef(status));
				return status;
			});
		}

		Object.defineProperty(window, key, {
			value: Object.freeze({
				refresh,
				clicked: (id) => {
					const notification = notifications.get(id);
					if (!notification) return false;
					notification.dispatchEvent(new Event('click', { cancelable: true }));
					return true;
				}
			}),
			configurable: false,
			writable: false,
			enumerable: false
		});
	})();
	"""
}
