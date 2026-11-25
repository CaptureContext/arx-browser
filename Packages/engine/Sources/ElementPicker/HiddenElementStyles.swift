import Foundation

/// The stylesheet that keeps a profile's hidden elements hidden (DEV-1019): one
/// `display: none !important` rule per selector of the lines for a page's site and its parent
/// domains, as uBlock Origin applies `site##selector` lines. Both engines put it into each
/// document as it starts, in the app's own isolated world, as a constructed sheet adopted by the
/// document, so a page's content security policy doesn't stop it; a change reaches pages already
/// open at once.
///
/// The sheet starts with a marker rule that matches nothing, `arx-hidden-elements {}`, by which
/// any of the app's worlds finds it again: the picker drops a selector's rule from it when it
/// shows an element again.
public enum HiddenElementStyles {
	/// The selector of the sheet's first, empty rule.
	public static let marker: String = "arx-hidden-elements"

	/// The profile's lines by site, `site##selector` split at `##`: lines that aren't a plain
	/// selector (``ElementPicker/selector(of:)``) are left out, and each selector is kept once.
	public static func sites(from lines: some Sequence<String>) -> [String: [String]] {
		var sites: [String: [String]] = [:]
		for line in lines {
			guard
				let range = line.range(of: "##"),
				let selector = ElementPicker.selector(of: line)
			else { continue }

			let site = String(line[..<range.lowerBound]).lowercased()
			guard !site.isEmpty, !(sites[site]?.contains(selector) ?? false) else { continue }

			sites[site, default: []].append(selector)
		}
		return sites
	}

	/// The selectors that apply on a page at `host`: its own lines and its parent domains', as
	/// `example.com##.ad` hides on `www.example.com` too. An IPv6 address in brackets has no
	/// parent.
	public static func selectors(
		for host: String,
		in sites: [String: [String]]
	) -> [String] {
		var selectors: [String] = []
		var name = host.lowercased()
		while !name.isEmpty {
			for selector in sites[name] ?? [] where !selectors.contains(selector) {
				selectors.append(selector)
			}
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }

			name = String(name[name.index(after: dot)...])
		}
		return selectors
	}

	/// The sheet's text for `selectors`: the marker, then one rule each. The CSS parser drops a
	/// rule whose selector it can't read, and keeps the rest.
	public static func css(_ selectors: [String]) -> String {
		([marker + " {}"] + selectors.map { "\($0) { display: none !important; }" }).joined(separator: "\n")
	}

	/// A plain script, as each document starts: adopts the sheet for the document's site, or
	/// for its parent's when it has none of its own (`about:srcdoc`, `about:blank`).
	public static func documentStartScript(sites: [String: [String]]) -> String {
		"""
		(() => {
		\(functions(sites: sites))
		apply(document, globalThis);
		})();
		"""
	}

	/// The body of an async function, for a page already open: applies `sites` anew to the
	/// document and the same-origin frames in it, and returns how many rules the top document's
	/// sheet holds.
	public static func updateScript(sites: [String: [String]]) -> String {
		"""
		\(functions(sites: sites))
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

	/// `dropRule(doc, selector)`: takes `selector`'s rule out of `doc`'s hidden-elements sheet,
	/// comparing selectors as the CSS parser writes them.
	public static let dropRuleFunction: String = #"""
	const dropRule = (doc, selector) => {
		const sheets = Array.from(doc.adoptedStyleSheets || []);
		const marked = sheets.filter((sheet) => {
			try { return sheet.cssRules.length > 0 && sheet.cssRules[0].selectorText === 'arx-hidden-elements'; } catch (error) { return false; }
		});
		if (marked.length === 0) return;
		let written = selector;
		try {
			const probe = new CSSStyleSheet();
			probe.replaceSync(selector + ' {}');
			if (probe.cssRules.length > 0) written = probe.cssRules[0].selectorText;
		} catch (error) {}
		for (const sheet of marked) {
			for (let index = sheet.cssRules.length - 1; index > 0; index -= 1) {
				const text = sheet.cssRules[index].selectorText;
				if (text === written || text === selector) sheet.deleteRule(index);
			}
		}
	};
	"""#

	// `apply(doc, win)` and `count(doc)` for `sites`.
	private static func functions(sites: [String: [String]]) -> String {
		let json = (try? JSONSerialization.data(withJSONObject: sites, options: [.sortedKeys]))
			.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
		return #"""
		const sites = \#(json);
		const marker = 'arx-hidden-elements';
		const isMarked = (sheet) => {
			try { return sheet.cssRules.length > 0 && sheet.cssRules[0].selectorText === marker; } catch (error) { return false; }
		};
		const hostOf = (doc, win) => {
			let host = '';
			try { host = doc.location ? doc.location.hostname : ''; } catch (error) {}
			if (host) return host.toLowerCase();
			try { return win.parent && win.parent !== win ? hostOf(win.parent.document, win.parent) : ''; } catch (error) { return ''; }
		};
		const selectorsFor = (host) => {
			const found = [];
			let name = host;
			while (name) {
				for (const selector of sites[name] || []) {
					if (!found.includes(selector)) found.push(selector);
				}
				const dot = name.indexOf('.');
				if (name.startsWith('[') || dot < 0) break;
				name = name.slice(dot + 1);
			}
			return found;
		};
		const apply = (doc, win) => {
			if (!doc || !('adoptedStyleSheets' in doc)) return;
			const selectors = selectorsFor(hostOf(doc, win));
			const sheets = Array.from(doc.adoptedStyleSheets);
			const existing = sheets.find(isMarked);
			if (selectors.length === 0) {
				if (existing) doc.adoptedStyleSheets = sheets.filter((sheet) => sheet !== existing);
				return;
			}
			const text = [marker + ' {}'].concat(selectors.map((selector) => selector + ' { display: none !important; }')).join('\n');
			try {
				const sheet = existing || new win.CSSStyleSheet();
				sheet.replaceSync(text);
				if (!existing) doc.adoptedStyleSheets = sheets.concat([sheet]);
			} catch (error) {}
		};
		const count = (doc) => {
			const sheet = Array.from(doc.adoptedStyleSheets || []).find(isMarked);
			return sheet ? sheet.cssRules.length - 1 : 0;
		};
		"""#
	}
}
