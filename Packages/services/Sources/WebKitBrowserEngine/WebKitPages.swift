import BoostsStore
import BrowserCore
import CryptoKit
import ElementPicker
import Foundation
import HiddenElementsStore
import WebKit

/// Every tab's WebKit page and every profile's WebKit data store (DEV-877).
///
/// Each ordinary profile has one persistent `WKWebsiteDataStore`, named by an identifier
/// derived from the profile's, and each private profile one non-persistent store that lasts
/// until the private window's profile is released. Nothing crosses between profiles.
@MainActor
public final class WebKitPages {
	private var pages: [Tab.ID: WebKitPage] = [:]
	private var persistentStores: [Profile.ID: WKWebsiteDataStore] = [:]
	private var privateStores: [Profile.ID: WKWebsiteDataStore] = [:]
	private let stores: WebKitDataStores

	/// Every page's downloads, for Arx's Downloads list (DEV-1357).
	public let downloads: WebKitDownloads

	/// Hidden web views in profiles' stores that resume paused downloads whose page has closed.
	private var downloadViews: [Profile.ID: WKWebView] = [:]

	/// Applies the content blocker's rules to pages, when there is one.
	public var contentRules: WebKitContentRules?

	/// Arx's page menu on every page's context menus (DEV-1199); nil keeps WebKit's own menu.
	public var pageMenu: WebKitPageMenu?

	/// Each profile's hidden elements (DEV-1019): every ordinary page hides its profile's as each
	/// document starts, and a change reaches the documents open now at once. Nil hides nothing.
	public var hiddenElements: HiddenElementsStore? {
		didSet {
			hiddenElementsObservation = hiddenElements?.observe { [weak self] profile in
				self?.hiddenElementsChanged(profile)
			}
			for page in pages.values where !page.isPrivate {
				page.setHiddenElements(hiddenElements?.sites(for: page.profileID) ?? [:])
			}
		}
	}

	private var hiddenElementsObservation: HiddenElementsStore.Observation?

	/// Each profile's Boosts (DEV-1555): every ordinary transparent page applies its profile's as
	/// each document starts, and a change reaches the documents open now at once. Nil applies none.
	public var boosts: BoostsStore? {
		didSet {
			boostsObservation = boosts?.observe { [weak self] profile in
				self?.boostsChanged(profile)
			}
			for page in pages.values where !page.isPrivate && page.isTransparent {
				page.setBoosts(boosts?.boosts(for: page.profileID) ?? [:], page: transparentPageStyle(page))
			}
		}
	}

	private var boostsObservation: BoostsStore.Observation?

	/// The blur behind faint bars and floating boxes, in CSS pixels, nil while it's off (DEV-1505
	/// round 3).
	public private(set) var transparentPageBlur: Double?

	/// The tabs whose pages show opaque on every site, their window in full screen (DEV-1505
	/// round 6).
	public private(set) var opaquePages: Set<Tab.ID> = []

	/// What a transparent page takes beside its Boosts: its profile's sites kept opaque, the blur,
	/// and whether it's opaque everywhere: its window in full screen, or Settings' Transparent
	/// websites is off (DEV-1505 round 7, DEV-1562), when only its profile's sites whose
	/// Transparency is On are.
	internal func transparentPageStyle(_ page: WebKitPage) -> BoostStyles.Page {
		let profile = darkPagesProfile(page)
		let fullScreen = opaquePages.contains(page.tabID)
		return .init(
			opaqueSites: Set(darkPages.opaqueSites(for: profile)),
			blur: transparentPageBlur,
			isOpaque: fullScreen || !darkPages.transparentByDefault,
			transparentSites: fullScreen ? [] : Set(darkPages.transparentSites(for: profile))
		)
	}

	/// Sets the tabs whose pages show opaque on every site: the pages that came in or left restyle
	/// now, without a reload.
	public func setOpaquePages(_ ids: Set<Tab.ID>) {
		guard ids != opaquePages else { return }

		let changed = ids.symmetricDifference(opaquePages)
		opaquePages = ids
		for page in pages.values where changed.contains(page.tabID) && !page.isPrivate && page.isTransparent {
			let set = boosts?.boosts(for: page.profileID) ?? [:]
			let style = transparentPageStyle(page)
			page.setBoosts(set, page: style)
			Task { @MainActor in await page.applyBoosts(set, page: style) }
		}
	}

