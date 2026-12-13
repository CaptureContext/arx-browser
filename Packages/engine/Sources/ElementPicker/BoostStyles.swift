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

	public init(
		site: String,
		elements: [ElementStyle] = []
	) {
		self.site = site
		self.elements = elements
	}

	/// Whether the Boost overrides nothing.
	public var isEmpty: Bool { elements.allSatisfy(\.isEmpty) }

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

	/// Each site's rules, for the scripts; sites whose Boost overrides nothing are left out.
	public static func sites(_ boosts: [String: Boost]) -> [String: [String]] {
		var sites: [String: [String]] = [:]
		for (site, boost) in boosts {
			let rules = rules(boost.elements)
			if !rules.isEmpty { sites[site.lowercased()] = rules }
		}
		return sites
	}

	/// The rules that apply on a page at `host`: its parent domains' first, then its own, so the
	/// closer site's override wins where both set one.
	public static func rules(
		for host: String,
		in sites: [String: [String]]
	) -> [String] {
		var chain: [[String]] = []
		var name = host.lowercased()
		while !name.isEmpty {
			if let rules = sites[name] { chain.append(rules) }
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }

			name = String(name[name.index(after: dot)...])
		}
		return chain.reversed().flatMap(\.self)
	}

	/// A plain script, as each document starts: adopts the sheet for the document's site, or for
	/// its parent's when it has none of its own (`about:srcdoc`, `about:blank`).
	public static func documentStartScript(boosts: [String: Boost]) -> String {
		"""
		(() => {
		\(functions(sites: sites(boosts)))
		apply(document, globalThis);
		})();
		"""
	}

	/// The body of an async function, for a page already open: applies `boosts` anew to the
	/// document and the same-origin frames in it, and returns how many rules the top document's
	/// sheet holds.
	public static func updateScript(boosts: [String: Boost]) -> String {
		"""
		\(functions(sites: sites(boosts)))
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
			return chain.reverse().flat();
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
