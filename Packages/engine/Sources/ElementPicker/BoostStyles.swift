import Foundation

/// A site's Boost (DEV-545, DEV-1555): the person's own style overrides for one site in one
/// profile. It's the start of per-site style overrides: today each picked element can carry a
/// background factor for transparent pages; later pieces (colors, fonts, the site's own CSS) add
/// fields here, each optional, so a file written today still reads.
///
/// A Boost is plain CSS that the engines understand (``BoostStyles``): an element's factor is the
/// `--arx-transparent-factor` property Blink's translucency rule and the WebKit script read
/// (DEV-1556), set for its selector.
public struct Boost: Codable, Equatable, Sendable {
	/// The site as Hide Element names it (``ElementPicker/site(of:)``): its overrides apply there
	/// and on its subdomains.
	public var site: String

	/// Overrides for the elements a selector finds, in the order they were made.
	public var elements: [ElementStyle]

	/// How the site's pages are toned, as the site menu's Page look sets it (DEV-1562); nil is
	/// Default. Original isn't kept here: it's the profile's dark pages off sites, which iCloud
	/// syncs, so the Dark Page command and other Macs agree.
	public var look: Look?

	/// Whether the window shows through the site's backgrounds, as the site menu's Transparency
	/// sets it (DEV-1562); nil is Default.
	public var transparency: Transparency?

	public init(
		site: String,
		elements: [ElementStyle] = [],
		look: Look? = nil,
		transparency: Transparency? = nil
	) {
		self.site = site
		self.elements = elements
		self.look = look
		self.transparency = transparency
	}

	/// `look` is the key the builds before DEV-1562 wrote, with one value for tone and
	/// transparency together. It is read and never written; `tone` and `transparency` replace it.
	private enum CodingKeys: String, CodingKey {
		case site
		case elements
		case legacyLook = "look"
		case tone
		case transparency
	}

	/// A value this build doesn't know, from a newer one, reads as none: the file's other Boosts
	/// and this one's elements still read.
	///
	/// A Boost from before DEV-1562 has `look` alone, and reads as the pair that keeps the site
	/// as it was: `dark` was dark and opaque, so Dark with Transparency off; `transparent` was
	/// transparent and darkened while Arx's windows were dark, so System with Transparency on.
	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.site = try values.decode(String.self, forKey: .site)
		self.elements = try values.decode([ElementStyle].self, forKey: .elements)
		let text = { (key: CodingKeys) -> String? in (try? values.decodeIfPresent(String.self, forKey: key)) ?? nil }
		if values.contains(.tone) || values.contains(.transparency) {
			self.look = text(.tone).flatMap(Look.init(rawValue:))
			self.transparency = text(.transparency).flatMap(Transparency.init(rawValue:))
		} else {
			switch text(.legacyLook) {
			case "dark":
				self.look = .dark
				self.transparency = .off

			case "transparent":
				self.look = .system
				self.transparency = .on

			default:
				self.look = nil
				self.transparency = nil
			}
		}
	}

	public func encode(to encoder: any Encoder) throws {
		var values = encoder.container(keyedBy: CodingKeys.self)
		try values.encode(site, forKey: .site)
		try values.encode(elements, forKey: .elements)
		try values.encodeIfPresent(look, forKey: .tone)
		try values.encodeIfPresent(transparency, forKey: .transparency)
	}

	/// Whether the Boost overrides nothing.
	public var isEmpty: Bool { look == nil && transparency == nil && elements.allSatisfy(\.isEmpty) }

	/// A page look a Boost keeps (DEV-1562): BrowserCore's `SitePageLook` by the same names,
	/// without Original.
	public enum Look: String, Codable, CaseIterable, Sendable {
		/// Dark whatever Arx's appearance.
		case dark

		/// Light whatever Arx's appearance.
		case light

		/// Dark while Arx's windows are dark and light while they're light.
		case system
	}

	/// A site's Transparency (DEV-1562): BrowserCore's `SitePageTransparency` by the same names.
	public enum Transparency: String, Codable, CaseIterable, Sendable {
		/// Faint backgrounds, so the window shows through.
		case on

		/// Backgrounds as the site draws them.
		case off
	}

	/// What a Boost changes about the elements one selector finds.
	public struct ElementStyle: Codable, Equatable, Identifiable, Sendable {
		/// A plain CSS selector, as the element picker writes it.
		public var selector: String

		/// How much of its background color the element keeps while transparent pages are on, 0
		/// (clear) to 1 (as the site draws it): `--arx-transparent-factor`. Nil leaves Arx's own
		/// rules.
		public var transparentFactor: Double?

		public init(
			selector: String,
			transparentFactor: Double? = nil
		) {
			self.selector = selector
			self.transparentFactor = transparentFactor
		}

		public var id: String { selector }

		/// Whether it overrides nothing.
		public var isEmpty: Bool { transparentFactor == nil }

		/// Its CSS declarations, each `!important`.
		public var declarations: [String] {
			var declarations: [String] = []
			if let transparentFactor {
				declarations.append("\(BoostStyles.factorProperty): \(BoostStyles.factorText(transparentFactor)) !important")
			}
			return declarations
		}
	}
}

