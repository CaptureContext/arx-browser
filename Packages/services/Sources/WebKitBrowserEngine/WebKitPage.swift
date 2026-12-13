import AppKit
import BrowserCore
import WebKit

/// One tab's page in WebKit (DEV-877): a `WKWebView` in its profile's data store, with Safari's
/// user agent, Arx's page full screen in the tab's window (#3) and WebKit's own Picture in Picture.
@MainActor
public final class WebKitPage: NSObject {
	public let tabID: Tab.ID
	public let profileID: Profile.ID
	public let isPrivate: Bool
	public let webView: WKWebView

	/// What the page shows now, reported to the router after every change.
	public internal(set) var navigation: BrowserNavigation

	/// The tab's history before this page's first entry, nearest first (DEV-1293): the Chromium
	/// pages and other WebKit pages it showed. Back from the first entry, and the history list,
	/// reach them through `onShared`.
	internal var sharedBehind: [SharedHistory.Foreign] = [] {
		didSet { publish() }
	}

	/// The tab's history after this page's last entry, nearest first (DEV-1293): it comes right
	/// after the entry the page showed when the tab left it, in place of WebKit's entries after
	/// that one, and Forward from there reaches it.
	internal var sharedAhead: [SharedHistory.Foreign] = [] {
		didSet {
			hasForwardEdge = false
			captureForwardEdge()
			publish()
		}
	}

	/// Where the entry the shared history ahead comes after is, from the current one, when it's set.
	internal var sharedAheadEdgeOffset: Int = 0

	/// The entry the shared history ahead comes after, and the one WebKit had after it then. A
	/// navigation from there to another page replaces them, and the shared history ahead with them.
	private weak var forwardEdge: WKBackForwardListItem?
	private weak var forwardEdgeNext: WKBackForwardListItem?
	private var forwardEdgeHasNext = false
	private var hasForwardEdge = false

	internal var onNavigation: (@MainActor (BrowserNavigation) -> Void)?

	/// A change of the page's colors alone (DEV-1101), which `onNavigation` doesn't hear: the page's
	/// session, and what it authorized, stay as they were.
	internal var onColors: (@MainActor (BrowserNavigation) -> Void)?

	/// A link or script asked for a new window; the app opens it as a tab in WebKit. The flag is
	/// true when the page asked on its own (`WebKitPage.isPageRequest`), not the person with a
	/// modifier key or the middle button, and not for a popup it sizes (DEV-1312).
	internal var onNewTab: (@MainActor (URL, Bool) -> Void)?

	/// Back, Forward or the history list reached an entry of the shared history (DEV-1293), by its
	/// id: `SharedHistory.behindID` counting down, `aheadID` counting up, nearest first.
	internal var onShared: (@MainActor (Int) -> Void)?

	/// A navigation replaced the entries the shared history ahead came after, which it drops.
	internal var onSharedAheadCut: (@MainActor () -> Void)?

	/// Called before each main-frame navigation with its URL, so content rules can follow the
	/// site's own exception.
	internal var willNavigate: (@MainActor (WebKitPage, URL) -> Void)?

	/// Arx's page menu for this page's context menus (DEV-1199); none keeps WebKit's own.
	internal var pageMenu: (@MainActor () -> WebKitPageMenu?)?
	internal var dialogButtons: @MainActor () -> WebKitDialogButtons = { .untranslated }

	/// Shows a page's JavaScript dialog and answers which button was chosen and the text field's
	/// text (DEV-1363). Nil shows Arx's sheet; tests answer without a window.
	internal var presentDialog: (@MainActor (WebKitPageDialog) async -> WebKitPageDialog.Answer)?

	/// The JavaScript dialog the page is waiting on, for agents to read and answer (DEV-1375).
	internal var pendingDialog: WebKitPendingDialog?

	/// The child frames that told Arx they exist, for agents (DEV-1375).
	internal var knownFrames: [WKFrameInfo] = []

	/// The child frames of the latest read, by the ID agents know each by.
	internal var automationFrames: [String: WKFrameInfo] = [:]

	/// The file chooser the page is waiting on, for an agent's upload to answer (DEV-1375).
	internal var fileChooser: WebKitPendingFileChooser?

	/// The files an agent's upload hands the chooser its click opens; empty cancels it.
	internal var armedUpload: [URL]?

