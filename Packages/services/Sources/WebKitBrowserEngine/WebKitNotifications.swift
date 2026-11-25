import BrowserCore
import Foundation
import UserNotifications

/// WebKit pages' web notifications, posted to Notification Center from Arx's own process as
/// Chromium posts its pages' banners (DEV-885).
///
/// A page's `new Notification()` reaches here through its site-access shim once its site may show
/// notifications. There are no service workers' notifications or push: a site notifies only while
/// its page is open. A click shows the page's tab and fires the notification's `click`; once the
/// page is gone or shows another document, Arx opens the site as it does for a Chromium page's
/// notification that outlived it.
@MainActor
public final class WebKitNotifications {
	/// What Notification Center shows.
	public struct Content: Equatable, Sendable {
		public var identifier: String
		public var title: String

		/// The site, as Chromium names it under the title.
		public var subtitle: String
		public var body: String
		public var isSilent: Bool

		/// The site's origin, `scheme://host[:port]`.
		public var origin: String

		public init(
			identifier: String,
			title: String,
			subtitle: String,
			body: String,
			isSilent: Bool,
			origin: String
		) {
			self.identifier = identifier
			self.title = title
			self.subtitle = subtitle
			self.body = body
			self.isSilent = isSilent
			self.origin = origin
		}
	}

	/// A notification a page showed, by its Notification Center identifier.
	internal struct Shown: Equatable, Sendable {
		internal var tabID: Tab.ID
		internal var profileID: Profile.ID
		internal var isPrivate: Bool
		internal var origin: String

		/// The shim's identifier for its `Notification` object.
		internal var pageID: String

		/// The page's document then: a click after it changed finds the page gone.
		internal var document: UInt64
	}

	/// Every identifier starts with this, so a click on one is told apart from Chromium's.
	nonisolated public static let identifierPrefix: String = "arx-webkit-notification:"

	/// How many notifications are kept for their clicks; the oldest go first.
	private static let limit: Int = 200

	/// Posts one; false when macOS doesn't let Arx post or the request failed.
	public var post: @MainActor (Content) async -> Bool

	/// Takes notifications off Notification Center.
	public var remove: @MainActor ([String]) -> Void

	/// A click on one of them.
	internal var onClick: (@MainActor (Shown) -> Void)?

	private var shown: [String: Shown] = [:]
	private var order: [String] = []

	public init(
		post: @escaping @MainActor (Content) async -> Bool,
		remove: @escaping @MainActor ([String]) -> Void
	) {
		self.post = post
		self.remove = remove
	}

	/// Notification Center, through `UNUserNotificationCenter`, touched only when a page first
	/// shows one (a test runner has no bundle to post from).
	public static func live() -> WebKitNotifications {
		let notifications = WebKitNotifications(post: { _ in false }, remove: { _ in })
		notifications.post = { [weak notifications] content in
			let center = UNUserNotificationCenter.current()
			WebKitNotificationDelegate.shared.install(on: center, for: notifications)
			return await WebKitNotificationDelegate.post(content, on: center)
		}
		notifications.remove = { identifiers in
			UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
		}
		return notifications
	}

	/// Shows a page's notification. A page's `tag` replaces its site's earlier one with the same
	/// tag, as the web's notifications do.
	internal func show(
		title: String,
		body: String,
		tag: String,
		isSilent: Bool,
		pageID: String,
		from shown: Shown
	) async -> Bool {
		let identifier = tag.isEmpty
		? Self.identifierPrefix + UUID().uuidString
		: Self.identifierPrefix + "\(shown.profileID.rawValue.uuidString):\(shown.origin):\(tag)"
		let subtitle = URL(string: shown.origin).flatMap { url in
			url.host(percentEncoded: false).map { host in url.port.map { "\(host):\($0)" } ?? host }
		} ?? shown.origin
		let content = Content(
			identifier: identifier,
			title: title,
			subtitle: subtitle,
			body: body,
			isSilent: isSilent,
			origin: shown.origin
		)
		var shown = shown
		shown.pageID = pageID
		keep(shown, as: identifier)
		guard await post(content) else {
			forget(identifier)
			return false
		}
		return true
	}

