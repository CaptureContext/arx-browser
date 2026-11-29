import BrowserCore
import Foundation
import WebKit

// MARK: - Find in page

/// Find in page on a WebKit page (DEV-1358): WebKit finds, highlights and scrolls to each match,
/// and Arx counts them, since WebKit's public API only tells whether there is one. After each
/// step a script in Arx's own world counts the matches the way WebKit's find sees the text and
/// places the selection WebKit just made among them, so the find bar shows "3/12" as it does for
/// Chromium pages.
///
/// The count covers the page, its open shadow roots and the same-origin frames inside it. Text
/// in cross-origin frames and in form fields is found by WebKit but not counted; stepping onto
/// such a match keeps the count and steps the number shown.
extension WebKitPage {
	public func find(
		_ text: String,
		forward: Bool,
		newSession: Bool = true
	) async {
		findSerial &+= 1
		let serial = findSerial
		guard !text.isEmpty else { return stopFind() }

		// A new query starts where the current match starts, so typing "ap" after "a" stays on
		// the same word instead of moving past it.
		if newSession {
			_ = try? await evaluate(Self.findStartScript, in: Self.scriptWorld, maximumBytes: 64, timeout: .seconds(1))
			guard serial == findSerial else { return }
		}

		let configuration = WKFindConfiguration()
		configuration.backwards = !forward
		configuration.caseSensitive = false
		configuration.wraps = true
		let found = (try? await webView.find(text, configuration: configuration))?.matchFound ?? false
		guard serial == findSerial else { return }
		guard found else { return publishFindResult(.init(matches: 0, active: 0)) }

		let count = await findCount(text)
		guard serial == findSerial else { return }
		publishFindResult(Self.findResult(
			count,
			previous: newSession ? nil : navigation.findResult,
			forward: forward
		))
	}

	public func stopFind() {
		findSerial &+= 1
		publishFindResult(nil)
	}

	private func publishFindResult(_ result: BrowserNavigation.FindResult?) {
		guard navigation.findResult != result else { return }
		navigation.findResult = result
		onNavigation?(navigation)
	}

	// MARK: - Counting

	/// The matches of a query in the page and which of them WebKit selected, 1-based; 0 when the
	/// selection isn't on a match the script counted.
	internal struct FindCount: Decodable, Equatable {
		internal var matches: Int
		internal var active: Int

		private enum CodingKeys: String, CodingKey {
			case matches = "m"
			case active = "a"
		}

		internal init(matches: Int, active: Int) {
			self.matches = matches
			self.active = active
		}
	}

	/// Counts `text` in the page and places WebKit's selection among the matches; nil when the
	/// script couldn't run or didn't finish in time.
	internal func findCount(_ text: String) async -> FindCount? {
		guard
			let query = try? JSONEncoder().encode([text]),
			let literal = String(data: query, encoding: .utf8),
			case let .value(json)? = try? await evaluate(
				"const [query] = \(literal);\n" + Self.findCountScript,
				in: Self.scriptWorld,
				maximumBytes: 256,
				timeout: .seconds(2)
			)
		else { return nil }

		return try? JSONDecoder().decode(FindCount.self, from: Data(json.utf8))
	}

	/// What the find bar shows once WebKit found a match. Without a count, or with none (every
	/// match WebKit found is where the script can't see), it's one match, as before counting.
	/// When WebKit's match isn't one the script counted, the number shown steps from the previous
	/// one, wrapping.
	internal static func findResult(
		_ count: FindCount?,
		previous: BrowserNavigation.FindResult?,
		forward: Bool
	) -> BrowserNavigation.FindResult {
		guard let count, count.matches > 0 else { return .init(matches: 1, active: 1) }

		if (1 ... count.matches).contains(count.active) {
			return .init(matches: count.matches, active: count.active)
		}
		guard let previous, previous.active > 0 else { return .init(matches: count.matches, active: 1) }

		let step = forward ? previous.active + 1 : previous.active - 1
		let active = step < 1 ? count.matches : step > count.matches ? 1 : step
		return .init(matches: count.matches, active: active)
	}

	// MARK: - Scripts

	/// The documents the counter walks: the page and every same-origin frame in it, at any depth,
	/// open shadow roots included.
	private static let findDocumentsScript: String = """
	const findDocuments = () => {
		const documents = [];
		const scan = (root) => {
			for (const element of root.querySelectorAll('*')) {
				if (element.localName === 'iframe' || element.localName === 'frame') {
					let inner = null;
					try { inner = element.contentDocument; } catch (error) {}
					if (inner) visit(inner);
				}
				if (element.shadowRoot) scan(element.shadowRoot);
			}
		};
		const visit = (doc) => {
			documents.push(doc);
			scan(doc);
		};
		visit(document);
		return documents;
	};
	"""