	/// A page's site icon from its profile's icons, as PNG data (DEV-1278), for the swipe's history
	/// list; `mayFetch` lets a missing one be fetched from its site. Private pages have none: they
	/// never read or fill the profile's icons.
	internal var siteIcons: (@MainActor (URL, _ mayFetch: Bool) -> AsyncStream<Data?>)?

	/// The zoom the profile's site settings give a page at an address (DEV-1360), applied as each
	/// document commits; nil while they aren't known, which keeps the page's zoom.
	internal var siteZoom: (@MainActor (URL) -> Double?)?
	private var errorCode: Int?

	/// Each find step's number, so a step that finishes after a later one doesn't report (DEV-1358).
	internal var findSerial: Int = 0

	/// Whether the main frame's response being committed is a PDF, which WebKit shows in its viewer
	/// (DEV-1101); nil until a response arrives. A page WebKit restores from its back/forward cache
	/// commits without one.
	private var pendingResponseIsPDF: Bool?

	/// The history entries whose document is a PDF, so a restored entry keeps its kind.
	private let pdfEntries: NSHashTable<WKBackForwardListItem> = .weakObjects()
	private var observations: [NSKeyValueObservation] = []

	/// Arx's own back and forward swipe (DEV-1203); nil with `ARX_WEBKIT_SWIPE` off, where WebKit's
	/// own swipe runs.
	internal let historySwipe: WebKitHistorySwipe?

	/// A navigation became a download (DEV-1357); the pages' shared ``WebKitDownloads`` lists it.
	internal var onDownload: (@MainActor (WebKitPage, WKDownload) -> Void)?

	/// Whether the person typed into the page, and the before-unload question being asked (DEV-1361).
	internal let unload: WebKitPageUnload = .init()

	/// Dark pages on this page (DEV-1369).
	internal let darkening: WebKitPageDarkening = .init()

	/// Answers the page's request for the camera or microphone (DEV-1362): the requesting
	/// frame's origin, the page's and what it asks for. Without one the page gets neither.
	internal var mediaCapture: (@MainActor (
		_ origin: WKSecurityOrigin,
		_ frame: WKFrameInfo,
		WKMediaCaptureType
	) async -> Bool)?

	/// Whether a page at an address may open windows without a click, by the pop-ups site
	/// setting (DEV-1362). Without one only a click opens them, as WebKit does on its own.
	internal var allowsPopups: (@MainActor (URL?) -> Bool)?

	/// A script opened a window at an address, in the view WebKit made for it (DEV-1365), which
	/// keeps the window's `window.opener`; the flag is `onNewTab`'s. The app opens the tab, which
	/// adopts the view. Without one, the window opens as a new page through `onNewTab`, without
	/// an opener.
	internal var onPopup: (@MainActor (WebKitPageView, URL, Bool) -> Void)?

	/// The page closed itself with `window.close()`, which WebKit allows only for a window a
	/// script opened (DEV-1365).
	internal var onCloseRequest: (@MainActor () -> Void)?

	/// What the page plays now, from its media script (DEV-1366); nil when it plays nothing.
	public internal(set) var media: WebKitPageMedia?

	/// Where that media was at its last report.
	public internal(set) var mediaPosition: WebKitPageMediaPosition?

	/// Hears each change to `media`.
	internal var onMedia: (@MainActor (WebKitPageMedia?) -> Void)?

	/// Whether the page shows an element in Arx's page full screen (#3), which fills the tab's
	/// window rather than WebKit's own full-screen window.
	public internal(set) var isInPageFullScreen: Bool = false

	/// Hears the page enter and leave Arx's page full screen.
	internal var onFullScreen: (@MainActor (Bool) -> Void)?

	/// WebKit's own full-screen window gave the web view back (#4).
	internal var onNativeFullScreenEnded: (@MainActor () -> Void)?

	/// A link for another app (`mailto:`, `slack://`, …) the page asked to follow: the router
	/// offers it to the app's App Links prompt, as a Chromium page's. Nothing follows it here.
	internal var onExternalLink: (@MainActor (WebKitExternalLinkRequest) -> Void)?

	/// Counts the main frame's documents, so each document's media is a track of its own.
	internal var mediaDocument: UInt64 = 1

