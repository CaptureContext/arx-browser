import BrowserCore
import BrowserEngineClient
import Foundation

/// Where WebKit pages' positions come from, where their notifications go, and what a click on one
/// shows. The app connects the clicks; tests and the app smoke replace the location and
/// Notification Center.
@MainActor
public final class WebKitSiteAccess {
	/// Core Location, unless replaced.
	public var location: WebKitLocation

	public let notifications: WebKitNotifications

	/// A click on a WebKit page's notification while its page is open: the app shows the tab, as
	/// for a Chromium page's `window.focus()` in its `onclick` (DEV-885).
	public var onNotificationActivation: (@MainActor (Tab.ID) -> Void)?

	/// A click on one whose page is gone: the app opens the site in its profile, as for a Chromium
	/// page's notification that outlived its page.
	public var onNotificationClick: (@MainActor (BrowserNotificationClick) -> Void)?

	public init(
		location: WebKitLocation = .live,
		notifications: WebKitNotifications = .live()
	) {
		self.location = location
		self.notifications = notifications
	}
}

// MARK: - Location, notifications and the clipboard (DEV-1374)

extension PageEngineRouter {
	/// Clicks on WebKit pages' notifications reach their page, or the app when it's gone.
	internal func observeSiteAccess() {
		siteAccess.notifications.onClick = { [weak self] shown in self?.notificationClicked(shown) }
	}

	/// A WebKit page's location, notifications and clipboard reads follow its profile's site
	/// settings, a private page's its opener's blocks, as its camera and microphone do. A private
	/// page never shows notifications, as an Incognito window doesn't.
	internal func connectSiteAccess(
		_ page: WebKitPage,
		tab: Tab,
		isPrivate: Bool,
		settingsProfile: Profile.ID?
	) {
		page.sitePermission = { [weak self, weak page] permission, origin, asks in
			guard let self, let page else { return .denied }
			if isPrivate, permission == .notifications { return .denied }

			let pageOrigin = page.webView.url.flatMap(WebKitSitePermissions.origin(of:))
			let request = WebKitSitePermissions.Request(
				tabID: tab.id,
				profileID: tab.profileID,
				settingsProfileID: settingsProfile,
				isPrivate: isPrivate,
				origin: origin,
				embedder: nil,
				pageOrigin: pageOrigin,
				permissions: [permission]
			)
			return asks ? await self.sitePermissions.access(request) : await self.sitePermissions.state(request)
		}
		page.locate = { [weak self] precise, maximumAge throws(WebKitLocationFailure) in
			guard let self else { throw .unavailable }
			return try await self.siteAccess.location.locate(precise, maximumAge)
		}
		page.notify = { [weak self, weak page] notification in
			guard let self, let page else { return false }
			return await self.siteAccess.notifications.show(
				title: notification.title,
				body: notification.body,
				tag: notification.tag,
				isSilent: notification.isSilent,
				pageID: notification.id,
				from: .init(
					tabID: tab.id,
					profileID: tab.profileID,
					isPrivate: isPrivate,
					origin: notification.origin,
					pageID: notification.id,
					document: page.siteAccessDocument
				)
			)
		}
		page.closeNotification = { [weak self] id in
			self?.siteAccess.notifications.close(pageID: id, in: tab.id)
		}
	}

	/// The notification's page still shows the document that made it: its `click` fires and the
	/// app shows the tab. Otherwise the app opens the site.
	private func notificationClicked(_ shown: WebKitNotifications.Shown) {
		if
			engine(shown.tabID) == .webKit,
			let page = pages.page(shown.tabID),
			page.siteAccessDocument == shown.document
		{
			page.notificationClicked(shown.pageID)
			siteAccess.onNotificationActivation?(shown.tabID)
			return
		}
		guard !shown.isPrivate, let origin = URL(string: shown.origin) else { return }

		siteAccess.onNotificationClick?(.init(
			profileID: shown.profileID,
			origin: origin,
			isPersistent: false,
			isHandled: false,
			pageIsGone: true
		))
	}
}
