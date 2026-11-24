import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit

/// Camera, microphone and pop-ups on WebKit pages (DEV-1362), from the profile's site settings,
/// the same ones Chromium pages follow, with Arx's own permission prompt for a site set to ask.
///
/// An ordinary profile's answer to the prompt is written back to its site settings, as
/// Chromium's prompt writes it. A private window's profile has no site settings of its own: it
/// takes the blocks of the profile that opened it, asks for the rest, and remembers its answers
/// only until the window's profile is released, as an Incognito window does.
@MainActor
internal final class WebKitSitePermissions {
	/// One page's request for the camera, the microphone or both.
	internal struct Request: Equatable, Sendable {
		internal var tabID: Tab.ID
		internal var profileID: Profile.ID

		/// The ordinary profile whose site settings a private page follows; nil for an ordinary page.
		internal var settingsProfileID: Profile.ID?
		internal var isPrivate: Bool

		/// The requesting frame's origin, `scheme://host[:port]`, which the site setting is for.
		internal var origin: String

		/// The page's own origin when a frame of another site asks.
		internal var embedder: String?

		/// The page's address when it asked: a prompt still waiting when the page leaves its
		/// origin is withdrawn.
		internal var pageOrigin: String?
		internal var permissions: [SitePermission]
	}

	private struct Pending {
		internal var request: Request
		internal var prompt: BrowserPagePermissionPrompt
		internal var asked: [SitePermission]
		internal var continuation: CheckedContinuation<BrowserPagePermissionDecision, Never>
	}

	/// A profile's site settings; nil when it has none (a private profile) or they can't be read.
	internal var read: @MainActor (Profile.ID) async -> SiteSettings?

	/// Applies one change to a profile's site settings and returns them fresh; nil when it failed.
	internal var write: @MainActor (Profile.ID, SiteSettingsEdit) async -> SiteSettings?

	/// The tab's prompt changed: a new token to show, or 0 when it went away.
	internal var onPrompt: (@MainActor (Tab.ID, UInt64) -> Void)?

	/// A profile's site settings arrived or changed, so its open pages apply them again.
	internal var onChange: (@MainActor (Profile.ID) -> Void)?

	private var settings: [Profile.ID: SiteSettings] = [:]
	private var reading: [Profile.ID: Task<SiteSettings?, Never>] = [:]
	private var pending: [Tab.ID: Pending] = [:]
	private var lastToken: UInt64 = 0

	/// Each private profile's answers, by origin, while its window lasts.
	private var sessionRules: [Profile.ID: [String: [SitePermission: SitePermissionSetting]]] = [:]

	internal init(
		read: @escaping @MainActor (Profile.ID) async -> SiteSettings?,
		write: @escaping @MainActor (Profile.ID, SiteSettingsEdit) async -> SiteSettings?
	) {
		self.read = read
		self.write = write
	}

	// MARK: - Site settings

	/// The profile's site settings, read once and kept until they change.
	internal func siteSettings(for profile: Profile.ID) async -> SiteSettings? {
		if let cached = settings[profile] { return cached }
		if let task = reading[profile] { return await task.value }

		let task = Task { [read] in await read(profile) }
		reading[profile] = task
		let listing = await task.value
		reading[profile] = nil
		if let listing { store(listing, for: profile) }
		return listing
	}

	/// The profile's site settings changed somewhere (Settings, the site menu, automation, a
	/// Chromium page's prompt): read them again when they were read before.
	internal func settingsChanged(for profile: Profile.ID) {
		guard settings[profile] != nil else { return }
		settings[profile] = nil
		Task { [weak self] in _ = await self?.siteSettings(for: profile) }
	}

	private func store(
		_ listing: SiteSettings,
		for profile: Profile.ID
	) {
		let changed = settings[profile] != listing
		settings[profile] = listing
		if changed { onChange?(profile) }
	}