	/// The user script that hides the profile's hidden elements as each document starts (DEV-1019).
	internal var hiddenElementsScript: WKUserScript?

	/// Whether the page is transparent (DEV-1505), which Boosts' background factors need.
	internal private(set) var isTransparent: Bool = false

	/// The user script that applies the profile's Boosts as each document starts (DEV-1555).
	internal var boostsScript: WKUserScript?

	/// The state of a site permission for an origin the page's site-access shim asks about, the
	/// person asked when the flag says so and the site is set to ask. Without one the page gets
	/// no location, notifications or clipboard reads.
	internal var sitePermission: (@MainActor (
		SitePermission,
		_ origin: String,
		_ asks: Bool
	) async -> WebKitSiteAccessState)?

	/// A position for a page its site's setting let have one.
	internal var locate: (@MainActor (_ precise: Bool, _ maximumAge: Duration) async throws(WebKitLocationFailure) -> WebKitPosition)?

	/// Shows a page's notification; false when it couldn't be posted.
	internal var notify: (@MainActor (WebKitPageNotification) async -> Bool)?

	/// The page closed its notification.
	internal var closeNotification: (@MainActor (String) -> Void)?

	/// The pasteboard clipboard reads come from; tests and the app smoke use one of their own.
	public var pasteboard: NSPasteboard = .general

	/// Counts the main frame's documents, so a notification click after the page moved on finds
	/// its page gone.
	internal var siteAccessDocument: UInt64 = 1

	/// The frame that showed each of the page's notifications, where its `click` fires.
	internal var notificationFrames: [String: WKFrameInfo] = [:]

	internal convenience init(
		tabID: Tab.ID,
		profileID: Profile.ID,
		isPrivate: Bool,
		dataStore: WKWebsiteDataStore,
		swipes: Bool = FeatureFlag.webKitSwipe.isOn()
	) {
		self.init(
			tabID: tabID,
			profileID: profileID,
			isPrivate: isPrivate,
			adopting: WebKitPageView(frame: .zero, configuration: Self.configuration(dataStore)),
			swipes: swipes
		)
	}

	/// The tab's page in a view WebKit already made: a pop-up another page opened, which keeps its
	/// `window.opener` and is already loading (DEV-1365).
	internal init(
		tabID: Tab.ID,
		profileID: Profile.ID,
		isPrivate: Bool,
		adopting view: WebKitPageView,
		swipes: Bool = FeatureFlag.webKitSwipe.isOn(),
		transparent: Bool = FeatureFlag.transparentPages.isOn()
	) {
		self.tabID = tabID
		self.profileID = profileID
		self.isPrivate = isPrivate
		self.navigation = .init(engine: .webKit)
		self.webView = view
		self.historySwipe = swipes ? WebKitHistorySwipe() : nil
		super.init()
		view.willOpenMenu = { [weak self] menu in self?.willOpenMenu(menu) }
		webView.navigationDelegate = self
		webView.uiDelegate = self
		webView.allowsBackForwardNavigationGestures = historySwipe == nil
		if let historySwipe { installSwipe(historySwipe, in: view) }
		webView.allowsMagnification = true
		webView.autoresizingMask = [.width, .height]
		watchTypedInput()
		watchFrames()
		watchMedia()
		watchFullScreen()
		watchSiteAccess()
		observe()
		if transparent {
			isTransparent = true
			makeTransparent()
		}
	}

	/// Safari's application name for the user agent, from the installed Safari, so sites see
	/// the same browser they test with. Falls back to a recent version.
	internal static let safariApplicationName: String = {
		let info = Bundle(path: "/Applications/Safari.app")?.infoDictionary
		let version = info?["CFBundleShortVersionString"] as? String ?? "26.0"
		return "Version/\(version) Safari/605.1.15"
	}()

	private static func configuration(_ dataStore: WKWebsiteDataStore) -> WKWebViewConfiguration {
		let configuration = WKWebViewConfiguration()
		configuration.websiteDataStore = dataStore
		configuration.applicationNameForUserAgent = safariApplicationName
		configuration.preferences.isElementFullscreenEnabled = true
		configuration.preferences.isFraudulentWebsiteWarningEnabled = true
		// A Mac's WebKit lets pages open windows without a click by default; a page may only once
		// its site's pop-ups setting says so (DEV-1362).
		configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
		configuration.defaultWebpagePreferences.preferredContentMode = .desktop
		return configuration
	}

