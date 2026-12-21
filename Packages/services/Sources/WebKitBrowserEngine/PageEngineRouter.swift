import AppKit
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import OSLog
import WebKit

/// Shows each tab in Chromium or WebKit (DEV-877) behind the app's one engine client.
///
/// A tab opens in WebKit when its address is on Settings › Advanced › WebKit's list, and moves
/// there when it's typed or followed to a listed site, chosen in the site menu or accepted from
/// the fallback prompt. Moving closes the tab's Chromium page, so nothing reaches a document
/// the tab no longer shows; Back from WebKit's first entry opens the Chromium page's address
/// again. Every other client call goes to Chromium, which has no page for a WebKit tab.
///
/// A Chromium page that reaches a listed site some other way (a link within the site, a
/// redirect, a script, Back and Forward) moves to WebKit once it shows the site's address or
/// asks for protected media there (DEV-1000). A page the router itself showed in Chromium at a
/// listed site stays there until it leaves that site.
@MainActor
public final class PageEngineRouter {
	private let chromium: BrowserEngineClient
	private let chromiumSurface: BrowserSurfaceClient
	public let pages: WebKitPages

	/// The current list and switch from Settings.
	public var preferences: @MainActor () -> WebKitPagePreferences = { .init() }

	/// Whether a listed site's page stays in Chromium for a profile (DEV-1519): Widevine plays its
	/// protected video there, or Arx asks once it fails. A private window asks for its opener.
	public var keepsInChromium: @MainActor (Profile.ID, URL) -> Bool = { _, _ in false }

	/// A site's cookies from Chromium's store for the profile, or from the tab's own Chromium
	/// page when it has one. Empty when they can't be read.
	public var siteCookies: @MainActor (Profile.ID, Tab.ID?, URL) async -> [HTTPCookie] = { _, _, _ in [] }

	/// How long a move waits for the cookies before loading without them.
	public var cookieTimeLimit: Duration = .seconds(2)

	/// A WebKit page asked for a new window. The app opens a tab, which `open` puts in WebKit.
	/// The flag is true when the page asked on its own, with no modifier key, middle button or
	/// popup size, so a Favorite's or pinned tab's link settings apply (DEV-1312).
	public var onNewTab: (@MainActor (Tab.ID, URL, Bool) -> Void)?

	/// A WebKit page that a script opened closed itself with `window.close()` (DEV-1365). The app
	/// handles it as a Chromium page's request: a Little Arx it shows closes.
	public var onPageCloseRequest: (@MainActor (Tab.ID) -> Void)?

	/// What a tab's WebKit page plays now, or nil when it stopped playing or the page went
	/// (DEV-1366), with the tab's profile and whether it's private. The app shows it among the
	/// media sources, as a Chromium page's media session.
	public var onPageMedia: (@MainActor (Tab.ID, Profile.ID, Bool, WebKitPageMedia?) -> Void)?

	/// A tab's WebKit page entered or left HTML full screen (#3), which fills the tab's window as
	/// a Chromium page's does (`ChromiumRuntime.onPageFullScreen`). Leaving is reported once
	/// more when the page closes or another document replaces it.
	public var onPageFullScreen: (@MainActor (Tab.ID, Bool) -> Void)?

	/// Tabs whose WebKit page last reported media, so its going away is reported once.
	internal var mediaTabs: Set<Tab.ID> = []

	/// A WebKit page's link for another app (DEV-857), as Chromium's `onExternalLink` hands the
	/// app a Chromium page's: the same App Links prompt takes both. True when the app took it.
	public var onExternalLink: (@MainActor @Sendable (BrowserExternalLink) -> Bool)?

	/// Each WebKit tab's latest offered link: its token and the document that asked, which
	/// `externalLinkIsCurrent` checks before the prompt acts.
	internal var externalLinks: [Tab.ID: (token: UInt64, document: UInt64)] = [:]
	internal var lastExternalLinkToken: UInt64 = 0

	/// A WebKit page's camera or microphone prompt for a tab (DEV-1362): its token, or 0 when it
	/// went away. The app shows it as it shows a Chromium page's and answers through the client.
	public var onPagePermissionPrompt: (@MainActor (Tab.ID, UInt64) -> Void)?

	/// WebKit pages' camera, microphone and pop-ups, from the profiles' site settings (DEV-1362).
	internal let sitePermissions: WebKitSitePermissions

	/// WebKit pages' positions, notifications and what a click on one shows.
	public let siteAccess: WebKitSiteAccess = .init()
	private var siteSettingsObservation: Task<Void, Never>?

	private var engines: [Tab.ID: PageEngine] = [:]

	/// Whether the engine switch moves a tab alone and holds it there (`ARX_ENGINE_HOT_SWAP`):
	/// set once, as the app makes the router. Off, nothing is pinned and the list routes every tab.
	public var swapsTabEngines: Bool = false

	/// Tabs held in one engine by the engine switch, whatever the list says.
	private var pins: TabEnginePins = .init()
	private var tabs: [Tab.ID: Tab] = [:]
	private var revisions: [Tab.ID: UInt64] = [:]

	/// Each tab's moves and navigations: a move that waited for cookies goes ahead only if
	/// nothing newer started meanwhile.
	private var generations: [Tab.ID: UInt64] = [:]

	/// The listed site each tab was shown in Chromium at, by Back or a move to Chromium: it
	/// stays in Chromium until it leaves that site (DEV-1000).
	private var keptInChromium: [Tab.ID: ChromiumKeeping] = [:]

	/// Tabs the router is moving to WebKit on its own, so later events don't start another move.
	private var followingListedSites: Set<Tab.ID> = []

	/// Each tab's move to WebKit under way, by the generation it started. While it's the newest
	/// operation on the tab, a report of the listed site follows it instead of starting a move of
	/// its own, which would take over, ask the page to close again and read the cookies again.
	private var movesToWebKit: [Tab.ID: UInt64] = [:]

	/// Each tab's whole history across its engines, from its first move between them (DEV-1293).
	private var timelines: [Tab.ID: SharedHistory.Timeline] = [:]

	/// Chromium pages reopening with their saved history, and where each goes once it reports.
	private var reopens: [Tab.ID: Reopen] = [:]

	/// The Chromium entry, by index, a page is stepping or navigating away from: until it leaves it,
	/// its reports don't move the tab's place in its history.
	private var stepping: [Tab.ID: Int] = [:]

	/// An address a reopened Chromium page goes on to once it has stepped to the entry at `index`.
	private var navigationsAfterStep: [Tab.ID: (index: Int, url: URL)] = [:]

	/// What each Chromium page's own swipe was last told: whether Back or Forward is the router's.
	private var sharedSwipes: [Tab.ID: (back: Bool, forward: Bool)] = [:]
	private var privateProfiles: Set<Profile.ID> = []

	/// The ordinary profile that opened each private window: its download folder and "Ask where
	/// to save" apply to the window's WebKit downloads too (DEV-729, DEV-1357).
	private var privateOpeners: [Profile.ID: Profile.ID] = [:]

	/// Addresses a WebKit page asked to open in a new tab; the next tab opening one goes to WebKit.
	private var inheritedWebKitURLs: [URL] = []

	/// Pop-ups' views WebKit made and already loads (DEV-1365), by the address they opened at: the
	/// next tab opening one adopts its view instead of loading the address again.
	private var pendingPopups: [(url: URL, profileID: Profile.ID, view: WebKitPageView, holder: PendingPopup)] = []

	/// How long a pop-up's view waits for its tab before it's let go.
	internal var popupAdoptionLimit: Duration = .seconds(30)
	private var hosts: [Tab.ID: WeakView] = [:]

	/// The WebKit pages kept drawing on stages (`stageWebKit`), one per stage view (DEV-1529).
	private var stagedWebKit: [ObjectIdentifier: (id: Tab.ID, stage: WeakView)] = [:]

	/// Every stage a WebKit page was put on: a page on one, staged or on its way off, draws out
	/// of sight.
	private var stageViews: [WeakView] = []

	/// WebKit pages rendering with no window at a size an agent chose, with the page each was set
	/// on (DEV-866, `PageEngineRouter+Viewports`).
	internal var webKitViewports: [Tab.ID: WebKitViewport] = [:]
	private var observers: [Tab.ID: [UUID: AsyncStream<BrowserNavigation>.Continuation]] = [:]
	private var forwarders: [Tab.ID: Task<Void, Never>] = [:]
	private var changeObservers: [UUID: AsyncStream<PageEngineChange>.Continuation] = [:]
	private var mediaObservers: [UUID: AsyncStream<ProtectedMediaRequest>.Continuation] = [:]

	/// Each profile's zoom levels from its site settings, for WebKit pages (DEV-1360).
	internal let siteZoom: WebKitSiteZoom

	public init(
		chromium: BrowserEngineClient,
		chromiumSurface: BrowserSurfaceClient,
		pages: WebKitPages
	) {
		self.chromium = chromium
		self.chromiumSurface = chromiumSurface
		self.pages = pages
		self.siteZoom = .init(
			read: { profile in
				guard chromium.siteSettingsAreAvailable() else { return nil }
				return try? await chromium.siteSettings(profile)
			},
			write: { profile, edit in
				guard chromium.siteSettingsAreAvailable() else { return nil }
				return try? await chromium.changeSiteSettings(profile, edit)
			},
			changes: { chromium.siteSettingsChanges() }
		)
		self.sitePermissions = .init(
			read: { [chromium] profile in try? await chromium.siteSettings(profile) },
			write: { [chromium] profile, edit in try? await chromium.changeSiteSettings(profile, edit) }
		)
		observeSiteSettings()

		// WebKit pages open at their site's zoom, and follow it as it changes (DEV-1360). A
		// private window's pages start from the zoom of the profile that opened it.
		pages.siteZoom = { [weak self] page, url in
			guard let self else { return nil }
			let opener = page.isPrivate ? self.privateOpeners[page.profileID] ?? page.profileID : nil
			return self.siteZoom.factor(page.profileID, opener: opener, for: url)
		}
		siteZoom.onChange = { [weak self] profile in
			guard let self else { return }
			self.pages.applySiteZoom { page in
				page.profileID == profile || (page.isPrivate && self.privateOpeners[page.profileID] == profile)
			}
		}

		// WebKit pages darken with their profile's sites, a private window's with its opener's
		// (DEV-1369), as Chromium's pages do.
		pages.darkPagesProfile = { [weak self] page in
			guard page.isPrivate else { return page.profileID }
			return self?.privateOpeners[page.profileID] ?? page.profileID
		}

		// WebKit pages' downloads follow Chromium's settings for the profile (DEV-1357).
		pages.downloads.settings = { [weak self, chromium] profile, isPrivate in
			let owner = isPrivate ? self?.privateOpeners[profile] ?? profile : profile
			return try? await chromium.downloadSettings(owner)
		}
	}

