import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit

/// Camera, microphone and pop-ups on WebKit pages (DEV-1362), and location, notifications and the
/// clipboard through the page's site-access shim, from the profile's site settings, the same ones
/// Chromium pages follow, with Arx's own permission prompt for a site set to ask.
///
/// An ordinary profile's answer to the prompt is written back to its site settings, as
/// Chromium's prompt writes it. A private window's profile has no site settings of its own: it
/// takes the blocks of the profile that opened it, asks for the rest, and remembers its answers
/// only until the window's profile is released, as an Incognito window does.
@MainActor
internal final class WebKitSitePermissions {
	/// One page's request for the camera, the microphone or both, or for location, notifications
	/// or the clipboard.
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

	/// Moves on with each change to a profile's settings, so a read that started before it is
	/// read again rather than kept.
	private var settingsGenerations: [Profile.ID: UInt64] = [:]
	private var pending: [Tab.ID: Pending] = [:]
	private var lastToken: UInt64 = 0

	/// The origin each tab's page shows, and a number that moves on whenever it changes or the
	/// tab's page goes, so a request that waited for the settings is dropped when its document has.
	private var shownOrigins: [Tab.ID: String] = [:]
	private var documents: [Tab.ID: UInt64] = [:]

	/// The origins each tab's page was granted the camera or microphone for, so a site blocked
	/// later stops capturing, a frame's as well as the page's.
	private var grants: [Tab.ID: [SitePermission: Set<String>]] = [:]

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