	/// Sets the blur, nil for none: every transparent page follows now and as documents start.
	public func setTransparentPageBlur(_ radius: Double?) {
		let radius = radius.flatMap { $0 > 0 ? min($0, BoostStyles.maximumBlur) : nil }
		guard radius != transparentPageBlur else { return }

		transparentPageBlur = radius
		transparentPageStylesChanged()
	}

	/// The sites kept opaque or the blur changed: every ordinary transparent page follows.
	private func transparentPageStylesChanged() {
		for page in pages.values where !page.isPrivate && page.isTransparent {
			let set = boosts?.boosts(for: page.profileID) ?? [:]
			let style = transparentPageStyle(page)
			page.setBoosts(set, page: style)
			Task { @MainActor in await page.applyBoosts(set, page: style) }
		}
	}

	/// The buttons of a page's JavaScript alert and confirm dialogs, in the interface's language:
	/// the app sets them from its catalog (DEV-1291), which this package can't read.
	public var dialogButtons: WebKitDialogButtons = .untranslated

	/// The question a page that cancels its before-unload asks, for its site's host, in the
	/// interface's language (DEV-1361); the app sets it from its catalog.
	public var leaveQuestion: @MainActor (_ site: String) -> WebKitLeaveQuestion = { .untranslated(site: $0) }

	/// The profile's site icon for a page, as PNG data (DEV-1278): the swipe's history list shows
	/// it. The app answers from its icon store, as the sidebar's rows do; `mayFetch` lets a missing
	/// one be fetched from its site, which only an open list asks for. Private pages never ask.
	public var siteIcons: (@MainActor (Profile.ID, URL, _ mayFetch: Bool) -> AsyncStream<Data?>)?

	/// The zoom a page shows at an address, from its profile's site settings (DEV-1360); nil
	/// while it isn't known, which leaves the page's zoom as it is.
	internal var siteZoom: (@MainActor (WebKitPage, URL) -> Double?)?

	/// What dark pages darken (DEV-1369), as Chromium's pages have it.
	public private(set) var darkPages: DarkPagesConfiguration = .off

	/// The profile whose sites a page's dark pages follow: a private page's are its opener's.
	internal var darkPagesProfile: @MainActor (WebKitPage) -> Profile.ID = { $0.profileID }

	/// Whether Safari's Web Inspector can inspect pages, which puts WebKit's Inspect Element in
	/// their context menus (DEV-1199). Arx turns it on with developer mode.
	public var isInspectable: Bool = false {
		didSet {
			guard isInspectable != oldValue else { return }
			for page in pages.values { page.webView.isInspectable = isInspectable }
		}
	}

	public init(
		contentRules: WebKitContentRules? = nil,
		stores: WebKitDataStores = .live,
		downloads: WebKitDownloads = .init()
	) {
		self.contentRules = contentRules
		self.stores = stores
		self.downloads = downloads
		downloads.resumingWebView = { [weak self] profile, isPrivate in
			self?.downloadWebView(for: profile, isPrivate: isPrivate)
		}
	}

	public func page(_ id: Tab.ID) -> WebKitPage? { pages[id] }

	public var tabIDs: Set<Tab.ID> { Set(pages.keys) }

