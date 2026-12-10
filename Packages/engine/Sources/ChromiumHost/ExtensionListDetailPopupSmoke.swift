import AppKit
import ChromiumEngine

/// DEV-1500: 1Password's popup lists its items, but choosing one leaves the detail pane empty. An
/// unpacked fixture shaped like it (a list of rows and a detail pane) proves what Arx's popup
/// window gives such a page, opened from a page and with no page (DEV-1371): a click on a row
/// fills the pane, ↓ moves the selection and Return opens it, and what the page hears from
/// `tabs.query({active: true, currentWindow: true})`, `windows.getCurrent()` and
/// `tabs.getCurrent()`. The page reports all of it in its title, which the popup's view carries
/// as its identifier.
///
/// Chrome documents that a popup's current window is the browser window it belongs to, so the
/// query answers its active tab and `windows.getCurrent` that window; `tabs.getCurrent` answers no
/// tab, since a popup isn't one. From a page, Arx must answer the same. With no page Arx answers no
/// current window on purpose (DEV-1371); the smoke reports what that looks like to the page.
@MainActor
internal enum ExtensionListDetailPopupSmoke {
	internal static let name = "Arx List Detail Fixture"

	/// Writes the fixture into a fresh folder and loads it into `profileID`.
	internal static func install(runtime: ChromiumRuntime, profileID: UUID) async throws -> String {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("arx-list-detail-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		for (file, text) in [("manifest.json", manifest), ("popup.html", popupHTML), ("popup.js", popupScript)] {
			try Data(text.utf8).write(to: directory.appendingPathComponent(file))
		}

		guard runtime.supportsUnpackedExtensions
		else { throw Failure.check("engine can't load an unpacked extension") }

		let inventory = try await runtime.extensions(profileID: profileID)
		let loaded = try await runtime.loadUnpackedExtension(directory: directory, in: inventory)
		guard let fixture = loaded.extensions.first(where: { $0.name == name })
		else { throw Failure.check("list-detail fixture not loaded") }

		return fixture.id
	}

	/// Opens the popup from `page`, then with no page, and returns one line per way: the APIs'
	/// answers and whether the click and the keys reached it. Throws only when the popup never
	/// shows, or when the page's own popup answers differently from Chrome.
	internal static func run(
		runtime: ChromiumRuntime,
		page: ChromiumPage,
		profileID: UUID,
		extensionID: String
	) async throws -> [String] {
		guard runtime.setExtensionPopupWindows(.init(
			closing: .staysOpen,
			makeWindow: { view, title, _, size in
				let window = NSPanel(
					contentRect: .init(origin: .zero, size: size),
					styleMask: [.titled, .closable, .utilityWindow],
					backing: .buffered,
					defer: false
				)
				window.title = title
				window.contentView = view
				return window
			},
			resizeWindow: { window, size in
				let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
				window.setContentSize(size)
				window.setFrameTopLeftPoint(topLeft)
			}
		))
		else { throw Failure.check("presenter refused") }

		defer { runtime.setExtensionPopupWindows(nil) }

		var lines: [String] = []

		// From a page, as the site menu opens it.
		guard let source = page.view.window
		else { throw Failure.check("source closed") }

		source.makeKeyAndOrderFront(nil)
		try await ExtensionActionSmoke.waitForKeyHost(in: page.view, window: source)
		try runtime.configureContentHosting(on: page, enabled: true)
		defer { cleanUp("content host") { try runtime.configureContentHosting(on: page, enabled: false) } }
		source.makeKeyAndOrderFront(nil)
		try await ExtensionActionSmoke.waitForKeyHost(in: page.view, window: source)
		let point = CGPoint(x: source.frame.minX + 120, y: source.frame.maxY - 60)
		guard try runtime.runExtensionAction(extensionID, on: page, at: point) == .popup
		else { throw Failure.check("the page's action had no popup") }

		let fromPage = try await exercise(way: "page")
		lines.append(fromPage.line)
		// Chrome: the popup's window is the page's; the query answers its tab; a popup is no tab.
		guard fromPage.facts["q"] == "1", fromPage.facts["w"] == "own", fromPage.facts["t"] == "none"
		else { throw Failure.check("a page's popup answers unlike Chrome: \(fromPage.line)") }

		// With no page, as the command bar opens it (DEV-1371).
		try runtime.openExtensionPopupWithoutPage(extensionID, in: profileID, placement: .centered)
		lines.append(try await exercise(way: "pageless").line)
		return lines
	}