	/// The cached settings, or nil after starting a read that reports through `onChange`.
	private func cachedSettings(for profile: Profile.ID) -> SiteSettings? {
		if let cached = settings[profile] { return cached }
		if reading[profile] == nil {
			Task { [weak self] in _ = await self?.siteSettings(for: profile) }
		}
		return nil
	}

	// MARK: - Pop-ups

	/// Whether a page at `url` may open windows without a click, as the pop-ups site setting
	/// says. Blocked, Chromium's default too, still lets a click open one, as WebKit does on its
	/// own. False until the profile's settings are read; `onChange` says when they are.
	internal func allowsPopups(
		at url: URL?,
		profile: Profile.ID,
		settingsProfile: Profile.ID?
	) -> Bool {
		guard
			let url,
			let origin = Self.origin(of: url),
			let listing = cachedSettings(for: settingsProfile ?? profile)
		else { return false }

		// A private window follows its opener's pop-up setting whole: it isn't a permission it
		// could be asked for.
		return Self.setting(for: .popups, origin: origin, in: listing) == .allow
	}

	// MARK: - Camera and microphone

	/// Whether the site settings now block `permission` for a page at `url`, so a page capturing
	/// when they change stops.
	internal func blocks(
		_ permission: SitePermission,
		at url: URL?,
		profile: Profile.ID,
		settingsProfile: Profile.ID?,
		isPrivate: Bool
	) -> Bool {
		guard let url, let origin = Self.origin(of: url) else { return false }
		if isPrivate, sessionRules[profile]?[origin]?[permission] == .block { return true }
		guard let listing = settings[settingsProfile ?? profile] else { return false }
		return Self.setting(for: permission, origin: origin, in: listing) == .block
	}

	/// The answer to a page's request: the site's settings when they allow or block, and the
	/// person's answer to Arx's prompt when they ask.
	internal func decide(_ request: Request) async -> Bool {
		guard !request.permissions.isEmpty else { return false }

		let listing = await siteSettings(for: request.settingsProfileID ?? request.profileID)
		var asked: [SitePermission] = []
		for permission in request.permissions {
			let setting = setting(for: permission, request: request, listing: listing)
			switch setting {
			case .block: return false
			case .allow: continue
			case .ask: asked.append(permission)
			}
		}
		guard !asked.isEmpty else { return true }

		let decision = await prompt(request, asking: asked)
		switch decision {
		case .allow:
			await remember(.allow, for: asked, request: request)
			return true

		case .allowOnce:
			return true

		case .block:
			await remember(.block, for: asked, request: request)
			return false

		case .dismiss:
			return false
		}
	}

	/// What decides `permission` for the request: a private window's own answer first, then the
	/// site settings it follows.
	private func setting(
		for permission: SitePermission,
		request: Request,
		listing: SiteSettings?
	) -> SitePermissionSetting {
		if request.isPrivate, let answer = sessionRules[request.profileID]?[request.origin]?[permission] {
			return answer
		}
		guard let listing else { return .ask }

		let setting = Self.setting(for: permission, origin: request.origin, in: listing)

		// A private window takes its opener's blocks, never its grants.
		if request.isPrivate, setting == .allow { return .ask }
		return setting
	}

	/// The site's rule, then the profile's default, then Chromium's own default: ask, and for
	/// pop-ups block.
	internal static func setting(
		for permission: SitePermission,
		origin: String,
		in listing: SiteSettings
	) -> SitePermissionSetting {
		listing.rule(for: permission, origin: origin)?.setting
		?? listing.defaultSetting(for: permission)?.setting
		?? (permission == .popups ? .block : .ask)
	}

	private func remember(
		_ setting: SitePermissionSetting,
		for permissions: [SitePermission],
		request: Request
	) async {
		if request.isPrivate {
			for permission in permissions {
				sessionRules[request.profileID, default: [:]][request.origin, default: [:]][permission] = setting
			}
			return
		}
		for permission in permissions {
			guard let listing = await write(request.profileID, .setPermission(origin: request.origin, permission, setting))
			else { continue }
			store(listing, for: request.profileID)
		}
	}

