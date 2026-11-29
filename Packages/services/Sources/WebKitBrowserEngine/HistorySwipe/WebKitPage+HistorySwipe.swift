import AppKit
import WebKit

extension WebKitPage {
	/// Gives the page Arx's swipe: its script in a world of its own, the script's answers, and
	/// the page's history for the list. The router supplies where Back and Forward go.
	internal func installSwipe(
		_ swipe: WebKitHistorySwipe,
		in view: WebKitPageView
	) {
		let controller = view.configuration.userContentController
		controller.addUserScript(WebKitSwipeScript.userScript)
		controller.add(
			WebKitSwipeMessages(swipe),
			contentWorld: WebKitSwipeScript.world,
			name: WebKitSwipeScript.handlerName
		)
		view.historySwipe = swipe
		swipe.entries = { [weak self] direction in self?.swipeEntries(direction) ?? [] }
		swipe.historyIdentity = { [weak self] in self?.historyIdentity ?? [] }
		swipe.icons = { [weak self] url, mayFetch in self?.siteIcons?(url, mayFetch) ?? .finished }
	}

	/// The history list for a swipe, nearest first; Back goes on past the first entry through the
	/// rest of the tab's history before it, and Forward past the last through the rest after it,
	/// whichever engine each entry belongs to (DEV-1293).
	internal func swipeEntries(_ direction: WebKitSwipeDirection) -> [WebKitHistorySwipe.Entry] {
		let list = webView.backForwardList
		switch direction {
		case .back:
			let own = list.backList.reversed().enumerated().map { offset, item in
				WebKitHistorySwipe.Entry(
					title: Self.title(of: item),
					host: Self.host(of: item),
					navigation: .entry(-(offset + 1)),
					url: item.url
				)
			}
			return own + sharedBehind.enumerated().map { index, entry in
				Self.entry(entry, navigation: .shared(SharedHistory.behindID - index))
			}

		case .forward:
			let own = forwardItems.enumerated().map { offset, item in
				WebKitHistorySwipe.Entry(
					title: Self.title(of: item),
					host: Self.host(of: item),
					navigation: .entry(offset + 1),
					url: item.url
				)
			}
			return own + sharedAhead.enumerated().map { index, entry in
				Self.entry(entry, navigation: .shared(SharedHistory.aheadID + index))
			}
		}
	}

	private static func entry(
		_ entry: SharedHistory.Foreign,
		navigation: WebKitHistorySwipe.Navigation
	) -> WebKitHistorySwipe.Entry {
		let host = entry.url.host() ?? entry.url.absoluteString
		return .init(
			title: entry.title.isEmpty ? host : entry.title,
			host: host,
			navigation: navigation,
			url: entry.url
		)
	}

	#if DEBUG
	/// Whether each row of the swipe's history list shows a site icon, nearest first; nil while
	/// the list doesn't show. For the app smoke (DEV-1278).
	public var swipeListShowsIcons: [Bool]? {
		guard let panel = historySwipe?.panel, panel.isListVisible else { return nil }
		return panel.rowIcons.map { $0 != nil }
	}
	#endif

	/// The history entries in order, the current one, and whether Back or Forward leaves the page
	/// for the rest of the tab's history.
	private var historyIdentity: [ObjectIdentifier] {
		let list = webView.backForwardList
		let items = list.backList + [list.currentItem].compactMap(\.self) + list.forwardList

		// The current entry again on its own: moving between the same entries changes it.
		let current = list.currentItem.map { [ObjectIdentifier($0)] } ?? []
		return items.map(ObjectIdentifier.init) + current
			+ (sharedBehind.isEmpty ? [] : [ObjectIdentifier(self)])
			+ (sharedAhead.isEmpty ? [] : [ObjectIdentifier(webView)])
	}

	private static func title(of item: WKBackForwardListItem) -> String {
		if let title = item.title, !title.isEmpty { return title }
		return self.host(of: item)
	}

	private static func host(of item: WKBackForwardListItem) -> String {
		item.url.host() ?? item.url.absoluteString
	}
}

/// Hands the swipe script's answers to the swipe. The content controller keeps it, so it holds
/// the swipe weakly.
@MainActor
private final class WebKitSwipeMessages: NSObject, WKScriptMessageHandler {
	private weak var swipe: WebKitHistorySwipe?

	init(_ swipe: WebKitHistorySwipe) {
		self.swipe = swipe
	}

	func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		guard var answer = WebKitSwipeScript.Answer(message.body) else { return }

		// A frame can't see whether the page around it scrolls that way or contains its overscroll,
		// so a gesture that reaches one stays the page's for good, even if a later wheel reaches
		// the main frame.
		if !message.frameInfo.isMainFrame { answer.consumed = true }
		swipe?.acknowledge(answer)
	}
}