	// MARK: - Clients

	public var client: BrowserEngineClient {
		var client = chromium
		client.snapshot = { [self] id in snapshot(id) }
		client.open = { [self] tab in try await open(tab) }
		client.openAuthorized = { [self] tab, authorize in
			guard authorize() else { throw AutomationFailure.denied }
			try await open(tab, authorize: authorize)
		}
		client.command = { [self] id, command in try await self.command(id, command) }
		client.commandAuthorized = { [self] id, revision, command, authorize in
			guard engine(id) == .webKit else {
				// Back, Forward or the history list across the tab's history (DEV-1293), for the
				// session the caller saw.
				switch sharedMove(id, command) {
				case let .show(position):
					guard authorize() else { throw AutomationFailure.denied }
					guard chromium.snapshot(id)?.revision == revision else { throw AutomationFailure.staleTarget }

					// Still allowed, for the page the caller saw, once the move has waited.
					let stillAuthorized: @MainActor @Sendable () -> Bool = { [weak self] in
						authorize() && self?.chromium.snapshot(id)?.revision == revision
					}
					guard await showShared(id, at: position, authorize: stillAuthorized) else {
						try Task.checkCancellation()
						throw AutomationFailure.denied
					}
					return

				case let .chromium(entry):
					advance(id)
					return try await chromium.commandAuthorized(id, revision, entry, authorize)

				case .nowhere:
					guard authorize() else { throw AutomationFailure.denied }
					return

				case nil: break
				}
				if Self.navigates(command) { advance(id) }
				return try await chromium.commandAuthorized(id, revision, command, authorize)
			}

			// A WebKit page takes the history menu's and the toolbar's navigation, for the
			// session the caller saw; nothing that reads or acts inside the page.
			guard Self.navigates(command) || command == .stop
			else { throw BrowserEngineClient.Failure.unavailable }
			guard authorize() else { throw AutomationFailure.denied }
			guard revisions[id, default: 0] == revision else { throw AutomationFailure.staleTarget }
			try await self.command(id, command)
		}
		if let chromiumClose = chromium.closeAuthorized {
			client.closeAuthorized = { [self] id, revision, authorize, didClose in
				guard engine(id) == .webKit else {
					// The router forgets the tab with Chromium's disposal, before the caller hears of it.
					return try await chromiumClose(id, revision, authorize) { [self] in
						forget(id)
						didClose()
					}
				}
				guard authorize() else { throw AutomationFailure.denied }

				// The session the caller saw: a WebKit page that navigated since is another target.
				guard let revision, revisions[id, default: 0] == revision
				else { throw AutomationFailure.staleTarget }
				close(id)
				didClose()
				return true
			}
		}

		// A WebKit page is asked through a before-unload event of Arx's own, and shows the question
		// itself when it cancels (DEV-1361).
		client.permitsClosing = { [self] id in
			guard engine(id) == .webKit else { return await chromium.permitsClosing(id) }
			return await pages.page(id)?.permitsLeaving() ?? true
		}
		client.close = { [self] id in close(id) }
		client.events = { [self] id in events(id) }
		routeHideElement(&client)
		client.preparePrivateProfile = { [self] profile, opener in
			privateProfiles.insert(profile)
			privateOpeners[profile] = opener
			try chromium.preparePrivateProfile(profile, opener)
		}
		client.releasePrivateProfile = { [self] profile in
			chromium.releasePrivateProfile(profile)
			privateProfiles.remove(profile)
			privateOpeners[profile] = nil
			siteZoom.endPrivateProfile(profile)
			pages.releasePrivateProfile(profile)
			sitePermissions.endPrivateSession(profile)
		}
		client.unloadTab = { [self] id, reason in
			guard engine(id) == .webKit else { return chromium.unloadTab(id, reason) }

			// WebKit can't unload a page in place. With no window showing it, it stops playing
			// (DEV-1104).
			if
				reason == .windowClosed || reason == .windowClosedAnswered,
				let page = pages.page(id),
				page.webView.window == nil
			{
				page.webView.pauseAllMediaPlayback(completionHandler: nil)
			}
			return .kept
		}

		// WebKit pages never unload, so a closing window has nothing to ask them (DEV-1107): one
		// holding typed input stays loaded with it, and closing its tab or quitting asks (DEV-1361).
		client.tabHoldsUnsavedInput = { [self] id in
			engine(id) != .webKit && chromium.tabHoldsUnsavedInput(id)
		}

		// A WebKit page's link for another app is current while its page shows the document that
		// asked and it's the page's latest offer, as Chrome's source guard keeps a Chromium one.
		client.externalLinkIsCurrent = { [self] id, token in
			guard engine(id) == .webKit else { return chromium.externalLinkIsCurrent(id, token) }
			guard let page = pages.page(id), let offered = externalLinks[id] else { return false }

			return offered.token == token && offered.document == page.automationDocument
		}

		// WebKit's own picture in picture isn't the engine's; its paused media ends it (DEV-1128).
		client.endPictureInPicture = { [self] id in
			guard engine(id) != .webKit else { return }
			chromium.endPictureInPicture(id)
		}

		// A WebKit page has no selection call yet; its commands name the selection instead.
		client.pageSelection = { [self] id in
			engine(id) == .webKit ? nil : chromium.pageSelection(id)
		}
		client.pageZoom = { [self] id in
			engine(id) == .webKit ? pages.page(id)?.zoom : chromium.pageZoom(id)
		}
		client.setPageZoom = { [self] id, factor in
			guard engine(id) == .webKit else { return chromium.setPageZoom(id, factor) }
			guard let page = pages.page(id) else { return nil }

			// As Chromium's: the level is the site's, and 0 returns it to the default (DEV-1360).
			let level: Double? = factor == 0 ? nil : factor
			page.setZoom(level ?? defaultZoom(of: page))
			Task { await rememberZoom(level, of: page) }
			return page.zoom
		}

		// The site menu's Reset Zoom and Settings › Site Settings reach WebKit pages at once
		// (DEV-1360), without waiting for the change to be read again.
		client.changeSiteSettings = { [self] profile, edit throws(SiteSettingsFailure) in
			let settings = try await chromium.changeSiteSettings(profile, edit)
			if case .setZoom = edit { siteZoom.update(settings, in: profile) }
			return settings
		}
		client.documentType = { [self] id in
			engine(id) == .webKit ? .web : chromium.documentType(id)
		}
		// A WebKit page's alert, confirm and prompt reach agents as a Chromium page's do (DEV-1375).
		client.pageDialog = { [self] id in
			guard engine(id) == .webKit else { return chromium.pageDialog(id) }
			return pages.page(id)?.pendingDialog?.dialog
		}
		client.answerPageDialog = { [self] id, dialog, accept, text, authorize in
			guard engine(id) == .webKit else {
				return chromium.answerPageDialog(id, dialog, accept, text, authorize)
			}
			guard
				let page = pages.page(id),
				let current = page.pendingDialog?.dialog,
				current.token == dialog.token
			else { return .stale }
			guard text == nil || current.kind == .prompt else { return .invalid }
			guard authorize() else { return .denied }

			page.answerDialog(accept: accept, text: text)
			return .answered
		}

		// Site permission prompts the app draws (DEV-963): a WebKit page's are the router's own,
		// for the camera and microphone (DEV-1362).
		client.pagePermissionPrompt = { [self] id, token in
			guard engine(id) == .webKit else { return chromium.pagePermissionPrompt(id, token) }
			return sitePermissions.prompt(id, token: token)
		}
		client.answerPagePermissionPrompt = { [self] id, token, decision, accuracy in
			guard engine(id) == .webKit else {
				return chromium.answerPagePermissionPrompt(id, token, decision, accuracy)
			}
			return sitePermissions.answer(id, token: token, decision: decision)
		}
		client.focusedLink = { [self] id in
			engine(id) == .webKit ? nil : await chromium.focusedLink(id)
		}

		// A WebKit page says whether the person typed into it, in any frame (DEV-1361), so an agent's
		// tab or an idle Little Arx holding a draft isn't tidied away (DEV-1084).
		client.formEdits = { [self] id in
			engine(id) == .webKit ? pages.page(id)?.formEdits : await chromium.formEdits(id)
		}

		// Translation's scripts run in a WebKit page in a world of their own (DEV-1356), in
		// ordinary and private pages, as Chromium's translation world runs them. They are the
		// app's own fixed scripts.
		client.evaluateTranslationScript = { [self] id, script, maximumBytes, timeout throws(BrowserDeveloperFailure) in
			guard engine(id) == .webKit else {
				return try await chromium.evaluateTranslationScript(id, script, maximumBytes, timeout)
			}
			guard let page = pages.page(id) else { throw .stale }
			return try await page.evaluate(
				script,
				in: WebKitPage.translationWorld,
				maximumBytes: maximumBytes,
				timeout: .milliseconds(timeout)
			)
		}

		// Dark pages (DEV-1020) darken WebKit pages with Arx's own stylesheet (DEV-1369).
		client.setOpaquePages = { [self] ids in
			chromium.setOpaquePages(ids)
			pages.setOpaquePages(ids)
		}
		client.setTransparentPageBlur = { [self] radius in
			chromium.setTransparentPageBlur(radius)
			pages.setTransparentPageBlur(radius)
		}
		client.setDarkPages = { [self] configuration in
			chromium.setDarkPages(configuration)
			pages.setDarkPages(configuration)
		}

		// Reading mode's article scripts run in a WebKit page in Arx's own script world (DEV-1369),
		// as Chromium's developer world runs them. They are the app's own fixed scripts.
		client.evaluateReaderScript = { [self] id, script, maximumBytes, timeout throws(BrowserDeveloperFailure) in
			guard engine(id) == .webKit else {
				return try await chromium.evaluateReaderScript(id, script, maximumBytes, timeout)
			}
			guard let page = pages.page(id) else { throw .stale }
			// Private pages aren't read, as on Chromium.
			guard !page.isPrivate else { throw .unavailable }
			return try await page.evaluate(
				script,
				in: WebKitPage.scriptWorld,
				maximumBytes: maximumBytes,
				timeout: .milliseconds(timeout)
			)
		}

		// The developer world takes any script an agent or AppleScript sends, and Chromium's hides
		// cookies, passwords and cards from it. A WebKit content world shares the page's DOM and
		// cookies, so a WebKit page runs no such script until it can hide them too (DEV-1356).
		client.evaluateScript = { [self] id, script, maximumBytes, timeout, authorize throws(BrowserDeveloperFailure) in
			guard engine(id) == .webKit else {
				return try await chromium.evaluateScript(id, script, maximumBytes, timeout, authorize)
			}
			throw .unavailable
		}

		// A WebKit page's data goes with the profile's and the site's (DEV-877).
		client.clearBrowsingData = { [self] profile, kinds, since throws(ProfileDataFailure) in
			let remaining = try await chromium.clearBrowsingData(profile, kinds, since)
			await pages.clearData(of: profile, isPrivate: privateProfiles.contains(profile), kinds: kinds, since: since)
			return remaining
		}
		client.clearSiteData = { [self] profile, url, kinds throws(ProfileDataFailure) in
			let remaining = try await chromium.clearSiteData(profile, url, kinds)
			let site = (try? await chromium.siteDataScope(profile, url)) ?? url.host() ?? ""
			await pages.clearData(of: profile, isPrivate: privateProfiles.contains(profile), kinds: kinds, site: site)
			return remaining
		}
		client.retireProfile = { [self] request, authorize in
			let snapshot = try await chromium.retireProfile(request, authorize)
			await pages.removeData(of: request.profileID)
			return snapshot
		}
		return client
	}