	// MARK: - Commands

	public func load(_ url: URL) {
		errorCode = nil
		webView.load(URLRequest(url: url))
	}

	public func goBack() {
		if webView.canGoBack {
			webView.goBack()
		} else if !sharedBehind.isEmpty {
			onShared?(SharedHistory.behindID)
		}
	}

	public func goForward() {
		if !sharedAhead.isEmpty, forwardItems.isEmpty {
			onShared?(SharedHistory.aheadID)
		} else if webView.canGoForward {
			webView.goForward()
		}
	}

	/// WebKit's entries after the current one that Forward reaches before the shared history ahead,
	/// or all of them without one.
	internal var forwardItems: [WKBackForwardListItem] {
		let list = webView.backForwardList
		guard !sharedAhead.isEmpty else { return list.forwardList }
		return itemsBeforeShared(in: list) ?? list.forwardList
	}

	private func captureForwardEdge() {
		let list = webView.backForwardList
		guard !sharedAhead.isEmpty, !hasForwardEdge, let current = list.currentItem else { return }
		let offset = list.item(at: sharedAheadEdgeOffset) == nil ? 0 : sharedAheadEdgeOffset
		forwardEdge = list.item(at: offset) ?? current
		forwardEdgeNext = list.item(at: offset + 1)
		forwardEdgeHasNext = forwardEdgeNext != nil
		hasForwardEdge = true
	}

	/// The entries from the current one's next to the one the shared history ahead comes after; nil
	/// when the page navigated past it or replaced what came after it, which drops that history.
	private func itemsBeforeShared(in list: WKBackForwardList) -> [WKBackForwardListItem]? {
		captureForwardEdge()
		guard hasForwardEdge else { return [] }
		guard let current = list.currentItem else { return [] }
		let items = list.backList + [current] + list.forwardList
		guard let edge = forwardEdge, let index = items.firstIndex(where: { $0 === edge }) else { return nil }
		let next = items.indices.contains(index + 1) ? items[index + 1] : nil
		let holds = forwardEdgeHasNext ? next != nil && next === forwardEdgeNext : next == nil
		let currentIndex = list.backList.count
		guard holds, currentIndex <= index else { return nil }
		return Array(items[(currentIndex + 1) ..< (index + 1)])
	}

	/// Shows the history WebKit saved for the tab (DEV-1293) at the entry it showed, or loads `url`
	/// afresh when there's none.
	internal func restore(
		_ state: Any?,
		url: URL
	) {
		errorCode = nil
		guard let state else { return load(url) }
		webView.interactionState = state
	}

	public func reload(bypassingCache: Bool) {
		errorCode = nil
		if bypassingCache {
			webView.reloadFromOrigin()
		} else {
			webView.reload()
		}
	}

	public func stop() { webView.stopLoading() }

	/// `id` is the entry's offset from the current one, as `navigation.history` numbers them, or
	/// the Chromium page behind or ahead of them (`SharedHistory`).
	public func goToEntry(_ id: Int) {
		if let index = SharedHistory.behindIndex(id) {
			if sharedBehind.indices.contains(index) { onShared?(id) }
			return
		}
		if let index = SharedHistory.aheadIndex(id) {
			if sharedAhead.indices.contains(index) { onShared?(id) }
			return
		}
		guard let item = webView.backForwardList.item(at: id) else { return }
		webView.go(to: item)
	}

	/// Leaves the page's element full screen, as Escape would (DEV-949): Arx's own (#3), or
	/// WebKit's, which a video's native controls can still open. Nothing happens when the page
	/// isn't in full screen.
	public func exitFullScreen() {
		leavePageFullScreen()
		guard webView.fullscreenState != .notInFullscreen else { return }

		webView.closeAllMediaPresentations {}
	}

	/// Puts Arx's page items in a context menu WebKit is about to open (DEV-1199), with Exit
	/// Full Screen first while the page is in full screen.
	private func willOpenMenu(_ menu: NSMenu) {
		guard let pageMenu = pageMenu?() else { return }

		var exitFullScreen: (@MainActor () -> Void)?
		if isInPageFullScreen || webView.fullscreenState != .notInFullscreen {
			exitFullScreen = { [weak self] in self?.exitFullScreen() }
		}
		pageMenu.adjust(menu, for: tabID, exitFullScreen: exitFullScreen)
	}