	/// The tab's page, made in its profile's store when it has none, or in `adopting`, a pop-up's
	/// view WebKit made in that store (DEV-1365).
	internal func make(
		_ tab: Tab,
		isPrivate: Bool,
		adopting view: WebKitPageView? = nil
	) -> WebKitPage {
		if let page = pages[tab.id] { return page }
		let page = if let view {
			WebKitPage(
				tabID: tab.id,
				profileID: tab.profileID,
				isPrivate: isPrivate,
				adopting: view
			)
		} else {
			WebKitPage(
				tabID: tab.id,
				profileID: tab.profileID,
				isPrivate: isPrivate,
				dataStore: dataStore(for: tab.profileID, isPrivate: isPrivate)
			)
		}
		page.willNavigate = { [weak self] page, url in
			self?.contentRules?.apply(
				to: page.webView.configuration.userContentController,
				profile: page.profileID,
				for: url
			)
		}
		page.onDownload = { [weak self] page, download in
			self?.downloads.adopt(download, from: .init(
				tabID: page.tabID,
				profileID: page.profileID,
				isPrivate: page.isPrivate,
				window: page.webView.window
			))
		}
		page.pageMenu = { [weak self] in self?.pageMenu }
		page.siteZoom = { [weak self, weak page] url in
			guard let self, let page else { return nil }
			return self.siteZoom?(page, url)
		}
		page.dialogButtons = { [weak self] in self?.dialogButtons ?? .untranslated }
		page.unload.question = { [weak self] site in self?.leaveQuestion(site) ?? .untranslated(site: site) }
		if !isPrivate {
			page.siteIcons = { [weak self, profileID = tab.profileID] url, mayFetch in
				self?.siteIcons?(profileID, url, mayFetch) ?? .finished
			}
		}
		page.webView.isInspectable = isInspectable
		if isPrivate {
			hiddenElements?.setPrivate(tab.profileID)
			boosts?.setPrivate(tab.profileID)
		} else {
			if let hiddenElements { page.setHiddenElements(hiddenElements.sites(for: tab.profileID)) }
			if page.isTransparent { page.setBoosts(boosts?.boosts(for: tab.profileID) ?? [:], page: transparentPageStyle(page)) }
		}
		page.darkening.tone = tone(page)
		pages[tab.id] = page
		return page
	}

	/// A profile's hidden elements changed: its pages hide the new set from their next document,
	/// and in the one they show now (DEV-1019).
	private func hiddenElementsChanged(_ profile: Profile.ID) {
		guard let hiddenElements else { return }

		let sites = hiddenElements.sites(for: profile)
		for page in pages.values where page.profileID == profile && !page.isPrivate {
			page.setHiddenElements(sites)
			Task { @MainActor in await page.applyHiddenElements(sites) }
		}
	}

	/// A profile's Boosts changed: its transparent pages apply the new set from their next
	/// document, and in the one they show now (DEV-1555).
	private func boostsChanged(_ profile: Profile.ID) {
		guard let boosts else { return }

		let set = boosts.boosts(for: profile)
		for page in pages.values where page.profileID == profile && !page.isPrivate && page.isTransparent {
			let style = transparentPageStyle(page)
			page.setBoosts(set, page: style)
			Task { @MainActor in await page.applyBoosts(set, page: style) }
		}
	}

	/// Darkens every page as `configuration` says, restyling open pages without reloading them.
	public func setDarkPages(_ configuration: DarkPagesConfiguration) {
		guard configuration != darkPages else { return }

		let opaqueChanged = configuration.opaqueSites != darkPages.opaqueSites
			|| configuration.transparentByDefault != darkPages.transparentByDefault
			|| configuration.transparentSites != darkPages.transparentSites
		darkPages = configuration
		for page in pages.values {
			page.darkening.tone = tone(page)
			page.applyDarkPages()
		}
		if opaqueChanged { transparentPageStylesChanged() }
	}

	private func tone(_ page: WebKitPage) -> (@MainActor (URL) -> PageTone)? {
		let profile = darkPagesProfile(page)
		guard darkPages.tonesAny(in: profile) else { return nil }

		let configuration = darkPages
		return { url in configuration.tone(of: url, in: profile) }
	}

	internal func close(_ id: Tab.ID) {
		pages.removeValue(forKey: id)?.close()
	}

	/// The pages `isIncluded` picks apply their site's zoom again, after it changed (DEV-1360).
	internal func applySiteZoom(where isIncluded: (WebKitPage) -> Bool) {
		for page in pages.values where isIncluded(page) {
			page.applySiteZoom()
		}
	}