	/// Pictures of the pages that left their windows, for the hosts to show meanwhile (DEV-1539).
	/// Set before the first `surface` is handed out.
	public var pageSnapshots: BrowserPageSnapshots?

	public var surface: BrowserSurfaceClient {
		.init(
			attach: { [self] id, host in attach(id, to: host) },
			detach: { [self] host in detach(host) },
			stage: { [self] id, stage in
				stageWebKit(id.flatMap { engine($0) == .webKit ? $0 : nil }, in: stage)
				chromiumSurface.stage(id.flatMap { engine($0) == .chromium ? $0 : nil }, stage)
			},
			hasFrame: { [self] id in engine(id) == .webKit || chromiumSurface.hasFrame(id) },
			holdsFrame: { [self] id in engine(id) == .chromium && chromiumSurface.holdsFrame(id) },
			isRestoring: { [self] id in engine(id) == .chromium && chromiumSurface.isRestoring(id) },
			snapshots: pageSnapshots,
			release: { [self] id in
				if let view = pages.page(id)?.webView, view.superview === hosts[id]?.view {
					view.removeFromSuperview()
				}
				hosts[id] = nil
				chromiumSurface.release(id)
			},
			focus: { [self] id in
				guard engine(id) == .webKit else { return chromiumSurface.focus(id) }
				guard let view = pages.page(id)?.webView else { return }
				view.window?.makeFirstResponder(view)
			},
			bindUnhandledEscape: { [chromiumSurface] id, host, handler in
				chromiumSurface.bindUnhandledEscape(id, host, handler)
			}
		)
	}

	public var pageEngines: PageEngineClient {
		.init(
			engine: { [self] id in engine(id) },
			move: { [self] id, engine, url in await move(id, to: engine, url: url) },
			swap: { [self] id, engine in await swap(id, to: engine) },
			protectedMediaRequests: { [self] in protectedMediaRequests() },
			changes: { [self] in changes() },
			// DEV-1199: Print and Save As are WebKit's own on a WebKit page.
			printWebKitPage: { [self] id, title in
				guard engine(id) == .webKit, let page = pages.page(id)
				else { throw BrowserEngineClient.Failure.unavailable }

				try await page.print(title: title)
			},
			saveWebKitPage: { [self] id, address, destination, format in
				guard engine(id) == .webKit, let page = pages.page(id)
				else { throw BrowserEngineClient.Failure.unavailable }

				try await page.save(address, to: destination, as: format)
			}
		)
	}

	public func engine(_ id: Tab.ID) -> PageEngine {
		engines[id] ?? .chromium
	}

	/// Profiles whose site settings changed in Chromium's store (DEV-1362).
	internal func chromiumSiteSettingsChanges() -> AsyncStream<Profile.ID> {
		chromium.siteSettingsChanges()
	}

	/// The ordinary profile that opened a private window.
	internal func privateOpener(of profile: Profile.ID) -> Profile.ID? {
		privateOpeners[profile]
	}

	internal func addPendingPopup(
		_ view: WebKitPageView,
		at url: URL,
		profileID: Profile.ID,
		holder: PendingPopup
	) {
		pendingPopups.append((url, profileID, view, holder))
	}

	/// Takes a pending pop-up's view out; false when a tab already adopted it.
	internal func removePendingPopup(_ view: WebKitPageView) -> Bool {
		guard let index = pendingPopups.firstIndex(where: { $0.view === view }) else { return false }
		pendingPopups.remove(at: index)
		return true
	}

	/// The oldest pop-up waiting at `url`, taken for the tab opening it. Only a tab in the opener's
	/// profile adopts it: the view is in that profile's store, and nothing crosses profiles.
	private func adoptPopup(
		at url: URL,
		profileID: Profile.ID
	) -> (view: WebKitPageView, holder: PendingPopup)? {
		guard let index = pendingPopups.firstIndex(where: { $0.url == url && $0.profileID == profileID })
		else { return nil }

		let popup = pendingPopups.remove(at: index)
		return (popup.view, popup.holder)
	}

	/// Chromium reported a page whose protected media failed. A listed site's page the router
	/// missed moves to WebKit, as it would have when it loaded (DEV-1000). Any other goes to the
	/// app, which offers WebKit with a prompt: a streaming site's video falls back to WebKit, never
	/// silently, so a page kept in Chromium at a listed site, such as Netflix after Back, is asked
	/// too (DEV-1188). A likely bot check never gets here: the engine answers it as Chrome does
	/// and reports nothing (DEV-1205).
	public func protectedMediaRequested(_ request: ProtectedMediaRequest) {
		let tab = String(request.tabID.rawValue.uuidString.prefix(8))
		guard engine(request.tabID) == .chromium else {
			log.info("Tab \(tab, privacy: .public): protected media failed in a page WebKit shows already")
			return
		}
		if followListedSite(request.tabID, at: request.url) {
			log.notice("Tab \(tab, privacy: .public): protected media failed in Chromium at a listed site it shows; moving the page to WebKit")
			return
		}
		log.notice("Tab \(tab, privacy: .public): protected media failed in Chromium on a page that isn't moved; asking the app")
		for observer in mediaObservers.values { observer.yield(request) }
	}

	// MARK: - Sessions

	private func open(
		_ tab: Tab,
		authorize: @escaping @MainActor @Sendable () -> Bool = { true }
	) async throws {
		tabs[tab.id] = tab
		switch engines[tab.id] {
		case .webKit:
			if pages.page(tab.id) != nil { return }
			engines[tab.id] = nil
			try await open(tab, authorize: authorize)

		case .chromium:
			try await chromium.openAuthorized(tab, authorize)

		case nil:
			let url = tab.reopeningURL
			let inherited = inheritedWebKitURLs.firstIndex(of: url)
			if let inherited { inheritedWebKitURLs.remove(at: inherited) }
			let pinned = pins.opensInWebKit(url, tab: tab.id, webKitPagesEnabled: preferences().isEnabled)
			let opensInWebKit = pinned ?? (opensInWebKit(url, profile: tab.profileID)
			|| (inherited != nil && preferences().isEnabled && url.hasWebScheme))
			guard opensInWebKit else {
				engines[tab.id] = .chromium
				ensureForwarder(tab.id)
				try await chromium.openAuthorized(tab, authorize)
				return
			}
			guard authorize() else { throw AutomationFailure.denied }
			let generation = advance(tab.id)
			let popup = inherited == nil ? nil : adoptPopup(at: url, profileID: tab.profileID)
			var timeline = SharedHistory.Timeline()
			timeline.insertRun(at: 0, url: url)
			guard await showWebKit(
				tab,
				url: url,
				from: nil,
				timeline: timeline,
				adopting: popup?.view,
				generation: generation,
				authorize: authorize
			)
			else {
				try Task.checkCancellation()
				throw AutomationFailure.denied
			}

			// It closed itself before its tab adopted it.
			if popup?.holder.closeRequested == true { onPageCloseRequest?(tab.id) }
		}
	}

	/// Whether a command changes the tab's document.
	private static func navigates(_ command: BrowserEngineClient.Command) -> Bool {
		switch command {
		case .navigate, .back, .forward, .historyEntry, .reload, .clearCacheAndReload, .reloadBypassingCache: true
		default: false
		}
	}

	/// Starts a newer operation on the tab; older ones waiting for cookies give up.
	@discardableResult
	private func advance(_ id: Tab.ID) -> UInt64 {
		// Something newer drives the page: a step that hasn't happened yet is dropped.
		reopens[id] = nil
		stepping[id] = nil
		navigationsAfterStep[id] = nil
		generations[id, default: 0] &+= 1
		return generations[id, default: 0]
	}

	private func command(
		_ id: Tab.ID,
		_ command: BrowserEngineClient.Command
	) async throws {
		guard engine(id) == .webKit, let page = pages.page(id) else {
			// A typed address on the list moves the page; when the page refuses to leave
			// (unsaved input), it stays where it is, as a refused navigation would.
			if case let .navigate(url) = command, tabs[id] != nil, opensInWebKit(url, in: id) {
				await move(id, to: .webKit, url: url)
				return
			}
			switch sharedMove(id, command) {
			case let .show(position):
				await showShared(id, at: position)
				return

			case let .chromium(entry):
				advance(id)
				return try await chromium.command(id, entry)

			case .nowhere: return

			case nil: break
			}

			// A navigation of its own supersedes a move still waiting for cookies.
			if Self.navigates(command) { advance(id) }
			return try await chromium.command(id, command)
		}

		let generation = advance(id)
		switch command {
		case let .navigate(url):
			// A typed address picks its engine by the list, as a new tab would.
			if url.hasWebScheme, !opensInWebKit(url, in: id) {
				_ = await move(id, to: .chromium, url: url)
				return
			}

			// The page's before-unload asks about unsaved input; a refusal keeps it (DEV-1361). A
			// fragment of the same document keeps it, and asks nothing.
			let permitted = page.staysInDocument(at: url) ? true : await page.permitsLeaving()
			guard
				permitted,
				generations[id] == generation,
				pages.page(id) === page
			else { return }
			page.load(url)

		case .back: page.goBack()

		case .forward: page.goForward()

		case .reload: page.reload(bypassingCache: false)

		case .clearCacheAndReload, .reloadBypassingCache: page.reload(bypassingCache: true)

		case .stop: page.stop()

		case let .historyEntry(entry): page.goToEntry(entry)

		case let .find(text, forward, newSession): await page.find(text, forward: forward, newSession: newSession)

		case .stopFind: page.stopFind()

		case let .zoom(step):
			// Remembered for the site in the profile's site settings, as a Chromium tab's zoom is
			// (DEV-1360). Actual Size takes the site's own level away.
			let factor = page.zoom(step, default: defaultZoom(of: page))
			await rememberZoom(step == .actualSize ? nil : factor, of: page)

		case .exitFullScreen: page.exitFullScreen()

		case .openDeveloperTools, .toggleDeveloperTools, .showDeveloperToolsPanel, .inspectElementMode:
			throw BrowserEngineClient.Failure.unavailable
		}
	}

