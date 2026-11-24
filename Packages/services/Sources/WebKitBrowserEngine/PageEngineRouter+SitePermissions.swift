import BrowserCore
import Foundation
import WebKit

// MARK: - Site permissions (DEV-1362)

extension PageEngineRouter {
	/// Reads the profiles' site settings again whenever they change, and has open WebKit pages
	/// follow them: pop-ups at once, and a camera or microphone the site now blocks stops.
	internal func observeSiteSettings() {
		sitePermissions.onPrompt = { [weak self] id, token in self?.onPagePermissionPrompt?(id, token) }
		sitePermissions.onChange = { [weak self] profile in self?.siteSettingsChanged(profile) }
		let changes = chromiumSiteSettingsChanges()
		Task { [weak self] in
			for await profile in changes {
				guard let self else { return }
				self.sitePermissions.settingsChanged(for: profile)
			}
		}
	}

	/// A WebKit page's camera, microphone and pop-ups follow its profile's site settings; a private
	/// page's follow the profile that opened its window.
	internal func connectSitePermissions(
		_ page: WebKitPage,
		tab: Tab,
		isPrivate: Bool
	) {
		let settingsProfile = settingsProfile(for: tab.profileID, isPrivate: isPrivate)
		page.mediaCapture = { [weak self, weak page] origin, frame, type in
			guard let self, let page else { return false }
			guard
				let requesting = WebKitSitePermissions.origin(of: frame.securityOrigin)
				?? WebKitSitePermissions.origin(of: origin)
			else { return false }

			let embedder = WebKitSitePermissions.origin(of: origin)
			let request = WebKitSitePermissions.Request(
				tabID: tab.id,
				profileID: tab.profileID,
				settingsProfileID: settingsProfile,
				isPrivate: isPrivate,
				origin: requesting,
				embedder: embedder == requesting ? nil : embedder,
				pageOrigin: page.webView.url.flatMap(WebKitSitePermissions.origin(of:)),
				permissions: WebKitSitePermissions.permissions(type)
			)
			return await self.sitePermissions.decide(request)
		}
		page.allowsPopups = { [weak self] url in
			self?.sitePermissions.allowsPopups(at: url, profile: tab.profileID, settingsProfile: settingsProfile) ?? false
		}
	}

	/// The ordinary profile a private page's site settings come from: the one that opened its
	/// window. Nil for an ordinary page, which uses its own.
	private func settingsProfile(
		for profile: Profile.ID,
		isPrivate: Bool
	) -> Profile.ID? {
		isPrivate ? privateOpener(of: profile) : nil
	}

	private func siteSettingsChanged(_ profile: Profile.ID) {
		for id in pages.tabIDs {
			guard let page = pages.page(id) else { continue }
			let isPrivate = page.isPrivate
			let settingsProfile = settingsProfile(for: page.profileID, isPrivate: isPrivate)
			guard page.profileID == profile || settingsProfile == profile else { continue }

			page.applyPopupSetting()
			let url = page.webView.url
			if
				page.webView.cameraCaptureState != .none,
				sitePermissions.blocks(.camera, at: url, profile: page.profileID, settingsProfile: settingsProfile, isPrivate: isPrivate)
			{
				page.webView.setCameraCaptureState(.none, completionHandler: nil)
			}
			if
				page.webView.microphoneCaptureState != .none,
				sitePermissions.blocks(.microphone, at: url, profile: page.profileID, settingsProfile: settingsProfile, isPrivate: isPrivate)
			{
				page.webView.setMicrophoneCaptureState(.none, completionHandler: nil)
			}
		}
	}
}