/// The stylesheet that applies a profile's Boosts (DEV-1555): for a page's site and its parent
/// domains, one rule per element override, in a cascade layer, so its `!important` declarations
/// win over a site's own unlayered ones. Both engines put it into each document as it starts, in
/// the app's isolated world, as a constructed sheet the document adopts, as
/// ``HiddenElementStyles`` does; a change reaches pages already open at once.
///
/// The sheet starts with a marker rule that matches nothing, `arx-boosts {}`, by which the app
/// finds it again.
public enum BoostStyles {
	/// The selector of the sheet's first, empty rule.
	public static let marker: String = "arx-boosts"

	/// The cascade layer that holds the rules.
	public static let layer: String = "arx-boosts"

	/// The property an element's background factor sets (DEV-1556).
	public static let factorProperty: String = "--arx-transparent-factor"

	/// The property that says how a document takes part (DEV-1556): `off` keeps it opaque.
	public static let modeProperty: String = "--arx-transparent-mode"

	/// The property that sets the blur behind faint bars and floating boxes (DEV-1505 round 3).
	public static let blurProperty: String = "--arx-transparent-blur"

	/// The key of the rules that apply on every site: the blur.
	public static let everySite: String = "*"

	/// The rule that keeps a site opaque: Arx fades none of its backgrounds.
	public static let opaqueRule: String = ":root { --arx-transparent-mode: off !important; }"

	/// The rule that marks a site transparent on a page opaque everywhere else (DEV-1505 round 7).
	/// It matches nothing: a site whose rules hold it, or whose parent domain's do, takes no
	/// ``opaqueRule`` from ``everySite``, so its own mode, `manual` included, applies as on any
	/// transparent page.
	public static let transparentRule: String = "arx-transparent-site {}"

	/// The rule that asks for a blur of `radius` points. Not `!important`, so a site's own value,
	/// `none` included, wins.
	public static func blurRule(_ radius: Double) -> String {
		":root { \(blurProperty): \(Int(min(max(radius.isFinite ? radius : 0, 0), maximumBlur).rounded()))px; }"
	}

	/// The largest blur radius, in CSS pixels.
	public static let maximumBlur: Double = 64

	/// What applies to every page beside the Boosts: the sites kept opaque (their Transparency
	/// is Off) and the blur, if it's on.
	public struct Page: Equatable, Sendable {
		public var opaqueSites: Set<String>
		public var blur: Double?

		/// The page is opaque on every site: its window is in full screen, with nothing behind it
		/// to show through (DEV-1505 round 6). Since 23 Dec 2026 the app sends every page opaque, but
		/// for its ``transparentSites``.
		public var isOpaque: Bool

		/// The sites transparent on a page opaque everywhere else: their Transparency is On
		/// (round 7), with their subdomains.
		public var transparentSites: Set<String>

		public init(
			opaqueSites: Set<String> = [],
			blur: Double? = nil,
			isOpaque: Bool = false,
			transparentSites: Set<String> = []
		) {
			self.opaqueSites = opaqueSites
			self.blur = blur
			self.isOpaque = isOpaque
			self.transparentSites = transparentSites
		}

		public static let none: Self = .init()
	}

	/// A factor as CSS writes it: clamped to 0…1, to two decimals, with no trailing zeros.
	public static func factorText(_ factor: Double) -> String {
		let clamped = factor.isFinite ? min(max(factor, 0), 1) : 1
		let hundredths = Int((clamped * 100).rounded())
		if hundredths % 100 == 0 { return String(hundredths / 100) }
		var digits = String(format: "%02d", hundredths)
		while digits.hasSuffix("0") { digits.removeLast() }
		return "0." + digits
	}

	/// One rule for each element override that changes something.
	public static func rules(_ elements: [Boost.ElementStyle]) -> [String] {
		elements.compactMap { element in
			let declarations = element.declarations
			guard !declarations.isEmpty else { return nil }

			return "\(element.selector) { \(declarations.joined(separator: "; ")); }"
		}
	}

	/// The sheet's text for `rules`: the marker, then the rules in the layer. A rule the CSS
	/// parser can't read is dropped, and the rest kept.
	public static func css(_ rules: [String]) -> String {
		([marker + " {}", "@layer \(layer) {"] + rules + ["}"]).joined(separator: "\n")
	}

	/// Each site's rules, for the scripts; sites whose Boost overrides nothing are left out. A
	/// site kept opaque starts with ``opaqueRule``; the blur is under ``everySite``, and so is
	/// ``opaqueRule`` for a page opaque everywhere, whose transparent sites start with
	/// ``transparentRule``.
	public static func sites(
		_ boosts: [String: Boost],
		page: Page = .none
	) -> [String: [String]] {
		var sites: [String: [String]] = [:]
		for (site, boost) in boosts {
			let rules = rules(boost.elements)
			if !rules.isEmpty { sites[site.lowercased()] = rules }
		}
		for site in page.opaqueSites {
			sites[site.lowercased(), default: []].insert(opaqueRule, at: 0)
		}
		if page.isOpaque {
			for site in page.transparentSites where !page.opaqueSites.contains(site) {
				sites[site.lowercased(), default: []].insert(transparentRule, at: 0)
			}
		}
		var everywhere: [String] = page.isOpaque ? [opaqueRule] : []
		if let blur = page.blur, blur > 0 { everywhere.append(blurRule(blur)) }
		if !everywhere.isEmpty { sites[everySite] = everywhere }
		return sites
	}