	private func close(_ id: Tab.ID) {
		chromium.close(id)
		forget(id)
	}

	// MARK: - Zoom

	/// The profile's default zoom for the page, or a private window's opener's; 1 until known.
	private func defaultZoom(of page: WebKitPage) -> Double {
		let profile = page.isPrivate ? privateOpeners[page.profileID] ?? page.profileID : page.profileID
		return siteZoom.defaultFactor(profile) ?? 1
	}

	/// Remembers the page's zoom for its site: in the profile's site settings for an ordinary
	/// page, and for the private window's life for a private one, as Chromium keeps it.
	private func rememberZoom(
		_ factor: Double?,
		of page: WebKitPage
	) async {
		guard let url = page.webView.url else { return }

		await siteZoom.set(factor, for: url, in: page.profileID, isPrivate: page.isPrivate)
	}

	/// Drops the tab's WebKit page and everything the router knew of it; Chromium's side is
	/// the caller's.
	private func forget(_ id: Tab.ID) {
		let wasWebKit = engine(id) == .webKit
		sitePermissions.withdraw(id)
		pages.close(id)
		mediaChanged(id, profile: tabs[id]?.profileID, isPrivate: false, to: nil)
		engines[id] = nil
		pins.unpin(id)
		tabs[id] = nil
		revisions[id] = nil
		timelines[id] = nil
		reopens[id] = nil
		stepping[id] = nil
		navigationsAfterStep[id] = nil
		sharedSwipes[id] = nil
		externalLinks[id] = nil
		keptInChromium[id] = nil
		followingListedSites.remove(id)
		webKitViewports[id] = nil
		movesToWebKit[id] = nil
		advance(id)
		hosts[id] = nil
		forwarders.removeValue(forKey: id)?.cancel()
		for observer in observers.removeValue(forKey: id)?.values ?? [:].values {
			observer.finish()
		}
		if wasWebKit { announce(id, .chromium) }
	}

	internal func snapshot(_ id: Tab.ID) -> BrowserSessionSnapshot? {
		guard engine(id) == .webKit else {
			guard var snapshot = chromium.snapshot(id) else { return nil }
			snapshot.navigation = joined(snapshot.navigation, for: id)
			return snapshot
		}
		guard let page = pages.page(id) else { return nil }

		// Agents read and act on an ordinary WebKit page through Arx's own script (DEV-1373).
		return .init(
			navigation: page.navigation,
			revision: revisions[id, default: 0],
			documentRevision: automationDocumentRevision(of: page),
			isVisibleForCapture: isVisibleForCapture(id, page),
			nativePageID: nil,
			nativeProfileID: page.profileID
		)
	}

	// MARK: - Moving between engines

	/// Moves the tab's page to `engine`, loading `url` (its current address when nil).
	@discardableResult
	public func move(
		_ id: Tab.ID,
		to engine: PageEngine,
		url: URL?
	) async -> Bool {
		await move(id, to: engine, url: url, followsSite: false)
	}

	/// `followsSite`: the Chromium page itself reached the listed site at `url`, so its WebKit page
	/// takes the place of that entry, and Back from it reaches the page before.
	private func move(
		_ id: Tab.ID,
		to engine: PageEngine,
		url: URL?,
		followsSite: Bool
	) async -> Bool {
		guard let tab = tabs[id] else { return false }
		switch (self.engine(id), engine) {
		case (.chromium, .webKit):
			guard preferences().isEnabled else { return false }
			let current = chromium.snapshot(id)?.navigation
			let target = url ?? current?.url ?? tab.reopeningURL
			guard target.hasWebScheme else { return false }
			let generation = advance(id)
			movesToWebKit[id] = generation
			defer { if movesToWebKit[id] == generation { movesToWebKit[id] = nil } }

			// The page's before-unload asks about unsaved input; a refusal keeps it here.
			guard
				await chromium.permitsClosing(id),
				generations[id] == generation
			else { return false }

			// The WebKit page comes after the entry the Chromium page shows, which drops what was
			// ahead of it, as any new page does; one the page reached itself takes that entry's place.
			var timeline = timeline(of: id, chromium: current)
			let shown = current.flatMap(SharedHistory.Timeline.reopening(of:))
			timeline.reopening = shown
			if let shown, let position = timeline.position(ofChromium: shown.index) {
				if followsSite {
					timeline.standIn(at: position, url: target)
				} else {
					timeline.cut(after: position)
					timeline.insertRun(at: position + 1, url: target)
				}
			} else {
				timeline.cut(after: timeline.current)
				timeline.insertRun(at: timeline.current + 1, url: target)
			}
			return await showWebKit(
				tab,
				url: target,
				from: current?.url,
				timeline: timeline,
				generation: generation
			)

		case (.webKit, .chromium):
			let generation = advance(id)

			// The WebKit page's before-unload asks about unsaved input; a refusal keeps it there
			// (DEV-1361).
			if let page = pages.page(id) {
				guard
					await page.permitsLeaving(),
					generations[id] == generation,
					pages.page(id) === page,
					self.engine(id) == .webKit
				else { return false }

				// The engine switch carries the site's cookies back, so a sign-in in WebKit holds in
				// Chromium too; an ordinary profile only.
				if swapsTabEngines, !isPrivate(id), let host = page.navigation.url?.host() {
					await copyCookiesToChromium(for: host, profile: tab.profileID)
					guard generations[id] == generation, self.engine(id) == .webKit else { return false }
				}
			}
			let target = url ?? pages.page(id)?.navigation.url ?? tab.reopeningURL

			// A new page from the entry WebKit shows: what came after it goes, and the Chromium page
			// that opens keeps the history before the WebKit page (DEV-1293).
			var timeline = timelines[id] ?? .init()
			var anchor: Int?
			if let page = pages.page(id), let run = timeline.liveRun {
				var session = webKitSession(of: page)
				session.boundary = session.current
				timeline.sessions[run] = session
				timeline.cut(after: timeline.current)
				anchor = timeline.chromiumAnchor(ofRun: run)
			}
			timeline.appendAwaited(target)
			advance(id)

			// The saved history reopens where it was and goes on to the address from the last
			// Chromium entry before the WebKit page, stepping forward to it first when it's later.
			if let saved = timeline.reopening, !isPrivate(id) {
				timelines[id] = timeline
				let step = max(anchor ?? saved.index, saved.index)
				showChromium(id, url: saved.url, reopen: .init(expected: saved, target: step, navigation: target))

				// Where it goes on to is what's shown, and kept in Chromium at a listed site.
				keptInChromium[id] = keeping(id, at: target)
			} else {
				timeline.loseChromium(keeping: timeline.awaiting)
				timelines[id] = timeline
				showChromium(id, url: target)
			}
			return true

		default:
			if let url { try? await command(id, .navigate(url)) }
			return url != nil
		}
	}

	// MARK: - The engine switch (ARX_ENGINE_HOT_SWAP)

	/// The engine the tab is held in by the engine switch, or nil when the list routes it.
	public func pinnedEngine(_ id: Tab.ID) -> PageEngine? {
		pins[id]
	}

	/// Moves the tab alone to `engine` and holds it there, whatever the list says, carrying the
	/// page's scroll position over once the other engine has loaded it. False when it didn't move:
	/// the switch is off, the page refused to leave (unsaved input), or WebKit can't show it; the
	/// tab's pin is then as it was.
	@discardableResult
	public func swap(
		_ id: Tab.ID,
		to engine: PageEngine
	) async -> Bool {
		guard swapsTabEngines, tabs[id] != nil else { return false }

		let previous = pins[id]
		pins.pin(id, to: engine)
		guard self.engine(id) != engine else { return true }

		let address = navigation(of: id)?.url
		let scroll = await scrollPosition(of: id)
		guard await move(id, to: engine, url: nil) else {
			if let previous { pins.pin(id, to: previous) } else { pins.unpin(id) }
			return false
		}

		if let address, let scroll, !scroll.isOrigin {
			let generation = generations[id, default: 0]
			Task { [weak self] in
				await self?.restoreScroll(scroll, in: id, at: address, generation: generation)
			}
		}
		return true
	}

	/// The navigation the engine showing the tab reports.
	private func navigation(of id: Tab.ID) -> BrowserNavigation? {
		engine(id) == .webKit ? pages.page(id)?.navigation : chromium.snapshot(id)?.navigation
	}

	/// Runs one of Arx's own fixed scripts in the tab's page: Chromium's developer world or
	/// WebKit's Arx world, as Reading mode's run. Nil for a private page, which runs none, or one
	/// that couldn't run it.
	private func runOwnScript(
		_ script: String,
		in id: Tab.ID
	) async -> BrowserScriptOutcome? {
		do {
			switch engine(id) {
			case .chromium:
				return try await chromium.evaluateReaderScript(id, script, 256, 1000)

			case .webKit:
				guard let page = pages.page(id), !page.isPrivate else { return nil }
				return try await page.evaluate(script, in: WebKitPage.scriptWorld, maximumBytes: 256, timeout: .seconds(1))
			}
		} catch {
			return nil
		}
	}

	private func scrollPosition(of id: Tab.ID) async -> EngineSwap.ScrollPosition? {
		guard case let .value(json) = await runOwnScript(EngineSwap.readScrollScript, in: id) else { return nil }
		return EngineSwap.ScrollPosition(json: json)
	}