	/// Lets a private profile's store go once its last page has closed: its cookies and site
	/// data go with it.
	public func releasePrivateProfile(_ id: Profile.ID) {
		guard !pages.values.contains(where: { $0.profileID == id }) else { return }
		downloadViews[id] = nil
		privateStores[id] = nil
		downloads.endPrivateSession(id)
	}

	/// A web view in the profile's store for resuming a download: a page of the profile's, or a
	/// hidden one. None for a private profile whose store has gone.
	private func downloadWebView(
		for id: Profile.ID,
		isPrivate: Bool
	) -> WKWebView? {
		if let page = pages.values.first(where: { $0.profileID == id }) { return page.webView }
		if let view = downloadViews[id] { return view }
		if isPrivate, privateStores[id] == nil { return nil }
		let configuration = WKWebViewConfiguration()
		configuration.websiteDataStore = dataStore(for: id, isPrivate: isPrivate)
		let view = WKWebView(frame: .zero, configuration: configuration)
		downloadViews[id] = view
		return view
	}

	/// Removes an ordinary profile's WebKit data, for a profile that's being deleted.
	public func removeData(of id: Profile.ID) async {
		for page in pages.values where page.profileID == id {
			close(page.tabID)
		}
		downloadViews[id] = nil
		persistentStores[id] = nil
		try? await stores.remove(Self.dataStoreIdentifier(for: id))
	}

	/// Clears a profile's WebKit data with the same choices as its Chromium data: cookies and
	/// site storage, the cache, or both, since a moment (nil for all time), for one site
	/// (its registrable domain and subdomains) or every site. History, downloads, autofill and
	/// site settings have no WebKit store of their own.
	public func clearData(
		of id: Profile.ID,
		isPrivate: Bool,
		kinds: Set<BrowsingDataKind>,
		since: Date? = nil,
		site: String? = nil
	) async {
		let types = Self.dataTypes(kinds)
		guard !types.isEmpty, let store = await existingDataStore(for: id, isPrivate: isPrivate)
		else { return }
		guard let site, !site.isEmpty else {
			await store.removeData(ofTypes: types, modifiedSince: since ?? .distantPast)
			return
		}
		let domain = site.lowercased()
		let records = await store.dataRecords(ofTypes: types).filter { record in
			let name = record.displayName.lowercased()
			return name == domain || name.hasSuffix("." + domain)
		}
		guard !records.isEmpty else { return }
		await store.removeData(ofTypes: types, for: records)
	}

	internal static func dataTypes(_ kinds: Set<BrowsingDataKind>) -> Set<String> {
		let caches: Set<String> = [
			WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache,
		]
		var types: Set<String> = []
		if kinds.contains(.cookies) { types.formUnion(WKWebsiteDataStore.allWebsiteDataTypes().subtracting(caches)) }
		if kinds.contains(.cache) { types.formUnion(caches) }
		return types
	}

	/// Copies cookies into the profile's store before a page moves there. A cookie WebKit
	/// already has (the same name, domain and path) stays: a sign-in or refresh in WebKit is
	/// newer than Chromium's copy.
	internal func importCookies(
		_ cookies: [HTTPCookie],
		profileID: Profile.ID,
		isPrivate: Bool
	) async {
		guard !cookies.isEmpty else { return }
		let store = dataStore(for: profileID, isPrivate: isPrivate).httpCookieStore
		let existing = Set(await store.allCookies().map(Self.cookieKey))
		for cookie in cookies where !existing.contains(Self.cookieKey(cookie)) {
			await store.setCookie(cookie)
		}
	}

	/// The cookies an ordinary profile's WebKit store sends to `host`, for the engine switch's
	/// copy back to Chromium. None when the profile has no WebKit store yet: reading would make one.
	internal func siteCookies(
		for host: String,
		profileID: Profile.ID
	) async -> [HTTPCookie] {
		guard let store = await existingDataStore(for: profileID, isPrivate: false) else { return [] }
		return await store.httpCookieStore.allCookies().filter { WebKitCookieSync.matches($0, host: host) }
	}