	// MARK: - Prompts

	private func prompt(
		_ request: Request,
		asking permissions: [SitePermission]
	) async -> BrowserPagePermissionDecision {
		// A tab has one prompt at a time: a newer request withdraws the older one.
		withdraw(request.tabID, announces: false)
		lastToken &+= 1
		let token = lastToken
		let names = permissions.map(\.rawValue)
		let prompt = BrowserPagePermissionPrompt(
			token: token,
			variant: .ask,
			requestingOrigin: request.origin,
			embeddingOrigin: request.embedder,
			permissions: names,
			fragments: names,
			allowOnce: true,
			location: nil,
			quiet: false
		)
		return await withCheckedContinuation { continuation in
			pending[request.tabID] = .init(
				request: request,
				prompt: prompt,
				asked: permissions,
				continuation: continuation
			)
			onPrompt?(request.tabID, token)
		}
	}

	/// The tab's prompt for `token`, while it's waiting.
	internal func prompt(
		_ tabID: Tab.ID,
		token: UInt64
	) -> BrowserPagePermissionPrompt? {
		guard let pending = pending[tabID], pending.prompt.token == token else { return nil }
		return pending.prompt
	}

	/// The person answered the prompt for `token`; stale when it's gone.
	internal func answer(
		_ tabID: Tab.ID,
		token: UInt64,
		decision: BrowserPagePermissionDecision
	) -> BrowserPageDialogAnswer {
		guard let waiting = pending[tabID], waiting.prompt.token == token else { return .stale }
		pending[tabID] = nil
		waiting.continuation.resume(returning: decision)
		return .answered
	}

	/// Dismisses the tab's prompt, which the page then doesn't get: the tab closed, left WebKit,
	/// or another request took its place.
	internal func withdraw(_ tabID: Tab.ID) {
		withdraw(tabID, announces: true)
	}

	private func withdraw(
		_ tabID: Tab.ID,
		announces: Bool
	) {
		guard let waiting = pending.removeValue(forKey: tabID) else { return }
		waiting.continuation.resume(returning: .dismiss)
		if announces { onPrompt?(tabID, 0) }
	}

	/// The tab's page now shows `url`: a prompt for another origin goes.
	internal func pageShows(
		_ url: URL?,
		in tabID: Tab.ID
	) {
		guard let waiting = pending[tabID] else { return }
		let origin = url.flatMap(Self.origin(of:))
		guard origin != waiting.request.pageOrigin else { return }
		withdraw(tabID)
	}

	/// A private window's profile was released: its answers go with it.
	internal func endPrivateSession(_ profile: Profile.ID) {
		sessionRules[profile] = nil
	}

	// MARK: - Origins

	/// `scheme://host[:port]` for an http(s) address, as site settings list it; nil otherwise.
	internal static func origin(of url: URL) -> String? {
		guard let scheme = url.scheme, let host = url.host(percentEncoded: true) else { return nil }
		let port = url.port.map { ":\($0)" } ?? ""
		return SiteSettings.origin("\(scheme)://\(host)\(port)")
	}

	/// The same for a WebKit security origin; WebKit reports 0 for a scheme's default port.
	internal static func origin(of origin: WKSecurityOrigin) -> String? {
		guard !origin.host.isEmpty else { return nil }
		let port = origin.port == 0 ? "" : ":\(origin.port)"
		return SiteSettings.origin("\(origin.protocol)://\(origin.host)\(port)")
	}

	/// Arx's names for what WebKit asks for.
	internal static func permissions(_ type: WKMediaCaptureType) -> [SitePermission] {
		switch type {
		case .camera: [.camera]
		case .microphone: [.microphone]
		case .cameraAndMicrophone: [.camera, .microphone]
		@unknown default: []
		}
	}
}