	/// Scrolls the tab's new page to `scroll` once it has loaded `address`, unless something newer
	/// drove the tab meanwhile. A page that's still laying itself out may stop short, so it's asked
	/// a few times; it gives up after about ten seconds.
	private func restoreScroll(
		_ scroll: EngineSwap.ScrollPosition,
		in id: Tab.ID,
		at address: URL,
		generation: UInt64
	) async {
		var attempts = 0
		while attempts < 40 {
			try? await Task.sleep(for: .milliseconds(250))
			guard generations[id, default: 0] == generation, tabs[id] != nil else { return }
			guard let shown = navigation(of: id), !shown.isLoading, shown.url == address else {
				attempts += 1
				continue
			}

			for _ in 0 ..< 4 {
				guard
					generations[id, default: 0] == generation,
					case let .value(json) = await runOwnScript(EngineSwap.applyScrollScript(scroll), in: id),
					let reached = EngineSwap.ScrollPosition(json: json)
				else { return }

				if abs(reached.y - scroll.y) < 1, abs(reached.x - scroll.x) < 1 { return }
				try? await Task.sleep(for: .milliseconds(250))
			}
			return
		}
	}

	/// The tab's history, following `navigation`, the Chromium page's, when the tab has crossed
	/// before; from that page's own history when it hasn't.
	private func timeline(
		of id: Tab.ID,
		chromium navigation: BrowserNavigation?
	) -> SharedHistory.Timeline {
		guard var timeline = timelines[id] else { return .init(chromium: navigation) }
		if let navigation { _ = timeline.chromiumReported(navigation, holding: holding(id)) }
		return timeline
	}

	/// The Chromium entry, by index, a reopened page is stepping away from or toward on its way to a
	/// typed address: the tab doesn't show it, and it moves nothing.
	private func holding(_ id: Tab.ID) -> Int? {
		stepping[id] ?? navigationsAfterStep[id]?.index
	}

	private func isPrivate(_ id: Tab.ID) -> Bool {
		tabs[id].map { privateProfiles.contains($0.profileID) } ?? false
	}

	/// Shows `url` in a WebKit page for the tab, once the site's cookies are copied. False when
	/// a newer operation, closing the tab or the authorization stopped it first.
	///
	/// `from` is the address of the Chromium page the tab moves from, nil for a new tab or from
	/// another WebKit page. `timeline` is the tab's history with the WebKit page as its live run
	/// (DEV-1293). `restoring` is the history a WebKit page the tab left had, shown at the entry
	/// `offset` from the one it showed.
	@discardableResult
	private func showWebKit(
		_ tab: Tab,
		url: URL,
		from: URL?,
		timeline: SharedHistory.Timeline,
		restoring: (session: SharedHistory.WebKitSession, offset: Int)? = nil,
		adopting popup: WebKitPageView? = nil,
		generation: UInt64,
		authorize: @escaping @MainActor @Sendable () -> Bool = { true }
	) async -> Bool {
		let isPrivate = privateProfiles.contains(tab.profileID)

		// A pop-up's view is loading already, in the opener's store: it takes no cookies and waits
		// for nothing (DEV-1365).
		let cookies = popup != nil ? [] : await withCookieTimeLimit {
			await self.siteCookies(tab.profileID, from == nil ? nil : tab.id, url)
		}
		guard isCurrent(tab.id, generation, authorize, from) else { return false }
		await pages.importCookies(cookies, profileID: tab.profileID, isPrivate: isPrivate)
		guard isCurrent(tab.id, generation, authorize, from) else { return false }

		// Nothing reaches a Chromium document the tab no longer shows, an adopted one included;
		// it reopens with its saved history.
		if chromium.snapshot(tab.id) != nil { chromium.close(tab.id) }

		// That page's events end; reopening one subscribes afresh.
		forwarders.removeValue(forKey: tab.id)?.cancel()
		keptInChromium[tab.id] = nil

		// Another WebKit page of the tab's history gives way to this one.
		if let previous = pages.page(tab.id) {
			previous.webView.removeFromSuperview()
			sitePermissions.withdraw(tab.id)
			pages.close(tab.id)
			mediaChanged(tab.id, profile: tab.profileID, isPrivate: isPrivate, to: nil)
		}
		timelines[tab.id] = timeline
		let page = pages.make(tab, isPrivate: isPrivate, adopting: popup)
		page.onNavigation = { [weak self] navigation in self?.publish(navigation, for: tab.id) }

		// A color-only change (DEV-1101) reaches observers without moving the session's revision.
		page.onColors = { [weak self] navigation in self?.yield(navigation, for: tab.id) }
		page.onNewTab = { [weak self] url, isPageRequest in
			guard let self else { return }
			self.inheritedWebKitURLs.append(url)
			self.onNewTab?(tab.id, url, isPageRequest)
		}
		page.onPopup = { [weak self] view, url, isPageRequest in
			guard let self else { return }
			self.contentRulesForPopup(view, at: url, profileID: tab.profileID)
			self.holdPopup(view, at: url, profileID: tab.profileID)
			self.inheritedWebKitURLs.append(url)
			self.onNewTab?(tab.id, url, isPageRequest)
		}
		page.onCloseRequest = { [weak self] in self?.onPageCloseRequest?(tab.id) }
		page.onExternalLink = { [weak self, weak page] request in
			guard let self, let page else { return }
			self.offerExternalLink(request, from: page, tab: tab, isPrivate: isPrivate)
		}
		page.onMedia = { [weak self] media in
			self?.mediaChanged(tab.id, profile: tab.profileID, isPrivate: isPrivate, to: media)
		}
		page.onFullScreen = { [weak self] isFullScreen in self?.onPageFullScreen?(tab.id, isFullScreen) }

		// WebKit's own full-screen window, which a video's native controls still open, gives the
		// view back somewhere of its own; the tab's host takes it again (#4).
		page.onNativeFullScreenEnded = { [weak self] in self?.mount(tab.id) }
		page.onShared = { [weak self] shared in self?.showShared(tab.id, from: shared) }
		page.onSharedAheadCut = { [weak self] in self?.cutAfterLiveRun(tab.id) }
		connectSitePermissions(page, tab: tab, isPrivate: isPrivate)

		// Arx's swipe asks the router where Back and Forward go, and goes there as ⌘[ and ⌘] do,
		// so a swipe back from the first WebKit entry reaches the page before it (DEV-1203).
		if let swipe = page.historySwipe {
			swipe.availability = { [weak self] in
				let navigation = self?.snapshot(tab.id)?.navigation
				return (navigation?.canGoBack ?? false, navigation?.canGoForward ?? false)
			}
			swipe.perform = { [weak self] navigation in self?.swipe(tab.id, to: navigation) }
		}
		engines[tab.id] = .webKit
		mount(tab.id)
		pages.contentRules?.apply(
			to: page.webView.configuration.userContentController,
			profile: tab.profileID,
			for: url
		)

		// The rest of the tab's history on either side, whichever engine it belongs to (DEV-1293).
		page.sharedBehind = timeline.foreignBehind.map(\.item.foreign)
		let ahead = timeline.foreignAhead.map(\.item.foreign)
		if let restoring {
			page.restore(restoring.session.state, url: url)

			// The history ahead comes after the page's last entry in the tab's history, counted from
			// the one it shows again until the step to the chosen entry commits.
			page.sharedAheadEdgeOffset = restoring.session.state == nil
				? 0 : restoring.session.boundary - restoring.session.current
			page.sharedAhead = ahead
			if restoring.session.state != nil, restoring.offset != 0 { page.goToEntry(restoring.offset) }
		} else if popup != nil {
			// WebKit loads the pop-up's address itself, once.
			page.sharedAhead = ahead
		} else {
			page.load(url)
			page.sharedAhead = ahead
		}
		page.publish()
		announce(tab.id, .webKit)
		return true
	}

	/// Whether a move that waited may go ahead: nothing newer started, the tab is open, the
	/// caller still may, and a Chromium page it moves from still shows the same address (the
	/// page itself may have navigated meanwhile).
	private func isCurrent(
		_ id: Tab.ID,
		_ generation: UInt64,
		_ authorize: @MainActor @Sendable () -> Bool,
		_ from: URL?
	) -> Bool {
		guard !Task.isCancelled, tabs[id] != nil, generations[id] == generation, authorize()
		else { return false }

		guard let from else { return true }
		return chromium.snapshot(id)?.navigation.url == from
	}

	/// What a WebKit page the tab leaves has, so the tab can show it again.
	private func webKitSession(of page: WebKitPage) -> SharedHistory.WebKitSession {
		// Its own entries; the rest of the tab's history is the router's. A page that hasn't
		// committed one yet is its address.
		var entries = page.navigation.history.filter { !SharedHistory.isShared($0.id) }
		if entries.isEmpty, let url = page.navigation.url {
			entries = [.init(id: 0, url: url, title: page.navigation.title, isCurrent: true)]
		}
		return .init(
			state: page.webView.interactionState,
			entries: entries,
			current: entries.firstIndex(where: \.isCurrent) ?? 0
		)
	}

	// MARK: - Shared history (DEV-1293)

	/// The Chromium page's navigation with the rest of the tab's history in its place.
	private func joined(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) -> BrowserNavigation {
		timelines[id]?.joined(navigation) ?? navigation
	}

	/// Where a command on the tab's Chromium page goes in the tab's history.
	private enum SharedMove {
		/// To the entry at this position, of a WebKit page.
		case show(Int)

		/// To a Chromium entry other than the one Chromium's own command reaches.
		case chromium(BrowserEngineClient.Command)

		/// Nowhere: the tab's history has no such entry, though Chromium might.
		case nowhere
	}

	/// Where Back, Forward or a history entry of the router's goes from the tab's Chromium page;
	/// nil when it's Chromium's own command.
	private func sharedMove(
		_ id: Tab.ID,
		_ command: BrowserEngineClient.Command
	) -> SharedMove? {
		guard
			engine(id) == .chromium,
			let timeline = timelines[id],
			let navigation = chromium.snapshot(id)?.navigation,
			timeline.joined(navigation) != nil,
			let shown = navigation.history.firstIndex(where: \.isCurrent)
		else { return nil }

		let position: Int
		switch command {
		case .back: position = timeline.current - 1
		case .forward: position = timeline.current + 1
		case let .historyEntry(entry):
			guard SharedHistory.isShared(entry) else { return nil }
			guard let found = timeline.position(ofShared: entry) else { return .nowhere }
			position = found
		default: return nil
		}
		guard timeline.items.indices.contains(position) else { return nil }

		switch timeline.items[position].place {
		case .webKit:
			return .show(position)

		case let .chromium(index):
			guard navigation.history.indices.contains(index) else { return .nowhere }
			if command == .back, index == shown - 1 { return nil }
			if command == .forward, index == shown + 1 { return nil }
			return .chromium(.historyEntry(navigation.history[index].id))
		}
	}