		let task = Task { [weak self] in await self?.load(profile) }
		reading[profile] = task
		return await task.value
	}

	/// Reads the profile's settings until no change arrived during the read. The read is over
	/// before it reports them, so a change that `onChange` brings about is read again.
	private func load(_ profile: Profile.ID) async -> SiteSettings? {
		while true {
			let generation = settingsGenerations[profile, default: 0]
			let listing = await read(profile)
			guard settingsGenerations[profile, default: 0] == generation else { continue }
			reading[profile] = nil
			if let listing { store(listing, for: profile) }
			return listing
		}
	}

	/// The profile's site settings changed somewhere (Settings, the site menu, automation, a
	/// Chromium page's prompt): read them again when they were read before or are being read.
	internal func settingsChanged(for profile: Profile.ID) {
		guard settings[profile] != nil || reading[profile] != nil else { return }
		settingsGenerations[profile, default: 0] &+= 1
		settings[profile] = nil
		if reading[profile] == nil {
			Task { [weak self] in _ = await self?.siteSettings(for: profile) }
		}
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

	/// Whether the site settings now block `permission` for an origin the tab's page was granted
	/// it for, the page's own or a frame's, so a page capturing when they change stops.
	internal func revokes(
		_ permission: SitePermission,
		in tabID: Tab.ID,
		profile: Profile.ID,
		settingsProfile: Profile.ID?,
		isPrivate: Bool
	) -> Bool {
		let listing = settings[settingsProfile ?? profile]
		return grants[tabID]?[permission, default: []].contains { origin in
			if isPrivate, sessionRules[profile]?[origin]?[permission] == .block { return true }
			guard let listing else { return false }
			return Self.setting(for: permission, origin: origin, in: listing) == .block
		} ?? false
	}

	/// The answer to a page's request: the site's settings when they allow or block, and the
	/// person's answer to Arx's prompt when they ask.
	internal func decide(_ request: Request) async -> Bool {
		guard !request.permissions.isEmpty else { return false }

		let document = documents[request.tabID, default: 0]
		let listing = await siteSettings(for: request.settingsProfileID ?? request.profileID)

		// The page left, or the tab closed, while the settings were read.
		guard document == documents[request.tabID, default: 0] else { return false }
		var asked: [SitePermission] = []
		for permission in request.permissions {
			let setting = setting(for: permission, request: request, listing: listing)
			switch setting {
			case .block: return false
			case .allow: continue
			case .ask: asked.append(permission)
			}
		}
		guard !asked.isEmpty else { return grant(request) }

		let decision = await prompt(request, asking: asked)
		switch decision {
		case .allow:
			await remember(.allow, for: asked, request: request)
			return await grantIfStillAllowed(request, document: document)

		case .allowOnce:
			return await grantIfStillAllowed(request, document: document)

		case .block:
			await remember(.block, for: asked, request: request)
			return false

		case .dismiss:
			return false
		}
	}

	/// What a page's `permissions.query()` and `Notification.permission` say, without asking:
	/// granted when the settings allow every permission or the page was already granted it,
	/// denied when they block one, and prompt otherwise.
	internal func state(_ request: Request) async -> WebKitSiteAccessState {
		guard !request.permissions.isEmpty else { return .denied }

		let listing = await siteSettings(for: request.settingsProfileID ?? request.profileID)
		var state: WebKitSiteAccessState = .granted
		for permission in request.permissions {
			switch setting(for: permission, request: request, listing: listing) {
			case .block:
				return .denied

			case .allow:
				continue

			case .ask:
				if grants[request.tabID]?[permission]?.contains(request.origin) != true { state = .prompt }
			}
		}
		return state
	}

	/// A shim's request (location, notifications, the clipboard): what the page was already
	/// granted holds for the rest of its document, Allow this time included, and anything else
	/// is decided as `decide` does. The answer says whether the site now blocks it, which
	/// `Notification.requestPermission()` tells apart from a dismissed prompt.
	internal func access(_ request: Request) async -> WebKitSiteAccessState {
		switch await state(request) {
		case .granted:
			_ = grant(request)
			return .granted

		case .denied:
			return .denied

		case .prompt:
			guard await decide(request) else {
				return await state(request) == .denied ? .denied : .prompt
			}
			return .granted
		}
	}

	/// Grants a request the person allowed, unless its page went or the settings blocked one of
	/// its permissions while the prompt waited (Allow can't override a managed Block).
	private func grantIfStillAllowed(
		_ request: Request,
		document: UInt64
	) async -> Bool {
		let listing = await siteSettings(for: request.settingsProfileID ?? request.profileID)
		guard document == documents[request.tabID, default: 0] else { return false }
		for permission in request.permissions where setting(for: permission, request: request, listing: listing) == .block {
			return false
		}
		return grant(request)
	}

	/// Notes what the page was granted, for the site settings to take back, and grants it.
	private func grant(_ request: Request) -> Bool {
		for permission in request.permissions {
			grants[request.tabID, default: [:]][permission, default: []].insert(request.origin)
		}
		return true
	}

	/// What decides `permission` for the request: the site settings, and for a private window its
	/// opener's blocks first, then its own answers.
	private func setting(
		for permission: SitePermission,
		request: Request,
		listing: SiteSettings?
	) -> SitePermissionSetting {
		let inherited = listing.map { Self.setting(for: permission, origin: request.origin, in: $0) }
		guard request.isPrivate else { return inherited ?? .ask }

		// A private window takes its opener's blocks, never its grants.
		if inherited == .block { return .block }
		return sessionRules[request.profileID]?[request.origin]?[permission] ?? .ask
	}

	/// As Chromium decides: a managed site rule, then a managed default, then the site's own
	/// rule, the profile's default, and Chromium's own default: ask, and for pop-ups block.
	internal static func setting(
		for permission: SitePermission,
		origin: String,
		in listing: SiteSettings
	) -> SitePermissionSetting {
		let rule = listing.rule(for: permission, origin: origin)
		let profileDefault = listing.defaultSetting(for: permission)
		if let rule, rule.isManaged { return rule.setting }
		if let profileDefault, profileDefault.isManaged { return profileDefault.setting }
		return rule?.setting ?? profileDefault?.setting ?? (permission == .popups ? .block : .ask)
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

			// Newer than any read still running.
			settingsGenerations[request.profileID, default: 0] &+= 1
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
		let names = permissions.map(Self.engineName)

		// Chromium offers Allow this time for location, the camera and the microphone, not for
		// notifications or the clipboard.
		let allowOnce = !permissions.contains(.notifications) && !permissions.contains(.clipboard)
		let prompt = BrowserPagePermissionPrompt(
			token: token,
			variant: .ask,
			requestingOrigin: request.origin,
			embeddingOrigin: request.embedder,
			permissions: names,
			fragments: names,
			allowOnce: allowOnce,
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

	/// The tab's page went: it closed or left WebKit. Its prompt is dismissed, a request still
	/// reading the settings is dropped, and what it was granted is forgotten.
	internal func withdraw(_ tabID: Tab.ID) {
		documents[tabID, default: 0] &+= 1
		shownOrigins[tabID] = nil
		grants[tabID] = nil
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

	/// The tab's page now shows `url`: on another origin, a prompt or request for the one it left
	/// goes, and so do its grants.
	internal func pageShows(
		_ url: URL?,
		in tabID: Tab.ID
	) {
		let origin = url.flatMap(Self.origin(of:))
		if shownOrigins[tabID] != origin {
			shownOrigins[tabID] = origin
			documents[tabID, default: 0] &+= 1
			grants[tabID] = nil
		}
		guard let waiting = pending[tabID], origin != waiting.request.pageOrigin else { return }
		withdraw(tabID, announces: true)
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

	/// The engine's name for a permission in a prompt (ABI56), which the app reads: location is
	/// `geolocation` there.
	internal static func engineName(_ permission: SitePermission) -> String {
		permission == .location ? "geolocation" : permission.rawValue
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

/// What a site may do with one permission now, as the web's Permissions API says it.
internal enum WebKitSiteAccessState: String, Equatable, Sendable {
	case granted
	case denied
	case prompt
}