	public func close() {
		observations = []
		pendingDialog?.cancel()
		pendingDialog = nil
		fileChooser?.finish(nil)
		fileChooser = nil
		armedUpload = nil
		(webView as? WebKitPageView)?.windowWaiters = []
		stopWatchingTypedInput()
		stopWatchingFrames()
		stopWatchingMedia()
		stopWatchingFullScreen()
		stopWatchingSiteAccess()
		webView.stopLoading()
		webView.navigationDelegate = nil
		webView.uiDelegate = nil
		webView.removeFromSuperview()
		onNavigation = nil
		onColors = nil
		onNewTab = nil
		onShared = nil
		onSharedAheadCut = nil
		willNavigate = nil
		siteZoom = nil
		darkening.darkens = nil
		pageMenu = nil
		mediaCapture = nil
		allowsPopups = nil
		onPopup = nil
		onCloseRequest = nil
		(webView as? WebKitPageView)?.willOpenMenu = nil
		if let historySwipe {
			historySwipe.invalidate()
			(webView as? WebKitPageView)?.historySwipe = nil
			webView.configuration.userContentController.removeScriptMessageHandler(
				forName: WebKitSwipeScript.handlerName,
				contentWorld: WebKitSwipeScript.world
			)
		}
	}

	// MARK: - Navigation

	private func observe() {
		observations = [
			webView.observe(\.url) { [weak self] _, _ in self?.changed() },
			webView.observe(\.title) { [weak self] _, _ in self?.changed() },
			webView.observe(\.isLoading) { [weak self] _, _ in self?.changed() },
			webView.observe(\.canGoBack) { [weak self] _, _ in self?.changed() },
			webView.observe(\.canGoForward) { [weak self] _, _ in self?.changed() },
			// DEV-1101: Match site follows the page's colors.
			webView.observe(\.themeColor) { [weak self] _, _ in self?.changed() },
			webView.observe(\.underPageBackgroundColor) { [weak self] _, _ in self?.changed() },
			webView.observe(\.fullscreenState) { [weak self] _, _ in self?.nativeFullScreenChanged() },
		]
	}

	/// WebKit reports its properties on the main thread.
	nonisolated private func changed() {
		MainActor.assumeIsolated { publish() }
	}

	internal func publish() {
		let list = webView.backForwardList
		var forwardItems = list.forwardList
		if !sharedAhead.isEmpty {
			guard let items = itemsBeforeShared(in: list) else {
				// Publishes again without it, once the router has dropped it too.
				onSharedAheadCut?()
				sharedAhead = []
				return
			}
			forwardItems = items
		}
		var history: [BrowserNavigation.Entry] = []
		for (offset, item) in list.backList.enumerated() {
			history.append(.init(
				id: offset - list.backList.count,
				url: item.url,
				title: item.title ?? "",
				isCurrent: false
			))
		}
		if let current = list.currentItem {
			history.append(.init(id: 0, url: current.url, title: current.title ?? "", isCurrent: true))
		}
		for (offset, item) in forwardItems.enumerated() {
			history.append(.init(id: offset + 1, url: item.url, title: item.title ?? "", isCurrent: false))
		}

		// The rest of the tab's history on either side, which the history list offers as the router
		// reaches it (DEV-1293).
		let behind = sharedBehind.enumerated().reversed().map { index, entry in
			BrowserNavigation.Entry(id: SharedHistory.behindID - index, url: entry.url, title: entry.title, isCurrent: false)
		}
		history.insert(contentsOf: behind, at: 0)
		history += sharedAhead.enumerated().map { index, entry in
			BrowserNavigation.Entry(id: SharedHistory.aheadID + index, url: entry.url, title: entry.title, isCurrent: false)
		}
		let previous = navigation

		// A swipe never outlives the page it began on.
		if webView.url != previous.url { historySwipe?.invalidate() }
		navigation = .init(
			url: webView.url ?? navigation.url,
			title: webView.title ?? "",
			isLoading: webView.isLoading,
			errorCode: errorCode,
			findResult: navigation.findResult,
			canGoBack: webView.canGoBack || !sharedBehind.isEmpty,
			canGoForward: !forwardItems.isEmpty || !sharedAhead.isEmpty,
			history: history,
			engine: .webKit,
			colors: colors
		)
		var recolored = previous
		recolored.colors = navigation.colors
		if previous.colors != navigation.colors, recolored == navigation {
			onColors?(navigation)
		} else {
			onNavigation?(navigation)
		}
	}