	/// Shows the entry at `position` of the tab's history, from whichever page the tab shows. False
	/// when a newer operation, the page or the authorization stopped it.
	@discardableResult
	private func showShared(
		_ id: Tab.ID,
		at position: Int,
		authorize: @escaping @MainActor @Sendable () -> Bool = { true }
	) async -> Bool {
		guard let tab = tabs[id], let item = timelines[id]?.item(at: position) else { return false }
		let generation = advance(id)

		switch engine(id) {
		case .chromium:
			let current = chromium.snapshot(id)?.navigation
			guard
				await chromium.permitsClosing(id),
				generations[id] == generation,
				authorize(),
				var timeline = timelines[id],
				timeline.item(at: position) == item,
				case let .webKit(run, entry) = item.place,
				let session = timeline.sessions[run]
			else { return false }

			// The Chromium page closes with its history saved, and reopens at the entry it shows.
			timeline.reopening = current.flatMap(SharedHistory.Timeline.reopening(of:))
			timeline.current = position
			timeline.liveRun = run
			return await showWebKit(
				tab,
				url: item.url,
				from: current?.url,
				timeline: timeline,
				restoring: (session, entry - session.current),
				generation: generation,
				authorize: authorize
			)

		case .webKit:
			guard
				authorize(),
				let page = pages.page(id),
				var timeline = timelines[id],
				let run = timeline.liveRun
			else { return false }

			timeline.sessions[run] = webKitSession(of: page)
			timeline.current = position
			switch item.place {
			case let .webKit(other, entry):
				guard let session = timeline.sessions[other] else { return false }
				timeline.liveRun = other
				return await showWebKit(
					tab,
					url: item.url,
					from: nil,
					timeline: timeline,
					restoring: (session, entry - session.current),
					generation: generation,
					authorize: authorize
				)

			case let .chromium(index):
				timeline.liveRun = nil
				if let saved = timeline.reopening, !isPrivate(id) {
					timelines[id] = timeline
					showChromium(id, url: saved.url, reopen: .init(expected: saved, target: index, navigation: nil))
				} else {
					// Without saved history (a private window keeps none), the entry opens afresh.
					timeline.loseChromium(keeping: position)
					timelines[id] = timeline
					showChromium(id, url: item.url)
				}
				return true
			}
		}
	}

	/// An entry of the shared history a WebKit page's Back, Forward, list or swipe reached, by the
	/// id the page lists it with.
	private func showShared(
		_ id: Tab.ID,
		from shared: Int
	) {
		guard engine(id) == .webKit, let position = timelines[id]?.position(ofShared: shared) else { return }
		Task { [weak self] in await self?.showShared(id, at: position) }
	}

	/// A navigation in the tab's WebKit page replaced what came after its entry: the rest of the
	/// tab's history after it goes.
	private func cutAfterLiveRun(_ id: Tab.ID) {
		guard
			var timeline = timelines[id],
			let run = timeline.liveRun,
			let range = timeline.range(ofRun: run)
		else { return }

		timeline.cut(after: range.upperBound)
		timelines[id] = timeline
	}

	/// Follows the Chromium page's history in the tab's. True when the page reached the entry that
	/// stands for a WebKit page (a listed site it reached itself), which then shows instead.
	private func followSharedHistory(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) -> Bool {
		guard var timeline = timelines[id] else { return false }
		let report = timeline.chromiumReported(navigation, holding: holding(id))
		timelines[id] = timeline
		guard
			case let .standIn(run) = report,
			let range = timeline.range(ofRun: run)
		else { return false }

		swipeHistoryLog.notice("Shared history: the Chromium page reached the entry a WebKit page stands for")
		Task { [weak self] in await self?.showShared(id, at: range.lowerBound) }
		return true
	}

	/// Tells the Chromium page's own swipe whether Back or Forward is the router's to perform: a
	/// WebKit page, or a Chromium entry other than the next one in Chromium's own history.
	private func updateSharedSwipe(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		func isShared(_ move: SharedMove?) -> Bool {
			switch move {
			case .show, .chromium: true
			case .nowhere, nil: false
			}
		}
		let back = isShared(sharedMove(id, .back))
		let forward = isShared(sharedMove(id, .forward))
		guard sharedSwipes[id].map({ $0.back != back || $0.forward != forward }) ?? (back || forward) else {
			// Nothing new to tell, which is also what a stale cache would look like (DEV-1293).
			if let timeline = timelines[id] {
				swipeHistoryLog.notice(
					"Chromium swipe unchanged: back \(back, privacy: .public), forward \(forward, privacy: .public), \(timeline.items.count, privacy: .public) entries in the tab's history, at \(timeline.current, privacy: .public)"
				)
			}
			return
		}
		sharedSwipes[id] = (back, forward)
		swipeHistoryLog.notice("Chromium swipe told: back \(back, privacy: .public), forward \(forward, privacy: .public)")
		chromium.setSharedHistory(id, back, forward)
	}

	/// A swipe on the tab's Chromium page was released toward an entry the router told it of.
	public func sharedHistorySwiped(
		_ id: Tab.ID,
		forward: Bool
	) {
		switch sharedMove(id, forward ? .forward : .back) {
		case let .show(position):
			Task { [weak self] in await self?.showShared(id, at: position) }

		case let .chromium(entry):
			advance(id)
			Task { [chromium] in try? await chromium.command(id, entry) }

		case .nowhere, nil:
			break
		}
	}

	/// Where a released swipe on a WebKit page goes, by the commands ⌘[, ⌘] and the history
	/// menu send.
	internal func swipe(
		_ id: Tab.ID,
		to navigation: WebKitHistorySwipe.Navigation
	) {
		switch navigation {
		case let .shared(shared):
			showShared(id, from: shared)

		case .back, .forward, .entry:
			let command: BrowserEngineClient.Command = switch navigation {
			case .back: .back
			case .forward: .forward
			case let .entry(offset): .historyEntry(offset)
			case let .shared(shared): .historyEntry(shared)
			}
			Task { [weak self] in try? await self?.command(id, command) }
		}
	}

	/// Opens the tab's Chromium page again at `url`: with its saved history when that ends there,
	/// which `reopen` then steps through, or afresh.
	private func showChromium(
		_ id: Tab.ID,
		url: URL,
		reopen: Reopen? = nil
	) {
		guard var tab = tabs[id] else { return }
		engines[id] = .chromium
		sharedSwipes[id] = nil
		reopens[id] = reopen

		// Shown here on purpose: a listed address stays in Chromium until the page leaves its site.
		keptInChromium[id] = keeping(id, at: url)
		if let view = pages.page(id)?.webView { view.removeFromSuperview() }
		sitePermissions.withdraw(id)
		pages.close(id)
		mediaChanged(id, profile: tabs[id]?.profileID, isPrivate: false, to: nil)
		ensureForwarder(id)
		if let host = hosts[id]?.view { chromiumSurface.attach(id, host) }
		tab.restoration.url = url
		tabs[id] = tab

		// The page opens at `url`, not at a pinned tab's saved address.
		var opening = tab
		opening.savedDestination = nil
		let generation = generations[id, default: 0]
		Task { [weak self, chromium] in

			// A tab that closed or moved on before this ran opens nothing.
			guard let self, self.tabs[id] != nil, self.generations[id] == generation else { return }

			// The page reports its own failure through its events.
			try? await chromium.open(opening)
		}
		announce(id, .chromium)
	}

	/// Copies the WebKit cookies that go to `host` into the profile's Chromium store, keeping
	/// those it has, within the cookies' time limit: a slow store doesn't hold the move.
	private func copyCookiesToChromium(
		for host: String,
		profile: Profile.ID
	) async {
		_ = await withCookieTimeLimit { [pages, chromium] in
			let cookies = await pages.siteCookies(for: host, profileID: profile)
				.compactMap { WebKitCookieSync.importable($0, now: .now) }
			if !cookies.isEmpty { _ = try? await chromium.importCookies(profile, cookies) }
			return []
		}
	}

	private func withCookieTimeLimit(
		_ read: @escaping @MainActor @Sendable () async -> [HTTPCookie]
	) async -> [HTTPCookie] {
		let limit = cookieTimeLimit
		return await withCheckedContinuation { continuation in
			let reply = CookieReply(continuation)
			Task { @MainActor in reply.resume(with: await read()) }
			Task { @MainActor in
				try? await Task.sleep(for: limit)
				reply.resume(with: [])
			}
		}
	}

	/// Moves a Chromium page that shows `url` to WebKit when `url` is a listed site's, unless
	/// the router kept the page in Chromium at that site. True when it starts the move or one
	/// is already under way.
	@discardableResult
	private func followListedSite(
		_ id: Tab.ID,
		at url: URL
	) -> Bool {
		guard engine(id) == .chromium, tabs[id] != nil else { return false }
		if followingListedSites.contains(id) { return opensInWebKit(url, in: id) }
		if let move = movesToWebKit[id], move == generations[id, default: 0] { return opensInWebKit(url, in: id) }
		guard follows(id, to: url) else { return false }

		followingListedSites.insert(id)
		let generation = generations[id, default: 0]
		Task { [weak self] in
			guard let self else { return }

			// Something newer (a typed address, a move) took over, and its own events decide.
			// Otherwise the page moves at the address it has committed by now, which a
			// single-page app or a later navigation may have changed, if that's still listed.
			// Still loading, it's the address that started this, which had committed.
			let shown = self.chromium.snapshot(id)?.navigation
			let committed = shown.flatMap(Self.committedAddress(of:)) ?? (shown?.url == url ? url : nil)
			guard
				self.generations[id, default: 0] == generation,
				let target = committed,
				self.follows(id, to: target)
			else {
				self.followingListedSites.remove(id)
				return
			}

			let moved = await self.move(id, to: .webKit, url: target, followsSite: true)
			self.followingListedSites.remove(id)
			guard !moved, self.engine(id) == .chromium, self.tabs[id] != nil else { return }

			// The page committed another address while the cookies were read: follow that.
			// Still at the target, it refused to leave (unsaved input) or the person took over,
			// and it isn't asked again on this site.
			if let latest = self.committedAddress(in: id), latest != target {
				self.followListedSite(id, at: latest)
			} else if self.chromium.snapshot(id)?.navigation.url == target {
				self.keptInChromium[id] = self.keeping(id, at: target)
			}
		}
		return true
	}

	/// Whether the tab's Chromium page at `url` goes to WebKit: a listed site's address, and not
	/// the site the router kept it at. An address off that site ends the keeping.
	private func follows(
		_ id: Tab.ID,
		to url: URL
	) -> Bool {
		guard !isKept(id, at: url) else { return false }
		return opensInWebKit(url, in: id)
	}