	private struct Outcome {
		var facts: [String: String]
		var line: String
	}

	/// Waits for the open popup's probes, clicks the second row, presses ↓ and Return, closes it.
	private static func exercise(way: String) async throws -> Outcome {
		let view = try await wait("\(way) popup ready") { popupView(ready: true) }
		guard let window = view.window
		else { throw Failure.check("\(way) popup has no window") }

		let key: Bool = await waitQuietly { window.isKeyWindow }
		let probes = facts(view)

		// A click on the second row selects it and fills the pane.
		try click(row: 1, in: view)
		let clicked: Bool = await waitQuietly { facts(view)["detail"] == "1" }

		// ↓ moves to the third row; Return opens it.
		try press(keyCode: 125, characters: "\u{F701}", in: window)
		try press(keyCode: 36, characters: "\r", in: window)
		let keyed: Bool = await waitQuietly { facts(view)["detail"] == "2" }

		let last = facts(view)
		window.performClose(nil)
		_ = await waitQuietly { popupView(ready: false) == nil }

		let line = "ARX_LIST_DETAIL way=\(way) key=\(key) q=\(probes["q"] ?? "?") w=\(probes["w"] ?? "?") "
			+ "t=\(probes["t"] ?? "?") click=\(clicked) keys=\(keyed) clicks=\(last["clicks"] ?? "?") "
			+ "keydowns=\(last["keys"] ?? "?") focus=\(last["focus"] ?? "?")"
		return .init(facts: probes, line: line)
	}

	/// The popup's view, which carries the page's title as its identifier; once `ready`, only after
	/// the page's probes have answered.
	private static func popupView(ready: Bool) -> NSView? {
		for window in NSApplication.shared.windows where window.isVisible {
			guard let content = window.contentView, let view = find(in: content) else { continue }
			if !ready || view.identifier?.rawValue.contains(":probing") == false { return view }
		}
		return nil
	}

	private static func find(in view: NSView) -> NSView? {
		if view.identifier?.rawValue.hasPrefix("DEV1500:") == true { return view }
		for subview in view.subviews {
			if let found = find(in: subview) { return found }
		}
		return nil
	}

	/// The title's `name=value` pairs.
	private static func facts(_ view: NSView) -> [String: String] {
		let pairs = (view.identifier?.rawValue ?? "").split(separator: ":").compactMap { pair -> (String, String)? in
			let parts = pair.split(separator: "=", maxSplits: 1)
			return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
		}
		return Dictionary(pairs, uniquingKeysWith: { _, last in last })
	}

	/// Row `row` is 36 points tall, 40 apart from 8 points down, 150 wide (the fixture's CSS).
	private static func click(row: Int, in view: NSView) throws {
		guard let window = view.window else { throw Failure.check("click: no window") }

		let y = CGFloat(8 + row * 40 + 18)
		let point = NSPoint(x: 75, y: view.isFlipped ? y : view.bounds.height - y)
		let location = view.convert(point, to: nil)
		let timestamp = ProcessInfo.processInfo.systemUptime
		for (offset, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
			guard let event = NSEvent.mouseEvent(
				with: type,
				location: location,
				modifierFlags: [],
				timestamp: timestamp + Double(offset) * 0.001,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: offset + 1,
				clickCount: 1,
				pressure: offset == 0 ? 1 : 0
			)
			else { throw Failure.check("mouse event") }

			window.sendEvent(event)
		}
	}

	private static func press(keyCode: UInt16, characters: String, in window: NSWindow) throws {
		let timestamp = ProcessInfo.processInfo.systemUptime
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			guard let event = NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: [],
				timestamp: type == .keyDown ? timestamp : timestamp + 0.001,
				windowNumber: window.windowNumber,
				context: nil,
				characters: characters,
				charactersIgnoringModifiers: characters,
				isARepeat: false,
				keyCode: keyCode
			)
			else { throw Failure.check("key event") }