	/// The current history entry shows a PDF.
	private var showsPDF: Bool {
		webView.backForwardList.currentItem.map(pdfEntries.contains) ?? false
	}

	/// The page's theme color for its light or dark scheme, and its background:
	/// `underPageBackgroundColor` follows the page's own until an app sets one, which Arx doesn't.
	/// None for a PDF: the viewer's grey isn't the site's, as the Chromium engine reports it.
	private var colors: PageColors {
		guard !showsPDF else { return .none }

		return .init(
			themeARGB: webView.themeColor.flatMap(Self.argb),
			backgroundARGB: Self.argb(webView.underPageBackgroundColor)
		)
	}

	/// `0xAARRGGBB` in sRGB, as the Chromium engine reports colors; nil for a pattern or a color
	/// that has no sRGB form.
	private static func argb(_ color: NSColor) -> UInt32? {
		guard let color = color.usingColorSpace(.sRGB) else { return nil }
		func byte(_ component: CGFloat) -> UInt32 {
			UInt32((min(max(component, 0), 1) * 255).rounded())
		}
		return byte(color.alphaComponent) << 24
		| byte(color.redComponent) << 16
		| byte(color.greenComponent) << 8
		| byte(color.blueComponent)
	}

	private func fail(_ error: any Error) {
		let error = error as NSError

		// A cancelled load, or one a download or policy decision interrupted, isn't a failure.
		if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
		if error.domain == WKError.errorDomain, error.code == 102 { return }
		errorCode = Self.netErrorCode(error)
		publish()
	}

	/// Chromium's net error for a WebKit or URL loading error, so the page shows Arx's own
	/// failure page as it does for Chromium pages.
	internal static func netErrorCode(_ error: NSError) -> Int {
		guard error.domain == NSURLErrorDomain else { return -2 }
		switch error.code {
		case NSURLErrorTimedOut: return -7
		case NSURLErrorCannotConnectToHost: return -102
		case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return -105
		case NSURLErrorNotConnectedToInternet: return -106
		case NSURLErrorSecureConnectionFailed: return -107
		case NSURLErrorNetworkConnectionLost: return -100
		case NSURLErrorServerCertificateHasBadDate: return -201
		case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot: return -202
		case NSURLErrorServerCertificateNotYetValid: return -201
		default: return -2
		}
	}
}

// MARK: - WKNavigationDelegate

extension WebKitPage: WKNavigationDelegate {
	public func webView(
		_ webView: WKWebView,
		decidePolicyFor navigationAction: WKNavigationAction,
		preferences: WKWebpagePreferences
	) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
		guard let url = navigationAction.request.url
		else { return (.cancel, preferences) }

		if navigationAction.shouldPerformDownload { return (.download, preferences) }
		let scheme = url.scheme?.lowercased() ?? ""

		// Other apps' links (mailto:, zoommtg:, …) aren't followed here: they go to the App Links
		// prompt, which asks, opens the app or runs its handler.
		guard ["http", "https", "about", "blob", "data", "file"].contains(scheme) else {
			onExternalLink?(.init(navigationAction, url: url))
			return (.cancel, preferences)
		}