	/// Whether `url` opens in WebKit for the tab's profile: a listed site's, unless the profile keeps
	/// it in Chromium for Widevine (DEV-1519).
	private func opensInWebKit(
		_ url: URL,
		in id: Tab.ID
	) -> Bool {
		// The engine switch's pin holds the tab, ahead of the list.
		if let pinned = pins.opensInWebKit(url, tab: id, webKitPagesEnabled: preferences().isEnabled) {
			return pinned
		}
		return opensInWebKit(url, profile: tabs[id]?.profileID)
	}

	private func opensInWebKit(
		_ url: URL,
		profile: Profile.ID?
	) -> Bool {
		guard preferences().opensInWebKit(url) else { return false }
		guard let profile else { return true }
		return !keepsInChromium(privateOpeners[profile] ?? profile, url)
	}

	/// Whether the tab is kept in Chromium at `url`'s site. An address off that site ends the
	/// keeping.
	@discardableResult
	private func isKept(
		_ id: Tab.ID,
		at url: URL
	) -> Bool {
		guard let kept = keptInChromium[id] else { return false }

		let host = WebKitPagePreferences.host(of: url) ?? ""
		if WebKitPagePreferences.covers(kept.site, host: host) || kept.isOpening(url) { return true }

		keptInChromium[id] = nil
		return false
	}

	/// Follows the history entry a kept tab's page shows, while it still loads too. An entry off
	/// the kept site ends the keeping once the page is there: when it has loaded, or when the page
	/// comes back to the site at another entry. Back at the entry it left, as a Back or Forward
	/// stopped before it committed leaves it, the page stays kept (DEV-1063).
	///
	/// The engine reports no commit while a page loads, so a Back that committed another site and
	/// a Forward to this entry before that site finished loading look the same, and keep it too.
	///
	/// A page the router opened to show the site, as a move back to Chromium does, starts at
	/// Chromium's initial `about:blank`: that isn't leaving (DEV-1188).
	private func noteKeptEntry(
		_ id: Tab.ID,
		_ entry: BrowserNavigation.Entry,
		isLoading: Bool
	) {
		guard var keeping = keptInChromium[id], !keeping.isOpening(entry.url) else { return }

		let host = WebKitPagePreferences.host(of: entry.url) ?? ""
		if WebKitPagePreferences.covers(keeping.site, host: host) {
			guard !keeping.isLeaving || keeping.entryID == entry.id else {
				endKeeping(id)
				return
			}
			keeping.entryID = entry.id
			keeping.isLeaving = false

		} else if isLoading {
			keeping.isLeaving = true

		} else {
			endKeeping(id)
			return
		}
		keptInChromium[id] = keeping
	}

	/// Ends keeping the tab in Chromium. The page may already have loaded a listed address its
	/// events showed while it was still kept: it follows that now.
	private func endKeeping(_ id: Tab.ID) {
		keptInChromium[id] = nil
		if let url = committedAddress(in: id) { followListedSite(id, at: url) }
	}

	/// Keeping the tab in Chromium at `url`'s listed site, from the history entry its page shows.
	private func keeping(
		_ id: Tab.ID,
		at url: URL
	) -> ChromiumKeeping? {
		guard let site = preferences().listedSite(for: url) else { return nil }

		var keeping = ChromiumKeeping(site: site)
		keeping.entryID = chromium.snapshot(id).flatMap { Self.currentEntry(of: $0.navigation)?.id }
		return keeping
	}

	/// Sends a step of a reopened Chromium page, unless something newer drives the page.
	private func step(
		_ id: Tab.ID,
		_ command: BrowserEngineClient.Command
	) {
		let generation = generations[id, default: 0]
		Task { [weak self, chromium] in
			guard
				let self,
				self.engine(id) == .chromium,
				self.generations[id] == generation
			else { return }

			try? await chromium.command(id, command)
		}
	}

	/// A Chromium page reopened with its saved history reported the entry it reopened at: it steps
	/// to the entry the tab goes to, then goes on to an address when there is one. One whose
	/// history didn't come back (a private window's, or a failed load) opens that entry afresh.
	private func finishReopening(
		_ id: Tab.ID,
		_ reopen: Reopen,
		_ navigation: BrowserNavigation
	) {
		guard var timeline = timelines[id] else { return }
		let history = navigation.history
		let shown = navigation.errorCode == nil ? history.firstIndex(where: \.isCurrent) : nil
		guard
			let shown,
			shown == reopen.expected.index,
			history[shown].url == reopen.expected.url
		else {
			let goal = timeline.awaiting ?? timeline.position(ofChromium: reopen.target)
			let url = goal.flatMap { timeline.item(at: $0)?.url } ?? reopen.navigation
			timeline.loseChromium(keeping: goal)
			swipeHistoryLog.notice("Shared history: the reopened Chromium page lost its history; opening its entry afresh")
			if let shown { stepping[id] = shown }
			if let url, shown.map({ history[$0].url != url }) ?? true {
				timelines[id] = timeline
				step(id, .navigate(url))
			} else {
				_ = timeline.chromiumReported(navigation)
				timelines[id] = timeline
			}
			return
		}

		// Its entries came back: the tab's history takes their ids.
		timeline.chromiumIDs = []
		let current = timeline.awaiting ?? timeline.position(ofChromium: reopen.target)
		_ = timeline.chromiumReported(navigation, holding: shown)
		timeline.current = timeline.awaiting ?? timeline.position(ofChromium: reopen.target) ?? current ?? timeline.current
		timelines[id] = timeline

		let target = reopen.target
		if target != shown, history.indices.contains(target) {
			stepping[id] = shown
			if let url = reopen.navigation { navigationsAfterStep[id] = (target, url) }
			step(id, target == shown - 1 && navigation.canGoBack ? .back : .historyEntry(history[target].id))
		} else if let url = reopen.navigation {
			stepping[id] = shown
			step(id, .navigate(url))
		}
	}

	/// The tab's Chromium page's committed address.
	private func committedAddress(in id: Tab.ID) -> URL? {
		chromium.snapshot(id).flatMap { Self.committedAddress(of: $0.navigation) }
	}

	/// The navigation's address when its current history entry has it. A navigation the
	/// browser started reports its pending address before it's an entry; a history traversal
	/// (Back, Forward) marks its entry current before it commits.
	nonisolated private static func currentEntryAddress(of navigation: BrowserNavigation) -> URL? {
		currentEntry(of: navigation)?.url
	}

	/// The navigation's current history entry when it has the navigation's address, as
	/// `currentEntryAddress(of:)` takes it.
	nonisolated private static func currentEntry(of navigation: BrowserNavigation) -> BrowserNavigation.Entry? {
		guard
			navigation.errorCode == nil,
			let url = navigation.url,
			let entry = navigation.history.first(where: \.isCurrent),
			entry.url == url
		else { return nil }

		return entry
	}

	/// The navigation's address once the page is there: its current entry's, after loading
	/// stopped, which rules out a history traversal still on its way.
	nonisolated private static func committedAddress(of navigation: BrowserNavigation) -> URL? {
		navigation.isLoading ? nil : currentEntryAddress(of: navigation)
	}

	// MARK: - Presentation

	/// Every window's page area attaches through here, Chromium pages too. As Chromium's surface
	/// does, a page another window shows stays there, and that window comes forward.
	private func attach(
		_ id: Tab.ID,
		to host: NSView
	) {
		if
			let existing = hosts[id]?.view,
			existing !== host,
			let window = existing.window,
			window !== host.window
		{
			window.makeKeyAndOrderFront(nil)
			return
		}
		for (other, weak) in hosts where other != id && weak.view === host {
			hosts[other] = nil
			if let view = pages.page(other)?.webView, view.superview === host { view.removeFromSuperview() }
		}
		hosts[id] = WeakView(host)

		// A host taking a staged page ends its staging, so another stage's let-go isn't held up.
		for (key, entry) in stagedWebKit where entry.id == id { stagedWebKit[key] = nil }
		mount(id)
	}

	private func mount(_ id: Tab.ID) {
		guard let host = hosts[id]?.view else { return }
		guard engine(id) == .webKit, let view = pages.page(id)?.webView else {
			chromiumSurface.attach(id, host)
			return
		}

		// Chromium's pages leave this host; the WebKit page fills it, at the host's size.
		chromiumSurface.detach(host)
		endWebKitViewport(id)

		// WebKit's own full-screen window holds the view until it ends: taking it back here
		// left that window black and the video playing in the tab (#3). Its end mounts it again.
		guard view.superview !== host, view.fullscreenState == .notInFullscreen else { return }

		// A page taken from the stage, where it was drawn in front.
		view.layer?.zPosition = 0
		view.frame = host.bounds
		view.autoresizingMask = [.width, .height]
		host.addSubview(view)
	}

	/// Whether a WebKit page is shown where the person sees it: in a visible window, and in its
	/// host, not on the stage, where it draws out of sight. Staged pages count as not visible for
	/// capture, as Chromium's do.
	internal func isVisibleForCapture(
		_ id: Tab.ID,
		_ page: WebKitPage
	) -> Bool {
		guard page.isVisibleForAutomationCapture, let superview = page.webView.superview else { return false }
		return !stageViews.contains { $0.view === superview }
	}

	/// Keeps a WebKit page that's about to be shown drawing on the stage, as Chromium's are: a
	/// space transition moves it in by the stage's layer, so it must be in the window and drawing
	/// before the space is selected (DEV-1433, 3 Dec 2026: a WebKit page, Netflix or Google, came
	/// in blank and showed only once a host took it). A page another window or WebKit's own full
	/// screen holds stays where it is; one no longer wanted leaves a moment later, so a host taking
	/// it in the same update gets it first.
	private func stageWebKit(
		_ id: Tab.ID?,
		in stage: NSView
	) {
		for (key, entry) in stagedWebKit where entry.stage.view == nil { stagedWebKit[key] = nil }
		let key = ObjectIdentifier(stage)
		if let previous = stagedWebKit[key], previous.id != id {
			stagedWebKit[key] = nil

			// On its way off, behind whatever is staged next, a Chromium page included.
			if let view = pages.page(previous.id)?.webView, view.superview === stage {
				view.layer?.zPosition = -1
			}
			let weakStage = WeakView(stage)
			Task { @MainActor [weak self] in
				try? await Task.sleep(for: .milliseconds(300))
				guard let self, !self.stagedWebKit.values.contains(where: { $0.id == previous.id }) else { return }
				guard
					let view = self.pages.page(previous.id)?.webView,
					let stage = weakStage.view,
					view.superview === stage
				else { return }
				view.removeFromSuperview()
			}
		}
		guard
			let id,
			stagedWebKit[key] == nil,
			stage.window != nil,
			let view = pages.page(id)?.webView,
			view.window == nil || view.superview === stage,
			view.fullscreenState == .notInFullscreen
		else { return }

		stagedWebKit[key] = (id, WeakView(stage))
		endWebKitViewport(id)
		stageViews.removeAll { $0.view == nil }
		if !stageViews.contains(where: { $0.view === stage }) { stageViews.append(WeakView(stage)) }

		// In front of a page still on its way off the stage, without moving either view.
		for page in stage.subviews { page.layer?.zPosition = page === view ? 1 : 0 }
		guard view.superview !== stage else { return }
		view.frame = stage.bounds
		view.autoresizingMask = [.width, .height]
		stage.addSubview(view)
		view.layer?.zPosition = 1
	}