			window.sendEvent(event)
		}
	}

	private static func wait<Value>(_ step: String, _ found: () -> Value?) async throws -> Value {
		for _ in 0..<200 {
			try Task.checkCancellation()

			if let value = found() { return value }
			try await Task.sleep(for: .milliseconds(50))
		}

		throw Failure.check("timed out: \(step)")
	}

	/// Whether `ready` turns true within two seconds; a no is a finding, not a failure.
	private static func waitQuietly(_ ready: () -> Bool) async -> Bool {
		for _ in 0..<40 {
			if ready() { return true }
			try? await Task.sleep(for: .milliseconds(50))
		}
		return ready()
	}

	private enum Failure: Error {
		case check(String)
	}

	private static let manifest = """
	{"manifest_version": 3, "name": "\(name)", "version": "1",
	 "action": {"default_popup": "popup.html"}}
	"""

	private static let popupHTML = """
	<!doctype html><html><head><meta charset="utf-8"><title>DEV1500:probing</title>
	<style>
	html, body { margin: 0; width: 420px; height: 200px; font: 13px system-ui; }
	.row { position: absolute; left: 0; width: 150px; height: 36px; background: #eee; }
	.row.selected { background: #9cf; }
	#detail { position: absolute; left: 160px; top: 8px; width: 250px; height: 180px; }
	</style></head><body>
	<div class="row" style="top: 8px">One</div>
	<div class="row" style="top: 48px">Two</div>
	<div class="row" style="top: 88px">Three</div>
	<div id="detail"></div>
	<script src="popup.js"></script></body></html>
	"""

	/// Reports in the title: `q` the query's tab count, `w` own/other/err for the current window,
	/// `t` none/tab/err for tabs.getCurrent, the selection, the opened row, clicks and key presses
	/// heard, and whether the document had focus.
	private static let popupScript = """
	const facts = {q: '?', w: '?', t: '?', sel: -1, detail: -1, clicks: 0, keys: 0, probing: true};
	const rows = [...document.querySelectorAll('.row')];
	const show = () => {
	  document.title = 'DEV1500' + (facts.probing ? ':probing' : '') + `:q=${facts.q}:w=${facts.w}:t=${facts.t}` +
	    `:sel=${facts.sel}:detail=${facts.detail}:clicks=${facts.clicks}:keys=${facts.keys}` +
	    `:focus=${document.hasFocus()}`;
	};
	const select = index => {
	  facts.sel = index;
	  rows.forEach((row, at) => row.classList.toggle('selected', at === index));
	};
	const open = index => {
	  facts.detail = index;
	  document.getElementById('detail').textContent = rows[index].textContent;
	};
	rows.forEach((row, index) => row.addEventListener('click', () => {
	  facts.clicks += 1; select(index); open(index); show();
	}));
	document.addEventListener('keydown', event => {
	  facts.keys += 1;
	  if (event.key === 'ArrowDown') select(Math.min(facts.sel + 1, rows.length - 1));
	  if (event.key === 'ArrowUp') select(Math.max(facts.sel - 1, 0));
	  if (event.key === 'Enter' && facts.sel >= 0) open(facts.sel);
	  show();
	});
	Promise.allSettled([
	  chrome.tabs.query({active: true, currentWindow: true}),
	  chrome.windows.getCurrent(),
	  chrome.tabs.getCurrent(),
	]).then(([query, current, tab]) => {
	  facts.q = query.status === 'fulfilled' ? String(query.value.length) : 'err';
	  facts.w = current.status !== 'fulfilled' ? 'err'
	    : query.status === 'fulfilled' && query.value[0] && query.value[0].windowId === current.value.id ? 'own'
	    : 'other';
	  facts.t = tab.status !== 'fulfilled' ? 'err' : tab.value ? 'tab' : 'none';
	  facts.probing = false;
	  show();
	});
	"""
}
