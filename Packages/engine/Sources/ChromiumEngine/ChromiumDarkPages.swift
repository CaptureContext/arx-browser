import Foundation

/// `bool ArxEngineSetPageDarkPages(uint64_t page, bool enabled, const char* const* off_sites,
/// size_t count)` (DEV-1020): main thread, once the engine runs. Page 0 sets the default for pages
/// created later; any other page, ordinary or private, gets its own. A darkened page's sites are
/// forced dark by Blink unless they have a dark theme of their own; `off_sites` (lowercased hosts
/// without `www.`, subdomains included) are left as the site draws them. Outside the ABI table,
/// like the other optional exports.
internal typealias ChromiumDarkPagesFunction = @convention(c) (
	UInt64,
	Bool,
	UnsafePointer<UnsafePointer<CChar>?>?,
	Int
) -> Bool

internal let ChromiumDarkPagesSymbol: String = "ArxEngineSetPageDarkPages"

/// `bool ArxEngineSetPageTones(uint64_t page, int32_t tone, const char* const* sites, size_t
/// count)` (DEV-1562): main thread, once the engine runs. Page 0 sets the tone pages created
/// later start with; any other page, ordinary or private, gets its own tone and its sites', each
/// entry a tone's digit and a site (`1figma.com`). An engine with it tones pages through it
/// alone; one without has only ``ChromiumDarkPagesFunction``. False for a tone the engine
/// doesn't know, which is how one built before ``ChromiumPageTone/darkenDrawnLight`` answers
/// it. Outside the ABI table.
internal typealias ChromiumPageTonesFunction = @convention(c) (
	UInt64,
	Int32,
	UnsafePointer<UnsafePointer<CChar>?>?,
	Int
) -> Bool

internal let ChromiumPageTonesSymbol: String = "ArxEngineSetPageTones"

/// What the engine does to a page or to one of its sites (DEV-1562), as `dark_pages_bridge.h`
/// numbers them.
public enum ChromiumPageTone: Int32, Sendable {
	/// Chrome's own values: the color scheme of Arx's appearance, nothing forced.
	case original = 0

	/// A dark preferred color scheme, and Blink darkens what stays light.
	case darken = 1

	/// A light preferred color scheme, and Blink lightens what stays dark.
	case lighten = 2

	/// A dark preferred color scheme and nothing forced: the page already draws dark.
	case keepDark = 3

	/// A light preferred color scheme and nothing forced: the page already draws light.
	case keepLight = 4

	/// ``darken`` for a page measured light while its dark theme was asked for: Blink darkens
	/// it over the `prefers-color-scheme: dark` rules it has, which it otherwise takes for a
	/// dark theme and leaves alone (DEV-1077). An engine built before it refuses the number.
	case darkenDrawnLight = 5
}

extension ChromiumRuntime {
	/// Whether this engine can darken pages (DEV-1020).
	public var supportsDarkPages: Bool {
		optionalExports.darkPages != nil
	}

	/// Sets whether pages created from now on start dark, before the app sets their own.
	@discardableResult
	public func setDefaultDarkPages(enabled: Bool) -> Bool {
		guard state == .running, let set = optionalExports.darkPages
		else { return false }

		return set(0, enabled, nil, 0)
	}

	/// Sets `page`'s dark pages: on or off, and the sites it stays off on. Applies to the page's
	/// current document and to every later navigation.
	@discardableResult
	public func setDarkPages(
		_ page: ChromiumPage,
		enabled: Bool,
		offSites: [String]
	) -> Bool {
		guard
			state == .running,
			let set = optionalExports.darkPages,
			pages[page.id] === page,
			!page.isClosed
		else { return false }

		let strings: [UnsafeMutablePointer<CChar>?] = offSites.map { strdup($0) }
		defer { strings.forEach { free($0) } }
		let pointers: [UnsafePointer<CChar>?] = strings.map { $0.map { UnsafePointer($0) } }
		return pointers.withUnsafeBufferPointer { buffer in
			set(page.id, enabled, buffer.baseAddress, buffer.count)
		}
	}
}

extension ChromiumRuntime {
	/// Whether this engine takes page tones (DEV-1562): a light color scheme and lightening
	/// beside dark pages, and pages left alone in the scheme they were measured with.
	public var supportsPageTones: Bool {
		optionalExports.pageTones != nil
	}

	/// Sets the tone pages created from now on start with, before the app sets their own.
	@discardableResult
	public func setDefaultPageTone(_ tone: ChromiumPageTone) -> Bool {
		guard state == .running, let set = optionalExports.pageTones
		else { return false }

		return set(0, tone.rawValue, nil, 0)
	}

	/// Sets `page`'s tone and its sites' own. A site covers its subdomains, and the first entry
	/// that matches a page's site decides. Applies to the page's current document and to every
	/// later navigation.
	///
	/// An engine built before ``ChromiumPageTone/darkenDrawnLight`` refuses a call that holds
	/// it, and then gets ``ChromiumPageTone/darken`` in its place, which is what it did for
	/// such a page before.
	@discardableResult
	public func setPageTones(
		_ page: ChromiumPage,
		tone: ChromiumPageTone,
		sites: [(site: String, tone: ChromiumPageTone)]
	) -> Bool {
		guard
			state == .running,
			let set = optionalExports.pageTones,
			pages[page.id] === page,
			!page.isClosed
		else { return false }

		func send(
			_ tone: ChromiumPageTone,
			_ sites: [(site: String, tone: ChromiumPageTone)]
		) -> Bool {
			let strings: [UnsafeMutablePointer<CChar>?] = sites.map { strdup("\($0.tone.rawValue)\($0.site)") }
			defer { strings.forEach { free($0) } }
			let pointers: [UnsafePointer<CChar>?] = strings.map { $0.map { UnsafePointer($0) } }
			return pointers.withUnsafeBufferPointer { buffer in
				set(page.id, tone.rawValue, buffer.baseAddress, buffer.count)
			}
		}

		if send(tone, sites) { return true }

		guard tone == .darkenDrawnLight || sites.contains(where: { $0.tone == .darkenDrawnLight })
		else { return false }

		return send(tone.beforeDarkenDrawnLight, sites.map { ($0.site, $0.tone.beforeDarkenDrawnLight) })
	}
}

extension ChromiumPageTone {
	/// The tone an engine built before ``darkenDrawnLight`` takes in its place.
	fileprivate var beforeDarkenDrawnLight: ChromiumPageTone {
		self == .darkenDrawnLight ? .darken : self
	}
}