	/// The rules that apply on a page at `host`: its parent domains' first, then its own, so the
	/// closer site's override wins where both set one. A site marked with ``transparentRule``
	/// takes no ``opaqueRule`` from ``everySite``.
	public static func rules(
		for host: String,
		in sites: [String: [String]]
	) -> [String] {
		var chain: [[String]] = []
		var name = host.lowercased()
		var everywhere = sites[everySite] ?? []
		while !name.isEmpty {
			if let rules = sites[name] { chain.append(rules) }
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }

			name = String(name[name.index(after: dot)...])
		}
		if chain.contains(where: { $0.contains(transparentRule) }) {
			everywhere.removeAll { $0 == opaqueRule }
		}
		return everywhere + chain.reversed().flatMap(\.self)
	}

	/// Whether `host` is one of `sites` or a subdomain of one.
	public static func covers(
		_ host: String,
		sites: Set<String>
	) -> Bool {
		var name = host.lowercased()
		while !name.isEmpty {
			if sites.contains(name) { return true }
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }

			name = String(name[name.index(after: dot)...])
		}
		return false
	}

	/// A plain script, as each document starts: adopts the sheet for the document's site, or for
	/// its parent's when it has none of its own (`about:srcdoc`, `about:blank`).
	public static func documentStartScript(
		boosts: [String: Boost],
		page: Page = .none
	) -> String {
		"""
		(() => {
		\(functions(sites: sites(boosts, page: page)))
		apply(document, globalThis);
		})();
		"""
	}

	/// The body of an async function, for a page already open: applies `boosts` anew to the
	/// document and the same-origin frames in it, and returns how many rules the top document's
	/// sheet holds.
	public static func updateScript(
		boosts: [String: Boost],
		page: Page = .none
	) -> String {
		"""
		\(functions(sites: sites(boosts, page: page)))
		const visit = (doc, win, depth) => {
			apply(doc, win);
			if (depth >= 4) return;
			for (const frameElement of doc.querySelectorAll('iframe, frame')) {
				let inner = null;
				let innerWindow = null;
				try {
					inner = frameElement.contentDocument;
					innerWindow = frameElement.contentWindow;
				} catch (error) {}
				if (inner && innerWindow) visit(inner, innerWindow, depth + 1);
			}
		};
		visit(document, globalThis, 0);
		return count(document);
		"""
	}

	// `apply(doc, win)` and `count(doc)` for `sites`.
	private static func functions(sites: [String: [String]]) -> String {
		let json = (try? JSONSerialization.data(withJSONObject: sites, options: [.sortedKeys]))
			.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
		return #"""
		const sites = \#(json);
		const marker = '\#(marker)';
		const isMarked = (sheet) => {
			try { return sheet.cssRules.length > 0 && sheet.cssRules[0].selectorText === marker; } catch (error) { return false; }
		};
		const hostOf = (doc, win) => {
			let host = '';
			try { host = doc.location ? doc.location.hostname : ''; } catch (error) {}
			if (host) return host.toLowerCase();
			try { return win.parent && win.parent !== win ? hostOf(win.parent.document, win.parent) : ''; } catch (error) { return ''; }
		};
		const rulesFor = (host) => {
			const chain = [];
			let name = host;
			while (name) {
				if (sites[name]) chain.push(sites[name]);
				const dot = name.indexOf('.');
				if (name.startsWith('[') || dot < 0) break;
				name = name.slice(dot + 1);
			}
			let everywhere = sites['\#(everySite)'] || [];
			if (chain.some((rules) => rules.includes('\#(transparentRule)'))) {
				everywhere = everywhere.filter((rule) => rule !== '\#(opaqueRule)');
			}
			return everywhere.concat(chain.reverse().flat());
		};
		const apply = (doc, win) => {
			if (!doc || !('adoptedStyleSheets' in doc)) return;
			const rules = rulesFor(hostOf(doc, win));
			const sheets = Array.from(doc.adoptedStyleSheets);
			const existing = sheets.find(isMarked);
			if (rules.length === 0) {
				if (existing) doc.adoptedStyleSheets = sheets.filter((sheet) => sheet !== existing);
				return;
			}
			const text = [marker + ' {}', '@layer \#(layer) {'].concat(rules).concat(['}']).join('\n');
			try {
				const sheet = existing || new win.CSSStyleSheet();
				sheet.replaceSync(text);
				if (!existing) doc.adoptedStyleSheets = sheets.concat([sheet]);
			} catch (error) {}
		};
		const count = (doc) => {
			const sheet = Array.from(doc.adoptedStyleSheets || []).find(isMarked);
			if (!sheet) return 0;
			const layer = sheet.cssRules[1];
			return layer && layer.cssRules ? layer.cssRules.length : 0;
		};
		"""#
	}
}