	internal static func cookieKey(_ cookie: HTTPCookie) -> String {
		"\(cookie.name)\u{0}\(cookie.domain.lowercased())\u{0}\(cookie.path)"
	}

	/// The profile's store when WebKit has one, without making one: a private profile's lives
	/// only while its pages do, and making an ordinary profile's would write it to disk.
	private func existingDataStore(
		for id: Profile.ID,
		isPrivate: Bool
	) async -> WKWebsiteDataStore? {
		if isPrivate { return privateStores[id] }
		if let store = persistentStores[id] { return store }
		guard await stores.identifiers().contains(Self.dataStoreIdentifier(for: id))
		else { return nil }

		return dataStore(for: id, isPrivate: false)
	}

	internal func dataStore(
		for id: Profile.ID,
		isPrivate: Bool
	) -> WKWebsiteDataStore {
		if isPrivate {
			if let store = privateStores[id] { return store }
			let store = WKWebsiteDataStore.nonPersistent()
			privateStores[id] = store
			return store
		}
		if let store = persistentStores[id] { return store }
		let store = stores.make(Self.dataStoreIdentifier(for: id))
		persistentStores[id] = store
		return store
	}

	/// The WebKit store's identifier for a profile: a name-based UUID, so it never equals an
	/// identifier anything else uses for the profile.
	///
	/// A profile merged into iCloud's uses this Mac's alias for it (DEV-1216), so its pages keep the
	/// merged profile's website data.
	public static func dataStoreIdentifier(for id: Profile.ID) -> UUID {
		let storage: UUID = ProfileStorageAliases.shared.storageID(for: id.rawValue)
		let digest = SHA256.hash(data: Data("dev.capturecontext.arx.webkit|\(storage.uuidString)".utf8))
		var bytes = Array(digest.prefix(16))
		bytes[6] = (bytes[6] & 0x0F) | 0x50
		bytes[8] = (bytes[8] & 0x3F) | 0x80
		return UUID(uuid: (
			bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
			bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
		))
	}
}

/// How ``WebKitPages`` reaches WebKit's per-profile data stores. Tests replace it, so they never
/// write a store to disk.
public struct WebKitDataStores {
	/// The persistent store for an identifier, made on disk when it isn't there.
	public var make: @MainActor (UUID) -> WKWebsiteDataStore

	/// The identifiers of the stores on disk.
	public var identifiers: @MainActor () async -> [UUID]

	/// Deletes a store and its data. It must have no pages.
	public var remove: @MainActor (UUID) async throws -> Void

	public init(
		make: @escaping @MainActor (UUID) -> WKWebsiteDataStore,
		identifiers: @escaping @MainActor () async -> [UUID],
		remove: @escaping @MainActor (UUID) async throws -> Void
	) {
		self.make = make
		self.identifiers = identifiers
		self.remove = remove
	}

	public static var live: Self {
		.init(
			make: { WKWebsiteDataStore(forIdentifier: $0) },
			identifiers: {
				prepareWebKit()
				return await withCheckedContinuation { continuation in
					WKWebsiteDataStore.fetchAllDataStoreIdentifiers { continuation.resume(returning: $0) }
				}
			},
			remove: { identifier in
				prepareWebKit()
				try await WKWebsiteDataStore.remove(forIdentifier: identifier)
			}
		)
	}

	/// WebKit's class methods for identified stores (`remove(forIdentifier:)`,
	/// `fetchAllDataStoreIdentifiers`) don't set WebKit up. Called before anything else WebKit in
	/// the process, as profile retirement or Clear History does when no page has used WebKit,
	/// their work finishes on WebKit's I/O queue by dispatching to a main run loop WebKit never
	/// made, and the app crashes (SIGSEGV in `WTF::RunLoop::dispatch`). Making a store object
	/// first sets WebKit up; a non-persistent one writes nothing to disk.
	@MainActor
	private static var webKitIsReady: Bool = false

	@MainActor
	private static func prepareWebKit() {
		guard !webKitIsReady else { return }
		_ = WKWebsiteDataStore.nonPersistent()
		webKitIsReady = true
	}
}
