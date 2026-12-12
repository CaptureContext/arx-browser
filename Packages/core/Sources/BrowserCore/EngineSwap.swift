import Foundation

// MARK: - Swapping a tab's engine (ARX_ENGINE_HOT_SWAP, exploratory)

/// A tab's own engine, chosen with the engine switch (`FeatureFlag.engineHotSwap`): it holds
/// the tab in that engine whatever Settings › Advanced › WebKit's list says, so one tab of a site
/// can be WebKit's while another stays Chromium's.
///
/// Pins are by tab, and a tab lives in one profile, so a pin never reaches another profile's
/// tabs. They last for the run: a relaunch routes every tab by the list again.
public struct TabEnginePins: Equatable, Sendable {
	public private(set) var engines: [Tab.ID: PageEngine]

	public init(engines: [Tab.ID: PageEngine] = [:]) {
		self.engines = engines
	}

	public subscript(_ id: Tab.ID) -> PageEngine? {
		engines[id]
	}

	public mutating func pin(
		_ id: Tab.ID,
		to engine: PageEngine
	) {
		engines[id] = engine
	}

	public mutating func unpin(_ id: Tab.ID) {
		engines[id] = nil
	}

	/// Whether the tab opens `url` in WebKit, or nil when it has no pin and the list decides.
	///
	/// A WebKit pin takes every secure address while WebKit pages are on (WebKit takes only
	/// https pages, and this Mac's own); anything else shows in Chromium, and the pin comes back
	/// into force at the next secure address. A Chromium pin keeps the tab in Chromium at listed
	/// sites too.
	public func opensInWebKit(
		_ url: URL,
		tab id: Tab.ID,
		webKitPagesEnabled: Bool
	) -> Bool? {
		guard let engine = engines[id] else { return nil }
		switch engine {
		case .chromium: return false
		case .webKit: return webKitPagesEnabled && WebKitPagePreferences.isSecure(url)
		}
	}
}

/// What the engine switch does for a tab: which engine it moves the page to, or why it can't.
public enum EngineSwap {
	/// Why a tab's page can't swap engines.
	public enum Unavailable: Error, Equatable, Sendable {
		/// Settings › Advanced › WebKit is off, so nothing shows in WebKit.
		case webKitPagesOff

		/// WebKit takes only https pages and this Mac's own.
		case notSecure

		/// The tab has no address, or one that isn't a web page.
		case noPage

		/// The engine unloaded the page to free memory (DEV-873): it swaps once it's shown again.
		case unloaded
	}

	/// The engine the switch moves a page showing `url` in `current` to.
	public static func target(
		from current: PageEngine,
		url: URL?,
		isUnloaded: Bool = false,
		webKitPagesEnabled: Bool
	) -> Result<PageEngine, Unavailable> {
		guard let url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
		else { return .failure(.noPage) }
		guard !isUnloaded else { return .failure(.unloaded) }

		switch current {
		case .webKit:
			// Back to Chromium is always open: Chromium shows every page.
			return .success(.chromium)

		case .chromium:
			guard webKitPagesEnabled else { return .failure(.webKitPagesOff) }
			guard WebKitPagePreferences.isSecure(url) else { return .failure(.notSecure) }
			return .success(.webKit)
		}
	}
}

// MARK: - Carrying the scroll over

extension EngineSwap {
	/// Where a page was scrolled to, in CSS pixels, carried to the other engine's page after it
	/// loads. Both engines lay a page out alike, so the same offset lands near the same place.
	public struct ScrollPosition: Equatable, Sendable {
		public var x: Double
		public var y: Double

		public init(
			x: Double,
			y: Double
		) {
			self.x = x
			self.y = y
		}

		/// At the top left there's nothing to carry: a freshly loaded page is there already.
		public var isOrigin: Bool {
			x == 0 && y == 0
		}

		/// Reads the position from a script's JSON result (`readScript`), or nil when the result
		/// isn't one: the page went, or a script of the page's own replaced `scrollX`.
		public init?(json: String) {
			guard
				let data = json.data(using: .utf8),
				let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
				let x = (object["x"] as? NSNumber)?.doubleValue,
				let y = (object["y"] as? NSNumber)?.doubleValue,
				x.isFinite, y.isFinite
			else { return nil }

			self.init(x: max(0, x), y: max(0, y))
		}
	}

	/// A script body, in the shape the engines' reader scripts take (`return` gives the result),
	/// that reports where the page is scrolled to.
	public static let readScrollScript: String = """
	return { x: Number(window.scrollX) || 0, y: Number(window.scrollY) || 0 };
	"""

	/// A script body that scrolls the page to `position`, without smooth scrolling, and reports
	/// where it got to: a page shorter than before stops at its end.
	public static func applyScrollScript(_ position: ScrollPosition) -> String {
		let x = position.x.isFinite ? position.x : 0
		let y = position.y.isFinite ? position.y : 0
		return """
		window.scrollTo({ left: \(x), top: \(y), behavior: 'instant' });
		return { x: Number(window.scrollX) || 0, y: Number(window.scrollY) || 0 };
		"""
	}
}