	/// Collapses each document's selection to its start, so WebKit's next search starts at the
	/// current match instead of after it.
	internal static let findStartScript: String = findDocumentsScript + """

	for (const doc of findDocuments()) {
		const selection = doc.getSelection();
		if (selection && selection.rangeCount > 0) selection.collapseToStart();
	}
	return true;
	"""

	/// Counts `query` (declared before it) in the rendered text and finds the match WebKit
	/// selected. It reads the text as WebKit's find does: rendered text only (no scripts, styles,
	/// form fields, or hidden or `display: none` content), runs of white space collapsed to one
	/// space unless the style preserves them, a line break between blocks and for each `<br>`, case
	/// and curly quotes ignored. Matches don't overlap.
	/// Open shadow roots are read through their slots, and same-origin frames after the page, in
	/// the order WebKit searches them.
	internal static let findCountScript: String = findDocumentsScript + """

	// Each character is folded on its own, never by its neighbours (a final sigma), so text split
	// across elements folds as it would whole; the folded text keeps the original's length.
	const quotes = { 0x2018: 39, 0x2019: 39, 0x201C: 34, 0x201D: 34, 0xA0: 32, 0x3C2: 0x3C3 };
	const fold = (text) => {
		let lower = '';
		for (const ch of text) {
			const folded = ch.toLowerCase();
			lower += folded.length === ch.length ? folded : ch;
		}
		let out = '';
		for (let i = 0; i < lower.length; i++) {
			const code = lower.charCodeAt(i);
			out += quotes[code] !== undefined ? String.fromCharCode(quotes[code]) : lower[i];
		}
		return out;
	};
	const needle = fold(query);
	if (needle.length === 0) return { m: 0, a: 0 };

	const parts = [];
	const segments = [];
	let length = 0;

	// `lastSpace`: a collapsible space would add nothing here. `lastBreak`: a line break would
	// add nothing, at the start or right after another; a trailing space doesn't stop one.
	let lastSpace = true;
	let lastBreak = true;
	const separate = () => {
		if (lastBreak) return;
		parts.push('\\n');
		length += 1;
		lastSpace = true;
		lastBreak = true;
	};

	// `spaces`: the style preserves spaces and tabs (`pre`, `pre-wrap`, `break-spaces`).
	// `breaks`: it preserves line breaks too, as those and `pre-line` do.
	const addText = (node, spaces, breaks) => {
		const text = fold(node.data);
		let chunk = '';
		const offsets = [];
		const push = (ch, at) => {
			chunk += ch;
			offsets.push(at);
		};
		for (let i = 0; i < text.length; i++) {
			const code = text.charCodeAt(i);
			if (code === 10 || code === 13) {
				if (breaks) {
					if (code === 13 && text.charCodeAt(i + 1) === 10) continue;
					push('\\n', i);
					lastSpace = true;
					lastBreak = true;
				} else if (!lastSpace) {
					push(' ', i);
					lastSpace = true;
				}
			} else if (code === 32 || code === 9 || code === 12) {
				if (node.data.charCodeAt(i) === 0xA0 || spaces) {
					push(text[i], i);
					lastSpace = false;
					lastBreak = false;
				} else if (!lastSpace) {
					push(' ', i);
					lastSpace = true;
				}
			} else {
				push(text[i], i);
				lastSpace = false;
				lastBreak = false;
			}
		}
		if (chunk.length === 0) return;
		segments.push({ node, start: length, offsets });
		parts.push(chunk);
		length += chunk.length;
	};

	const skipped = new Set([
		'script', 'style', 'noscript', 'template', 'textarea', 'input', 'select', 'option',
		'head', 'title', 'object', 'embed', 'canvas', 'video', 'audio', 'img', 'math',
	]);
	const shadowRoots = [];
	let frames = [];
	const walk = (node, shown, spaces, breaks) => {
		if (node.nodeType === Node.TEXT_NODE) {
			if (shown) addText(node, spaces, breaks);
			return;
		}
		if (node.nodeType !== Node.ELEMENT_NODE) return;

		const element = node;
		const name = element.localName;
		if (skipped.has(name)) return;
		const view = element.ownerDocument.defaultView;
		const style = view ? view.getComputedStyle(element) : null;
		if (!style || style.display === 'none') return;
		if (style.display !== 'contents' && element.checkVisibility && !element.checkVisibility()) return;
		if (name === 'br') {
			if (style.visibility === 'visible') separate();
			return;
		}

		const visible = style.visibility === 'visible';
		const collapse = style.whiteSpaceCollapse || '';
		const whiteSpace = style.whiteSpace || '';
		const keepsSpaces = collapse === 'preserve' || collapse === 'break-spaces'
			|| ['pre', 'pre-wrap', 'break-spaces'].includes(whiteSpace);
		const keepsBreaks = keepsSpaces || collapse === 'preserve-breaks' || whiteSpace === 'pre-line';
		const read = (child) => walk(child, visible, keepsSpaces, keepsBreaks);
		const block = !style.display.startsWith('inline') && style.display !== 'contents';
		if (block) separate();
		if (name === 'iframe' || name === 'frame') {
			let inner = null;
			try { inner = element.contentDocument; } catch (error) {}
			if (inner) frames.push(inner);
		} else if (name === 'slot') {
			const assigned = element.assignedNodes({ flatten: true });
			for (const child of (assigned.length > 0 ? assigned : element.childNodes)) read(child);
		} else if (element.shadowRoot) {
			shadowRoots.push(element.shadowRoot);
			for (const child of element.shadowRoot.childNodes) read(child);
		} else {
			for (const child of element.childNodes) read(child);
		}
		if (block) separate();
	};

	// WebKit searches frame by frame, the page first and then its frames depth first, not where
	// each frame sits in the page.
	const readDocument = (doc) => {
		const root = doc.body || doc.documentElement;
		if (!root) return;
		const outer = frames;
		frames = [];
		separate();
		walk(root, true, false, false);
		separate();
		const inner = frames;
		frames = outer;
		for (const frame of inner) readDocument(frame);
	};
	readDocument(document);

	const text = parts.join('');
	const starts = [];
	for (let at = text.indexOf(needle); at !== -1; at = text.indexOf(needle, at + needle.length)) {
		starts.push(at);
	}
	if (starts.length === 0) return { m: 0, a: 0 };

	// Where a match starts in the DOM: the text node and the offset in it.
	const point = (index) => {
		let low = 0;
		let high = segments.length - 1;
		while (low < high) {
			const middle = (low + high + 1) >> 1;
			if (segments[middle].start <= index) low = middle; else high = middle - 1;
		}
		const segment = segments[low];
		return { node: segment.node, offset: segment.offsets[index - segment.start] };
	};

	// The selection WebKit made, in whichever document it made it: WebKit focuses the frame it
	// found the match in, so a focused frame's selection comes first, the deepest first. A
	// selection inside a shadow root comes back on its host from `getRangeAt`, so ask for the
	// composed range when it can.
	const documents = findDocuments();
	const focused = documents.filter((doc) => doc.hasFocus()).reverse();
	const selections = [];
	for (const doc of [...focused, ...documents.filter((doc) => !focused.includes(doc))]) {
		const selection = doc.getSelection();
		if (!selection || selection.rangeCount === 0 || selection.isCollapsed) continue;
		let range = null;
		const roots = shadowRoots.filter((root) => root.host.ownerDocument === doc);
		if (roots.length > 0 && selection.getComposedRanges) {
			try { range = selection.getComposedRanges({ shadowRoots: roots })[0]; } catch (error) {}
			if (!range) {
				try { range = selection.getComposedRanges(...roots)[0]; } catch (error) {}
			}
		}
		selections.push(range || selection.getRangeAt(0));
	}

	const points = starts.map(point);
	let active = 0;
	for (const range of selections) {
		const exact = points.findIndex((p) => p.node === range.startContainer && p.offset === range.startOffset);
		if (exact !== -1) {
			active = exact + 1;
			break;
		}

		// White space WebKit collapsed differently can move the start: take the first match that
		// starts inside the selection.
		let live = null;
		try {
			live = range.startContainer.ownerDocument.createRange();
			live.setStart(range.startContainer, range.startOffset);
			live.setEnd(range.endContainer, range.endOffset);
		} catch (error) {
			live = null;
		}
		if (!live) continue;
		const inside = points.findIndex((p) => {
			try { return live.comparePoint(p.node, p.offset) === 0; } catch (error) { return false; }
		});
		if (inside !== -1) {
			active = inside + 1;
			break;
		}
	}
	return { m: starts.length, a: active };
	"""
}
