import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page's HTML full screen is Arx's (#3, #4): the element is laid over the page in the
/// tab's own web view and reported, so the app fills the tab's window with it, and WebKit never
/// moves the view into a window of its own.
@Suite(.serialized)
@MainActor
internal struct WebKitPageFullScreenTests {
	private static let html: String = """
	<title>Player</title>
	<style>
	body { margin: 0 } #shell { transform: translateZ(0); margin: 40px; width: 200px; height: 120px }
	#player:fullscreen { color: rgb(1, 2, 3) }
	#player:-webkit-full-screen { outline-color: rgb(4, 5, 6) }
	</style>
	<div id="shell"><div id="player">Player</div></div>
	<video id="clip"></video>
	<iframe id="frame" allowfullscreen srcdoc="<p id='inner'>Inner</p>"></iframe>
	<iframe id="closed" srcdoc="<p id='inner'>Same origin</p>"></iframe>
	<iframe id="none" allow="fullscreen 'none'" allowfullscreen srcdoc="<p id='inner'>None</p>"></iframe>
	<iframe id="elsewhere" allow="fullscreen https://other.example" srcdoc="<p id='inner'>Elsewhere</p>"></iframe>
	<script>
	window.changes = [];
	document.addEventListener('fullscreenchange', () => {
		window.changes.push(document.fullscreenElement ? document.fullscreenElement.id : null);
	});
	</script>
	"""

	private func loadedPage(_ pages: [String: String] = ["/": Self.html]) async throws -> (WebKitPage, LoopbackPageServer, URL) {
		let server = try LoopbackPageServer(pages: pages)
		let base = try await server.start()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		page.load(base.appending(path: "/"))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}

		// The child frames load their own documents a moment later.
		try await Task.sleep(for: .milliseconds(200))
		return (page, server, base)
	}

	/// Runs `script` in the page's own world, as the page's player would.
	@discardableResult
	private func run(
		_ script: String,
		in page: WebKitPage
	) async throws -> Any? {
		try await page.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
	}

	private func wait(
		_ seconds: Double = 5,
		until condition: () -> Bool
	) async throws {
		for _ in 0 ..< Int(seconds * 50) where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	@Test
	internal func requestFullscreenFillsTheTabsOwnViewAndIsReported() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}
		var reports: [Bool] = []
		page.onFullScreen = { reports.append($0) }

		let shown = try await run("""
		await document.getElementById('player').requestFullscreen();
		const player = document.getElementById('player');
		const box = player.getBoundingClientRect();
		return [
			document.fullscreenElement?.id ?? '', document.webkitFullscreenElement?.id ?? '',
			String(document.fullscreen), getComputedStyle(player).position,
			String(box.width === window.innerWidth && box.height === window.innerHeight),
			window.changes.join(','), getComputedStyle(player).color, getComputedStyle(player).outlineColor
		].join('|');
		""", in: page) as? String

		// The page's own `:fullscreen` rules apply, as in a browser's full screen.
		#expect(shown == "player|player|true|fixed|true|player|rgb(1, 2, 3)|rgb(4, 5, 6)")
		try await wait { page.isInPageFullScreen }
		#expect(reports == [true])

		// The view stays the tab's: WebKit never took it for a window of its own.
		#expect(page.webView.fullscreenState == .notInFullscreen)

		// The page's own exit puts it back and tells Arx.
		let left = try await run("""
		await document.exitFullscreen();
		return [
			String(document.fullscreenElement), getComputedStyle(document.getElementById('player')).position,
			window.changes.join(',')
		].join('|');
		""", in: page) as? String
		#expect(left == "null|static|player,")
		try await wait { !page.isInPageFullScreen }
		#expect(reports == [true, false])
	}

	@Test
	internal func escapeAndArxsExitLeave() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		try await run("await document.getElementById('player').requestFullscreen();", in: page)
		try await wait { page.isInPageFullScreen }

		// Escape leaves before the page hears it.
		let escape = try await run("""
		let heard = false;
		window.addEventListener('keydown', () => { heard = true; });
		document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
		return [String(document.fullscreenElement), String(heard)].join('|');
		""", in: page) as? String
		#expect(escape == "null|false")
		try await wait { !page.isInPageFullScreen }

		// Arx's own exit (the app's Escape, a tab switch, a closed tab) reaches the page.
		try await run("await document.getElementById('player').requestFullscreen();", in: page)
		try await wait { page.isInPageFullScreen }
		page.exitFullScreen()
		#expect(!page.isInPageFullScreen)
		for _ in 0 ..< 100 {
			let element = try await run("return String(document.fullscreenElement);", in: page) as? String
			if element == "null" { break }
			try await Task.sleep(for: .milliseconds(20))
		}
		let after = try await run("return [String(document.fullscreenElement), window.changes.join(',')].join('|');", in: page) as? String
		#expect(after == "null|player,,player,")
	}

	@Test
	internal func aVideosWebKitFullScreenIsArxsToo() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		let shown = try await run("""
		const clip = document.getElementById('clip');
		clip.webkitEnterFullscreen();
		await new Promise((resolve) => setTimeout(resolve, 50));
		return [document.fullscreenElement?.id ?? '', String(clip.webkitDisplayingFullscreen)].join('|');
		""", in: page) as? String
		#expect(shown == "clip|true")
		try await wait { page.isInPageFullScreen }
		#expect(page.webView.fullscreenState == .notInFullscreen)
	}

	@Test
	internal func aChildFrameFillsTheScreenThroughItsFrameElement() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		// WebKit before macOS 27.3, as on CI's runner, refuses a child frame's full screen asked
		// for by a script ("Full screen is not allowed"); 27.3 lets it, as Arx relies on.
		try await withKnownIssue("A script's full screen in a child frame needs macOS 27.3") {
			try await self.childFrameFillsTheScreen(page)
		} when: {
			!ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
		}
	}

	private func childFrameFillsTheScreen(_ page: WebKitPage) async throws {
		let shown = try await run("""
		const frame = document.getElementById('frame');
		await frame.contentDocument.getElementById('inner').requestFullscreen();
		return [
			document.fullscreenElement?.id ?? '', frame.contentDocument.fullscreenElement?.id ?? '',
			getComputedStyle(frame).position
		].join('|');
		""", in: page) as? String
		#expect(shown == "frame|inner|fixed")
		try await wait { page.isInPageFullScreen }

		// Leaving in the main frame takes the child frame's element down too.
		page.exitFullScreen()
		for _ in 0 ..< 100 {
			let inner = try await run(
				"return String(document.getElementById('frame').contentDocument.fullscreenElement);",
				in: page
			) as? String
			if inner == "null" { break }
			try await Task.sleep(for: .milliseconds(20))
		}
		let inner = try await run(
			"return String(document.getElementById('frame').contentDocument.fullscreenElement);",
			in: page
		) as? String
		#expect(inner == "null")

		// A same-origin frame without `allowfullscreen` takes it, as full screen's default
		// policy, `'self'`, lets it in WebKit too.
		page.exitFullScreen()
		try await wait { !page.isInPageFullScreen }
		let native = try await run(
			"return String(document.getElementById('closed').contentDocument.fullscreenEnabled);",
			in: page
		) as? String
		#expect(native == "true")
		let sameOrigin = try await run("""
		const closed = document.getElementById('closed');
		await closed.contentDocument.getElementById('inner').requestFullscreen();
		return document.fullscreenElement?.id ?? '';
		""", in: page) as? String
		#expect(sameOrigin == "closed")
		try await wait { page.isInPageFullScreen }
		page.exitFullScreen()
		try await wait { !page.isInPageFullScreen }

		// A frame in a shadow root is found there.
		let shadowed = try await run("""
		const host = document.createElement('div');
		document.body.append(host);
		const frame = document.createElement('iframe');
		frame.id = 'shadowed';
		frame.setAttribute('allowfullscreen', '');
		frame.srcdoc = "<p id='inner'>Shadowed</p>";
		host.attachShadow({ mode: 'open' }).append(frame);
		await new Promise((resolve) => frame.addEventListener('load', resolve, { once: true }));
		await frame.contentDocument.getElementById('inner').requestFullscreen();
		return host.shadowRoot.fullscreenElement?.id ?? '';
		""", in: page) as? String
		#expect(shadowed == "shadowed")
		try await wait { page.isInPageFullScreen }
		page.exitFullScreen()
		try await wait { !page.isInPageFullScreen }

		// The page hears Arx's exit a moment later.
		for _ in 0 ..< 100 {
			let element = try await run("return String(document.fullscreenElement);", in: page) as? String
			if element == "null" { break }
			try await Task.sleep(for: .milliseconds(20))
		}

		// One whose `allow` names `'none'` is refused, though it also has `allowfullscreen`.
		let none = try await run("""
		const none = document.getElementById('none');
		try {
			await none.contentDocument.getElementById('inner').requestFullscreen();
			return 'shown';
		} catch (error) {
			return error.name + '|' + String(document.fullscreenElement);
		}
		""", in: page) as? String
		#expect(none == "TypeError|null")

		// Nor one whose `allow` names only another origin. Its own script can't skip the check by
		// asking the parent directly: the parent checks the asking frame's origin.
		let elsewhere = try await run("""
		const frame = document.getElementById('elsewhere');
		frame.contentWindow.eval("parent.postMessage({ __arxFullScreen: 'request' }, '*')");
		await new Promise((resolve) => setTimeout(resolve, 200));
		return String(document.fullscreenElement);
		""", in: page) as? String
		#expect(elsewhere == "null")
		#expect(!page.isInPageFullScreen)
	}

	/// A page whose CSP forbids inline styles still lays the element over the page.
	@Test
	internal func aPageThatForbidsInlineStylesStillFillsTheView() async throws {
		let strict = """
		<meta http-equiv="Content-Security-Policy" content="style-src 'none'">
		<title>Strict</title>
		<div id="player">Player</div>
		"""
		let (page, server, _) = try await loadedPage(["/": strict])
		defer {
			page.close()
			server.stop()
		}

		let shown = try await run("""
		const player = document.getElementById('player');
		await player.requestFullscreen();
		const box = player.getBoundingClientRect();
		return [getComputedStyle(player).position, String(box.width === window.innerWidth)].join('|');
		""", in: page) as? String
		#expect(shown == "fixed|true")
		try await wait { page.isInPageFullScreen }
	}

	/// An element in a shadow root that's taken out of it leaves full screen.
	@Test
	internal func anElementLeavingItsShadowRootLeaves() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		try await run("""
		const host = document.createElement('div');
		document.body.append(host);
		const root = host.attachShadow({ mode: 'closed' });
		const player = document.createElement('div');
		root.append(player);
		window.shadowPlayer = player;
		await player.requestFullscreen();
		""", in: page)
		try await wait { page.isInPageFullScreen }
		try await run("window.shadowPlayer.remove();", in: page)
		try await wait { !page.isInPageFullScreen }
	}

	/// A child frame that loads another document while it fills the screen leaves it: the new
	/// document never asked.
	@Test
	internal func aChildFrameLoadingAnotherDocumentLeaves() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		try await run(
			"await document.getElementById('frame').contentDocument.getElementById('inner').requestFullscreen();",
			in: page
		)
		try await wait { page.isInPageFullScreen }
		try await run("document.getElementById('frame').srcdoc = '<p>Next</p>';", in: page)
		try await wait { !page.isInPageFullScreen }
		let element = try await run("return String(document.fullscreenElement);", in: page) as? String
		#expect(element == "null")
	}

	@Test
	internal func aNewDocumentAndClosingLeave() async throws {
		let (page, server, base) = try await loadedPage(["/": Self.html, "/next": "<title>Next</title>"])
		defer { server.stop() }
		var reports: [Bool] = []
		page.onFullScreen = { reports.append($0) }

		try await run("await document.getElementById('player').requestFullscreen();", in: page)
		try await wait { page.isInPageFullScreen }
		page.load(base.appending(path: "/next"))
		try await wait { !page.isInPageFullScreen }
		#expect(reports == [true, false])

		page.load(base.appending(path: "/"))
		for _ in 0 ..< 300 where page.webView.isLoading || page.navigation.title != "Player" {
			try await Task.sleep(for: .milliseconds(20))
		}
		try await run("await document.getElementById('player').requestFullscreen();", in: page)
		try await wait { page.isInPageFullScreen }
		page.close()
		#expect(!page.isInPageFullScreen)
		#expect(reports == [true, false, true, false])
	}

	/// Only what the person started takes the screen: a request without the window's user
	/// activation (it lasts five seconds in WebKit) is refused and Arx never hears it.
	@Test
	internal func aRequestWithoutTheUsersActivationIsRefused() async throws {
		let (page, server, _) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		let refused = try await page.webView.callAsyncJavaScript("""
		await new Promise((resolve) => setTimeout(resolve, 5500));
		try {
			await document.getElementById('player').requestFullscreen();
			return 'shown';
		} catch (error) {
			return error.name + '|' + String(document.fullscreenElement);
		}
		""", arguments: [:], in: nil, contentWorld: .page) as? String
		#expect(refused == "TypeError|null")
		try await Task.sleep(for: .milliseconds(200))
		#expect(!page.isInPageFullScreen)
	}
}