	private func detach(_ host: NSView) {
		for (id, weak) in hosts where weak.view === host {
			hosts[id] = nil
			if let view = pages.page(id)?.webView, view.superview === host { view.removeFromSuperview() }
		}
		chromiumSurface.detach(host)
	}

	// MARK: - Observation

	private func events(_ id: Tab.ID) -> AsyncStream<BrowserNavigation> {
		let token = UUID()
		let (stream, continuation) = AsyncStream<BrowserNavigation>.makeStream(bufferingPolicy: .bufferingNewest(1))
		observers[id, default: [:]][token] = continuation
		if engine(id) == .webKit, let page = pages.page(id) {
			continuation.yield(page.navigation)
		} else if let snapshot = chromium.snapshot(id) {
			continuation.yield(joined(snapshot.navigation, for: id))
		}
		ensureForwarder(id)
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.observers[id]?[token] = nil }
		}
		return stream
	}

	/// Passes the Chromium page's events on while the tab shows it, and follows its history
	/// entries, none missed, while it's kept at a site.
	private func ensureForwarder(_ id: Tab.ID) {
		guard forwarders[id] == nil else { return }
		let events = chromium.events(id)
		let entries = chromium.entryChanges(id)
		let forwarding = Task { [weak self] in
			for await navigation in events {
				guard let self, !Task.isCancelled else { return }
				self.forward(navigation, for: id)
			}
		}

		// The events keep only the newest: a page that leaves the kept site and comes straight
		// back may show only its return there (DEV-1063).
		let following = Task { [weak self] in
			for await navigation in entries {
				guard let self, !Task.isCancelled else { return }
				self.followEntry(navigation, for: id)
			}
		}
		let task = Task {
			await withTaskCancellationHandler {
				await forwarding.value
				await following.value
			} onCancel: {
				forwarding.cancel()
				following.cancel()
			}
		}
		forwarders[id] = task
		Task { [weak self] in
			await task.value

			// Only this subscription's own entry; a newer one stays.
			if self?.forwarders[id] == task { self?.forwarders[id] = nil }
		}
	}

	private func forward(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		guard engine(id) == .chromium else { return }

		// A page reopened with its saved history goes to its entry as soon as it shows the one it
		// reopened at (its history has come back by then, or never will), or fails to.
		if let reopen = reopens[id] {
			yield(joined(navigation, for: id), for: id)
			let reopened = Self.currentEntryAddress(of: navigation)?.hasWebScheme == true
			guard reopened || navigation.errorCode != nil else { return }

			reopens[id] = nil
			finishReopening(id, reopen, navigation)

			// A page at its entry already goes on as any report does.
			guard stepping[id] == nil, reopens[id] == nil else { return }
		}

		// A step under way ends once the page leaves the entry it stepped from.
		let shown = navigation.history.firstIndex(where: \.isCurrent)
		if let from = stepping[id], shown != from || navigation.errorCode != nil { stepping[id] = nil }

		// A reopened page that stepped to the entry before a typed address goes on to it there.
		if
			let next = navigationsAfterStep[id],
			shown == next.index,
			Self.committedAddress(of: navigation) != nil
		{
			navigationsAfterStep[id] = nil
			stepping[id] = next.index
			step(id, .navigate(next.url))
		}
		if followSharedHistory(navigation, for: id) { return }
		updateSharedSwipe(navigation, for: id)
		yield(joined(navigation, for: id), for: id)

		// A loaded address off the kept site, a local file's too, ends the keeping; only a loaded
		// address moves the page. The entry a reopened page steps away from does neither.
		guard holding(id) == nil else { return }
		if let url = Self.committedAddress(of: navigation) { followListedSite(id, at: url) }
	}

	/// A change of the Chromium page's current history entry, for keeping it at a site.
	private func followEntry(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		guard
			engine(id) == .chromium,
			reopens[id] == nil,
			holding(id) == nil,
			let entry = Self.currentEntry(of: navigation)
		else { return }

		noteKeptEntry(id, entry, isLoading: navigation.isLoading)
	}

	private func publish(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		revisions[id, default: 0] &+= 1
		sitePermissions.pageShows(navigation.url, in: id)

		// The tab's history follows the WebKit page's own entries (DEV-1293).
		if engine(id) == .webKit, var timeline = timelines[id], let run = timeline.liveRun {
			timeline.webKitReported(run: run, entries: navigation.history.filter { !SharedHistory.isShared($0.id) })
			timelines[id] = timeline
		}
		yield(navigation, for: id)
	}

	private func yield(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		for observer in observers[id, default: [:]].values { observer.yield(navigation) }
	}

	private func announce(
		_ id: Tab.ID,
		_ engine: PageEngine
	) {
		for observer in changeObservers.values { observer.yield(.init(tabID: id, engine: engine)) }
	}

	private func changes() -> AsyncStream<PageEngineChange> {
		let token = UUID()
		let (stream, continuation) = AsyncStream<PageEngineChange>.makeStream()
		changeObservers[token] = continuation
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.changeObservers[token] = nil }
		}
		return stream
	}

	private func protectedMediaRequests() -> AsyncStream<ProtectedMediaRequest> {
		let token = UUID()
		let (stream, continuation) = AsyncStream<ProtectedMediaRequest>.makeStream()
		mediaObservers[token] = continuation
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.mediaObservers[token] = nil }
		}
		return stream
	}
}

/// A listed site a tab is kept in Chromium at (DEV-1000), and where its page is in its history.
private struct ChromiumKeeping {
	/// The listed site, as the list names it.
	internal var site: String

	/// The history entry the page last showed at the site.
	internal var entryID: Int?

	/// The page showed an entry off the site while loading: a Back or Forward on its way, or a
	/// page that committed and still loads. Which of them shows when it loads or comes back.
	internal var isLeaving: Bool

	internal init(site: String) {
		self.site = site
		self.entryID = nil
		self.isLeaving = false
	}

	/// Whether `url` is the empty document a page the router opened shows before its first entry
	/// at the site: Chromium's initial `about:blank`. A move back to Chromium opens a new page, and
	/// that entry, loading or loaded, isn't the page leaving the site, so it ends no keeping
	/// (DEV-1188). Once the page has shown an entry at the site, an `about:` page is leaving it.
	internal func isOpening(_ url: URL) -> Bool {
		entryID == nil && url.scheme?.lowercased() == "about"
	}
}

/// A Chromium page reopening with its saved history (DEV-1293), and where it goes once it reports.
private struct Reopen {
	/// The entry the page reopens at: its index, address, and how many entries it had.
	internal var expected: (index: Int, url: URL, count: Int)

	/// The index of the entry it steps to; `expected`'s to stay.
	internal var target: Int

	/// An address it then navigates to, typed in WebKit.
	internal var navigation: URL?
}

/// Resumes a cookie read once: with the cookies, or with none when the time limit wins.
@MainActor
private final class CookieReply {
	private var continuation: CheckedContinuation<[HTTPCookie], Never>?

	internal init(_ continuation: CheckedContinuation<[HTTPCookie], Never>) {
		self.continuation = continuation
	}

	internal func resume(with cookies: [HTTPCookie]) {
		continuation?.resume(returning: cookies)
		continuation = nil
	}
}

private struct WeakView {
	internal weak var view: NSView?

	internal init(_ view: NSView) {
		self.view = view
	}
}

/// DEV-1188: where a Chromium page's failed protected media went, in the FairPlay log category
/// (`log stream --predicate 'subsystem == "dev.capturecontext.arx" AND category == "FairPlay"'`).
/// Never a page's address.
private let log: Logger = .init(subsystem: "dev.capturecontext.arx", category: "FairPlay")

// MARK: - Media (DEV-1366)

extension PageEngineRouter {
	/// Hands `control` to the media of the tab's WebKit page. False when it plays nothing.
	public func controlMedia(
		_ id: Tab.ID,
		_ control: WebKitPageMediaControl
	) -> Bool {
		pages.page(id)?.control(control) ?? false
	}

	/// Where the media of the tab's WebKit page is now, run on from its last report.
	public func mediaPosition(_ id: Tab.ID) -> WebKitPageMediaPosition? {
		guard let page = pages.page(id), let position = page.mediaPosition else { return nil }

		var now = position
		now.position = position.position(isPlaying: page.media?.isPlaying ?? false)
		return now
	}

	/// Passes a page's media on, and its going away once.
	internal func mediaChanged(
		_ id: Tab.ID,
		profile: Profile.ID?,
		isPrivate: Bool,
		to media: WebKitPageMedia?
	) {
		guard let media, let profile else {
			guard mediaTabs.remove(id) != nil, let profile else { return }

			onPageMedia?(id, profile, isPrivate, nil)
			return
		}
		mediaTabs.insert(id)
		onPageMedia?(id, profile, isPrivate, media)
	}
}

/// DEV-1293: what Chromium's own swipe hears of the WebKit page beside it, in the Swipe category.
/// Never a page's address.
private let swipeHistoryLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "Swipe")

// MARK: - App links (DEV-857)

extension PageEngineRouter {
	/// Offers a WebKit page's link for another app to the app, with a token the prompt checks
	/// before it opens or runs anything. A link nobody takes is dropped, as Chrome drops one no
	/// app on this Mac opens.
	internal func offerExternalLink(
		_ request: WebKitExternalLinkRequest,
		from page: WebKitPage,
		tab: Tab,
		isPrivate: Bool
	) {
		lastExternalLinkToken &+= 1
		let token = lastExternalLinkToken
		externalLinks[tab.id] = (token, page.automationDocument)
		_ = onExternalLink?(.init(
			sourceTabID: tab.id,
			profileID: tab.profileID,
			isPrivate: isPrivate,
			sourceDocumentRevision: page.automationDocument,
			sourceToken: token,
			link: request.url.absoluteString,
			sourceOrigin: request.sourceOrigin,
			hasUserGesture: request.hasUserGesture,
			isRedirect: request.isRedirect
		))
	}
}