		if navigationAction.targetFrame == nil {
			// A script's window may have a popup's size, which only `createWebViewWith` sees, so
			// it goes on there (DEV-1312). A link or a form has none and opens here.
			if Self.isScriptWindow(navigationAction.navigationType) { return (.allow, preferences) }
			onNewTab?(url, Self.isPageRequest(navigationAction, windowFeatures: nil))
			return (.cancel, preferences)
		}
		if navigationAction.targetFrame?.isMainFrame == true {
			errorCode = nil
			willNavigate?(self, url)
		}
		return (.allow, preferences)
	}

	public func webView(
		_ webView: WKWebView,
		decidePolicyFor navigationResponse: WKNavigationResponse
	) async -> WKNavigationResponsePolicy {
		guard navigationResponse.canShowMIMEType else { return .download }

		if navigationResponse.isForMainFrame {
			pendingResponseIsPDF = navigationResponse.response.mimeType?.lowercased() == "application/pdf"
			prepareDarkPages(for: navigationResponse.response.url)
			// Before the document parses: its scripts run before the page hears it committed.
			applyPopupSetting(for: navigationResponse.response.url)
		}
		return .allow
	}

	public func webView(
		_ webView: WKWebView,
		navigationAction: WKNavigationAction,
		didBecome download: WKDownload
	) {
		onDownload?(self, download)
	}

	public func webView(
		_ webView: WKWebView,
		navigationResponse: WKNavigationResponse,
		didBecome download: WKDownload
	) {
		applyPopupSetting(for: webView.backForwardList.currentItem?.url ?? URL(string: "about:blank"))
		onDownload?(self, download)
	}

	public func webView(
		_ webView: WKWebView,
		didFailProvisionalNavigation navigation: WKNavigation!,
		withError error: any Error
	) {
		pendingResponseIsPDF = nil
		applyPopupSetting(for: webView.backForwardList.currentItem?.url ?? URL(string: "about:blank"))
		fail(error)
	}

	/// A new main-frame navigation starts without a response, so one an abandoned navigation left
	/// never marks the entry the next one commits (DEV-1101).
	public func webView(
		_ webView: WKWebView,
		didStartProvisionalNavigation navigation: WKNavigation!
	) {
		pendingResponseIsPDF = nil

		// A held swipe was admitted by the document that's leaving (DEV-1203).
		historySwipe?.invalidate()
	}

	public func webView(
		_ webView: WKWebView,
		didFail navigation: WKNavigation!,
		withError error: any Error
	) {
		fail(error)
	}

	/// The committed document's kind goes with its history entry (DEV-1101). A restore from the
	/// back/forward cache has no response, and the entry keeps the kind it had.
	public func webView(
		_ webView: WKWebView,
		didCommit navigation: WKNavigation!
	) {
		defer { pendingResponseIsPDF = nil }
		historySwipe?.invalidate()
		applySiteZoom()
		applyDarkPages()
		didCommitDocument()
		mediaDocumentCommitted()
		fullScreenDocumentCommitted()
		siteAccessDocumentCommitted()

		// The committed document opens windows as its own site's pop-ups setting says (DEV-1362),
		// before any of its scripts run.
		applyPopupSetting()
		guard
			let isPDF = pendingResponseIsPDF,
			let entry = webView.backForwardList.currentItem
		else { return }

		if isPDF {
			pdfEntries.add(entry)
		} else {
			pdfEntries.remove(entry)
		}
		publish()
	}

	public func webView(
		_ webView: WKWebView,
		didFinish navigation: WKNavigation!
	) {
		publish()
	}

	public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
		fullScreenDocumentCommitted()
		errorCode = BrowserNavigation.Failure.rendererStoppedCode
		publish()
	}
}

/// A WebKit page's link for another app, as its navigation asked for it (DEV-857).
internal struct WebKitExternalLinkRequest: Equatable, Sendable {
	internal var url: URL

	/// The asking frame's origin, never its full address.
	internal var sourceOrigin: String?

	/// A click or a form the person sent, rather than a script's or a server's redirect.
	internal var hasUserGesture: Bool
	internal var isRedirect: Bool

	internal init(
		url: URL,
		sourceOrigin: String?,
		hasUserGesture: Bool,
		isRedirect: Bool
	) {
		self.url = url
		self.sourceOrigin = sourceOrigin
		self.hasUserGesture = hasUserGesture
		self.isRedirect = isRedirect
	}

	@MainActor
	internal init(
		_ action: WKNavigationAction,
		url: URL
	) {
		let origin = action.sourceFrame.securityOrigin
		let source: String? = origin.host.isEmpty ? nil : {
			let port = origin.port == 0 ? "" : ":\(origin.port)"
			return "\(origin.protocol)://\(origin.host)\(port)"
		}()
		self.init(
			url: url,
			sourceOrigin: source,
			hasUserGesture: action.navigationType == .linkActivated || action.navigationType == .formSubmitted,
			isRedirect: action.navigationType == .other
		)
	}
}