	/// The page closed its notification with `close()`.
	internal func close(
		pageID: String,
		in tabID: Tab.ID
	) {
		let identifiers = shown.filter { $0.value.tabID == tabID && $0.value.pageID == pageID }.map(\.key)
		guard !identifiers.isEmpty else { return }
		for identifier in identifiers { forget(identifier) }
		remove(identifiers)
	}

	/// The person clicked the notification with `identifier` in Notification Center.
	public func clicked(_ identifier: String) {
		guard let shown = shown[identifier] else { return }
		onClick?(shown)
	}

	/// What a page showed under `identifier`, for tests and the app smoke.
	internal func shownNotification(_ identifier: String) -> Shown? {
		shown[identifier]
	}

	private func keep(
		_ notification: Shown,
		as identifier: String
	) {
		if shown.updateValue(notification, forKey: identifier) == nil { order.append(identifier) }
		while order.count > Self.limit { shown[order.removeFirst()] = nil }
	}

	private func forget(_ identifier: String) {
		shown[identifier] = nil
		order.removeAll { $0 == identifier }
	}
}

/// Notification Center's delegate for WebKit pages' notifications, put in front of Chromium's.
///
/// Chromium's notification service (DEV-885) is `UNUserNotificationCenter`'s delegate, and it
/// takes only its own notifications. This one answers for Arx's WebKit notifications and hands
/// everything else to the delegate it found. Chromium sets its delegate when its service starts, so
/// this is put back in front before each WebKit notification posts.
private final class WebKitNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
	internal static let shared: WebKitNotificationDelegate = .init()

	/// Set on the main thread before a post; read on Notification Center's queue.
	nonisolated(unsafe) private weak var next: (any UNUserNotificationCenterDelegate)?
	nonisolated(unsafe) private weak var notifications: WebKitNotifications?

	@MainActor
	internal func install(
		on center: UNUserNotificationCenter,
		for notifications: WebKitNotifications?
	) {
		self.notifications = notifications
		guard center.delegate !== self else { return }

		next = center.delegate
		center.delegate = self
	}

	@MainActor
	internal static func post(
		_ content: WebKitNotifications.Content,
		on center: UNUserNotificationCenter
	) async -> Bool {
		let settings = await center.notificationSettings()
		switch settings.authorizationStatus {
		case .notDetermined:
			guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }

		case .denied:
			return false

		default:
			break
		}

		let notification = UNMutableNotificationContent()
		notification.title = content.title
		notification.subtitle = content.subtitle
		notification.body = content.body
		notification.sound = content.isSilent ? nil : .default
		notification.threadIdentifier = content.origin
		notification.userInfo = ["arx.webkit.origin": content.origin]
		let request = UNNotificationRequest(identifier: content.identifier, content: notification, trigger: nil)
		do {
			try await center.add(request)
			return true
		} catch {
			return false
		}
	}

	private static func isOurs(_ notification: UNNotification) -> Bool {
		notification.request.identifier.hasPrefix(WebKitNotifications.identifierPrefix)
	}

	internal func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		willPresent notification: UNNotification,
		withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
	) {
		guard Self.isOurs(notification) else {
			guard let next, next.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:)))
			else { return completionHandler([.banner, .list, .sound]) }
			return next.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler) ?? ()
		}
		let silent = notification.request.content.sound == nil
		completionHandler(silent ? [.banner, .list] : [.banner, .list, .sound])
	}

	internal func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		didReceive response: UNNotificationResponse,
		withCompletionHandler completionHandler: @escaping @Sendable () -> Void
	) {
		guard Self.isOurs(response.notification) else {
			guard let next, next.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:)))
			else { return completionHandler() }
			return next.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler) ?? ()
		}
		let identifier = response.notification.request.identifier
		let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
		Task { @MainActor [weak self] in
			if clicked { self?.notifications?.clicked(identifier) }
			completionHandler()
		}
	}

	internal func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		openSettingsFor notification: UNNotification?
	) {
		next?.userNotificationCenter?(center, openSettingsFor: notification)
	}
}
