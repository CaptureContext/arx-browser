import AppKit
import Foundation
import JavaScriptCore
import Testing
import WebKit

@testable import ElementPicker

/// DEV-1505 (Max, 13 Dec 2026): a WebKit page's background colors paint fainter by a factor of
/// their own alpha, html and body by 0.05, headers by 0.40, everything else by 0.25. The factors
/// and the arithmetic run as the page runs them, in JavaScriptCore; the whole script in an
/// offscreen `WKWebView`. Max, 14 Dec 2026: controls and overlays keep their own colors.
@Suite
internal struct TransparentPageStylesTests {
	private let context: JSContext

	internal init() throws {
		let context = try #require(JSContext())
		context.evaluateScript(TransparentPageStyles.core + "\nglobalThis.__core = { parseColor, factor, factorValue, scaled, css };")
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
		self.context = context
	}

	// MARK: - Colors

	@Test
	internal func itReadsComputedColors() {
		#expect(color("rgb(255, 255, 255)") == [255, 255, 255, 1])
		#expect(color("rgba(0, 0, 0, 0)") == [0, 0, 0, 0])
		#expect(color("rgba(10, 20, 30, 0.5)") == [10, 20, 30, 0.5])
		#expect(color("rgb(10 20 30 / 50%)") == [10, 20, 30, 0.5])
		#expect(color("transparent") == [0, 0, 0, 0])
		// A color space getComputedStyle keeps as written is unknown, so it's left as it is.
		#expect(color("oklch(0.7 0.1 200)") == nil)
	}

	// MARK: - Factors

	@Test
	internal func theFactorsAreMaxs() {
		#expect(TransparentPageStyles.rootFactor == 0.05)
		#expect(TransparentPageStyles.headerFactor == 0.40)
		#expect(TransparentPageStyles.otherFactor == 0.25)
		#expect(factor(tag: "html", isRoot: true) == 0.05)
		#expect(factor(tag: "body", isRoot: true) == 0.05)
		#expect(factor(tag: "header") == 0.4)
		#expect(factor(tag: "nav") == 0.4)
		#expect(factor(tag: "div", role: "banner") == 0.4)
		#expect(factor(tag: "div", role: "navigation") == 0.4)
		#expect(factor(tag: "div", position: "sticky") == 0.4)
		#expect(factor(tag: "div", position: "fixed") == 0.4)
		#expect(factor(tag: "div") == 0.25)
		#expect(factor(tag: "pre") == 0.25)
		#expect(factor(tag: "section", position: "relative") == 0.25)
	}

	/// Controls, overlays and floating boxes keep their own colors, with everything inside them;
	/// a header and a fixed bar across the viewport still fade like headers.
	@Test
	internal func controlsAndOverlaysKeepTheirOwnColor() {
		#expect(TransparentPageStyles.overlayZIndex == 10)
		for tag in ["button", "input", "select", "textarea", "option", "progress", "meter"] {
			#expect(factor(tag: tag) == 1, "\(tag)")
		}
		for role in ["button", "switch", "checkbox", "radio", "tab", "slider", "option", "menuitem", "combobox", "textbox", "searchbox", "spinbutton"] {
			#expect(factor(tag: "div", role: role) == 1, "\(role)")
		}
		for role in ["dialog", "alertdialog", "menu", "listbox", "tooltip"] {
			#expect(factor(tag: "div", role: role) == 1, "\(role)")
		}
		#expect(factor(tag: "dialog") == 1)
		#expect(factor(tag: "details-menu") == 1)
		#expect(factor(tag: "div", ["overlay": true]) == 1)
		#expect(factor(tag: "div", ["inside": true]) == 1)
		// Floating: positioned and raised, unless it's a header or a fixed bar one way.
		#expect(factor(tag: "div", position: "absolute", ["zIndex": 10]) == 1)
		#expect(factor(tag: "div", position: "absolute", ["zIndex": 9]) == 0.25)
		#expect(factor(tag: "div", position: "absolute") == 0.25)
		#expect(factor(tag: "div", position: "fixed", ["zIndex": 50]) == 1)
		#expect(factor(tag: "div", position: "fixed", ["zIndex": 50, "across": true, "down": true]) == 1)
		#expect(factor(tag: "div", position: "fixed", ["zIndex": 50, "across": true]) == 0.4)
		#expect(factor(tag: "div", position: "fixed", ["zIndex": 50, "down": true]) == 0.4)
		#expect(factor(tag: "div", position: "fixed", ["zIndex": 5]) == 0.4)
		#expect(factor(tag: "header", position: "fixed", ["zIndex": 50]) == 0.4)
		#expect(factor(tag: "div", position: "sticky", ["zIndex": 50]) == 0.4)
		// A link styled as a button keeps; only a link, summary or label.
		#expect(factor(tag: "a", ["button": true]) == 1)
		#expect(factor(tag: "summary", ["button": true]) == 1)
		#expect(factor(tag: "div", ["button": true]) == 0.25)
		#expect(factor(tag: "a") == 0.25)
		// An embedded page's box keeps; what's in it is another document, which the script never runs in.
		for tag in ["iframe", "frame", "embed", "object"] {
			#expect(factor(tag: tag) == 1, "\(tag)")
		}
		// The page itself always fades.
		#expect(factor(tag: "body", isRoot: true, ["overlay": true, "inside": true]) == 0.05)
	}

	/// DEV-1556: a page declares a factor with `--arx-transparent-factor`: a number, a percentage
	/// or `none`, clamped to 0...1.
	@Test
	internal func aDeclaredFactorReadsLikeCSS() {
		#expect(TransparentPageStyles.factorProperty == "--arx-transparent-factor")
		#expect(TransparentPageStyles.modeProperty == "--arx-transparent-mode")
		#expect(factorValue("0.6") == 0.6)
		#expect(factorValue(" .5 ") == 0.5)
		#expect(factorValue("40%") == 0.4)
		#expect(factorValue("none") == 1)
		#expect(factorValue("NONE") == 1)
		#expect(factorValue("2") == 1)
		#expect(factorValue("-1") == 0)
		#expect(factorValue("0") == 0)
		#expect(factorValue("") == nil)
		#expect(factorValue("half") == nil)
		#expect(factorValue("0.5px") == nil)
		#expect(factorValue("%") == nil)
	}

	/// A factor set on an element wins over every rule; inherited, it replaces the automatic
	/// factors but gives way to controls and overlays; `manual` turns the automatic factors off.
	@Test
	internal func aDeclaredFactorAndTheManualMode() {
		#expect(factor(tag: "div", ["declared": 0.6, "declaredOwn": true]) == 0.6)
		#expect(factor(tag: "button", ["declared": 0.6, "declaredOwn": true]) == 0.6)
		#expect(factor(tag: "div", ["declared": 0.6, "declaredOwn": true, "inside": true]) == 0.6)
		#expect(factor(tag: "body", isRoot: true, ["declared": 0.3, "declaredOwn": true]) == 0.3)
		#expect(factor(tag: "div", ["declared": 0.6]) == 0.6)
		#expect(factor(tag: "header", ["declared": 0.6]) == 0.6)
		#expect(factor(tag: "button", ["declared": 0.6]) == 1)
		#expect(factor(tag: "div", ["declared": 0.6, "inside": true]) == 1)
		#expect(factor(tag: "body", isRoot: true, ["declared": 0.3]) == 0.3)
		#expect(factor(tag: "div", ["manual": true]) == 1)
		#expect(factor(tag: "header", ["manual": true]) == 1)
		#expect(factor(tag: "body", isRoot: true, ["manual": true]) == 1)
		#expect(factor(tag: "div", ["manual": true, "declared": 0.5]) == 0.5)
	}

	/// The alpha is multiplied, not set: a color that's already see-through gets fainter by the
	/// same factor, so a stack of them still blends.
	@Test
	internal func theAlphaIsMultipliedNotSet() {
		#expect(scaled([255, 255, 255, 1], by: 0.05) == "rgba(255, 255, 255, 0.05)")
		#expect(scaled([255, 255, 255, 1], by: 0.25) == "rgba(255, 255, 255, 0.25)")
		#expect(scaled([0, 0, 0, 0.5], by: 0.25) == "rgba(0, 0, 0, 0.125)")
		#expect(scaled([20, 40, 60, 0.4], by: 0.4) == "rgba(20, 40, 60, 0.16)")
		// Nothing to scale.
		#expect(scaled([0, 0, 0, 0], by: 0.25) == nil)
		#expect(scaled(nil, by: 0.25) == nil)
	}

	@Test
	internal func theSheetSetsEachGroupInALayer() {
		let css = core.objectForKeyedSubscript("css").call(withArguments: [[["0", "rgba(255, 255, 255, 0.05)"]]])?.toString()
		#expect(css == """
		arx-transparent-pages {}
		@layer arx-transparent-pages {
		[data-arx-transparent="0"] { background-color: rgba(255, 255, 255, 0.05) !important; }
		}
		""")
	}

	// MARK: - On a page

	private static let page: String = """
	<!doctype html>
	<html><head><style>
	html { background: #fff; }
	body { margin: 0; color: #111; background: #fff; }
	#app { background: #fff !important; min-height: 100vh; }
	header { background: #fff; height: 60px; }
	.bar { position: sticky; top: 0; background: rgb(20, 40, 60); height: 40px; }
	.card { background: rgba(0, 0, 0, 0.5); width: 300px; height: 100px; }
	.gradient { background: linear-gradient(red, blue); height: 40px; }
	.hero { background: #eee url("hero.png"); height: 100px; }
	</style></head><body>
	<div id="app"><div class="bar">Bar</div><header>Header</header><div class="card">Card</div>
	<div class="gradient">Gradient</div><div class="hero">Hero</div><p id="text">Text</p></div>
	</body></html>
	"""

	/// Each background paints fainter by its factor, a site's own `!important` included, and the
	/// see-through card fainter by the same factor; text, gradients and images stay.
	@MainActor
	@Test
	internal func everyBackgroundPaintsFainterOnAPage() async throws {
		let page = try await WebPage(html: Self.page)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let backgrounds: [String] = try await page.run("""
		return ['html', 'body', '#app', 'header', '.bar', '.card', '.hero', '#text']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == [
			"rgba(255, 255, 255, 0.05)",
			"rgba(255, 255, 255, 0.05)",
			"rgba(255, 255, 255, 0.25)",
			"rgba(255, 255, 255, 0.4)",
			"rgba(20, 40, 60, 0.4)",
			"rgba(0, 0, 0, 0.125)",
			"rgba(238, 238, 238, 0.25)",
			"rgba(0, 0, 0, 0)",
		])
		let kept: [String] = try await page.run("""
		return [getComputedStyle(document.querySelector('.gradient')).backgroundImage,
			getComputedStyle(document.querySelector('.hero')).backgroundImage,
			getComputedStyle(document.body).color];
		""")
		#expect(kept[0].contains("linear-gradient"))
		#expect(kept[1].contains("hero.png"))
		#expect(kept[2] == "rgb(17, 17, 17)")
	}

	private static let controlsPage: String = """
	<!doctype html>
	<html><head><style>
	body { margin: 0; background: #fff; }
	.topbar { position: fixed; top: 0; left: 0; right: 0; height: 40px; z-index: 50; background: rgb(10, 10, 10); }
	button { background: rgb(0, 128, 255); }
	.download { display: inline-flex; padding: 10px 16px; border-radius: 12px; background: rgb(51, 51, 51); }
	.card { display: block; padding: 16px; border-radius: 12px; width: 500px; height: 200px; background: rgb(60, 60, 60); }
	.anchor { position: relative; }
	.menu { position: absolute; top: 100%; left: 0; z-index: 100; background: rgb(30, 30, 30); }
	.menu li { background: rgb(40, 40, 40); }
	dialog .inside { background: rgb(70, 70, 70); }
	</style></head><body>
	<div class="topbar">Bar</div>
	<div style="height: 60px"></div>
	<button id="button">Button</button>
	<a class="download" href="#">Download</a>
	<a class="card" href="#">Card</a>
	<div class="anchor"><ul class="menu"><li id="item">Item</li></ul></div>
	<dialog open style="background: rgb(80, 80, 80)"><p class="inside">Sheet</p></dialog>
	<div id="pop" popover style="background: rgb(90, 90, 90)">Popover</div>
	<iframe id="frame" style="background: rgb(100, 100, 100)" srcdoc="<body style='background: rgb(110, 110, 110)'>Inside</body>"></iframe>
	</body></html>
	"""

	/// On a page: buttons, a link styled as one, a raised menu and what's in it, a dialog and a
	/// popover keep their colors, and so do an iframe and the page inside it; a fixed bar across
	/// the top and a big link card fade.
	@MainActor
	@Test
	internal func controlsAndOverlaysKeepOnAPage() async throws {
		let page = try await WebPage(html: Self.controlsPage)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let backgrounds: [String] = try await page.run("""
		document.getElementById('pop').showPopover();
		globalThis.__arxTransparentPages.run();
		const frame = document.getElementById('frame');
		await new Promise((resolve) => frame.contentDocument?.readyState === 'complete' ? resolve() : frame.addEventListener('load', resolve, { once: true }));
		return ['.topbar', '#button', '.download', '.card', '.menu', '#item', 'dialog', 'dialog .inside', '#pop', '#frame']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor)
			.concat([getComputedStyle(frame.contentDocument.body).backgroundColor]);
		""")
		#expect(backgrounds == [
			"rgba(10, 10, 10, 0.4)",
			"rgb(0, 128, 255)",
			"rgb(51, 51, 51)",
			"rgba(60, 60, 60, 0.25)",
			"rgb(30, 30, 30)",
			"rgb(40, 40, 40)",
			"rgb(80, 80, 80)",
			"rgb(70, 70, 70)",
			"rgb(90, 90, 90)",
			"rgb(100, 100, 100)",
			"rgb(110, 110, 110)",
		])
	}

	private static let declaringPage: String = """
	<!doctype html>
	<html><head><style>
	body { margin: 0; background: #fff; }
	.panel { --arx-transparent-factor: 0.6; background: rgb(10, 20, 30); }
	.panel .child { background: rgb(40, 50, 60); }
	.panel button { background: rgb(0, 128, 255); }
	.panel .clear { --arx-transparent-factor: 0; background: rgb(70, 80, 90); }
	.solid { --arx-transparent-factor: none; background: rgb(100, 110, 120); }
	.plain { background: rgb(130, 140, 150); }
	</style></head><body>
	<div class="panel"><p class="child">Child</p><button>Button</button><div class="clear">Clear</div></div>
	<div class="solid">Solid</div><div class="plain">Plain</div>
	</body></html>
	"""

	/// On a page: a declared factor applies to its element and what's inside, but not to a button
	/// inside; `0` clears and `none` keeps. With `manual` on the root nothing fades by Arx's rules.
	@MainActor
	@Test
	internal func aPageDeclaresItsFactorsAndMode() async throws {
		let page = try await WebPage(html: Self.declaringPage)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let backgrounds: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		return ['.panel', '.child', 'button', '.clear', '.solid', '.plain', 'body']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == [
			"rgba(10, 20, 30, 0.6)",
			"rgba(40, 50, 60, 0.6)",
			"rgb(0, 128, 255)",
			"rgba(70, 80, 90, 0)",
			"rgb(100, 110, 120)",
			"rgba(130, 140, 150, 0.25)",
			"rgba(255, 255, 255, 0.05)",
		])
		let manual: [String] = try await page.run("""
		document.documentElement.style.setProperty('--arx-transparent-mode', 'manual');
		globalThis.__arxTransparentPages.run();
		return ['.panel', '.plain', 'body']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(manual == ["rgba(10, 20, 30, 0.6)", "rgb(130, 140, 150)", "rgb(255, 255, 255)"])
	}

	/// DEV-1555: a Boost's sheet sets a picked element's factor, which the transparent pages
	/// script reads like a site's own; a site's own declaration gives way to it.
	@MainActor
	@Test
	internal func aBoostSetsAnElementsFactor() async throws {
		let boosts: [String: Boost] = ["www.example.com": .init(site: "www.example.com", elements: [
			.init(selector: ".plain", transparentFactor: 0.8),
			.init(selector: ".panel", transparentFactor: 0),
		])]
		let page = try await WebPage(html: Self.declaringPage, before: [BoostStyles.documentStartScript(boosts: boosts)])
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let backgrounds: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		return ['.plain', '.panel', '.child']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == ["rgba(130, 140, 150, 0.8)", "rgba(10, 20, 30, 0)", "rgba(40, 50, 60, 0)"])
	}

	private static let lookPage: String = """
	<!doctype html>
	<html><head><style>
	body { margin: 0; background: rgb(250, 240, 230); }
	.card { background: rgb(10, 20, 30); height: 40px; }
	.sheet { position: absolute; top: 0; right: 0; width: 200px; background: rgb(200, 200, 200); }
	.sheet .inner { position: absolute; background: rgb(100, 100, 100); }
	.glass { position: fixed; bottom: 0; left: 0; right: 0; background: rgb(0, 0, 0); backdrop-filter: blur(4px); }
	</style></head><body>
	<div class="card">Card</div>
	<div class="sheet">Sheet<div class="inner">Inner</div></div>
	<div class="glass">Glass</div>
	</body></html>
	"""

	/// Round 3: a page look of Dark or Light keeps the site opaque: nothing fades, and the root,
	/// which paints nothing, takes the body's color, since the view draws no background.
	@MainActor
	@Test
	internal func aSiteKeptOpaqueFadesNothing() async throws {
		let style = BoostStyles.Page(opaqueSites: ["example.com"])
		let page = try await WebPage(html: Self.lookPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return !!globalThis.__arxTransparentPages;")
		let backgrounds: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		return ['html', 'body', '.card', '.sheet'].map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == ["rgb(250, 240, 230)", "rgb(250, 240, 230)", "rgb(10, 20, 30)", "rgb(200, 200, 200)"])
	}

	/// Round 6: a page whose window is in full screen is opaque on any site, as a site kept opaque
	/// is, and its blur rule doesn't bring a blur back: nothing is faint.
	@MainActor
	@Test
	internal func aPageOpaqueEverywhereFadesNothing() async throws {
		let style = BoostStyles.Page(blur: 20, isOpaque: true)
		let page = try await WebPage(html: Self.lookPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return !!globalThis.__arxTransparentPages;")
		let looks: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		const look = (selector) => {
			const style = getComputedStyle(document.querySelector(selector));
			return style.backgroundColor + ' ' + (style.backdropFilter || style.webkitBackdropFilter || 'none');
		};
		return ['html', '.card', '.sheet'].map(look);
		""")
		#expect(looks == ["rgb(250, 240, 230) none", "rgb(10, 20, 30) none", "rgb(200, 200, 200) none"])
	}

	/// Round 7: with Website appearance other than Transparent the page is opaque everywhere, but a
	/// site whose page look is Transparent fades as before.
	@MainActor
	@Test
	internal func aTransparentSiteFadesOnAPageOpaqueElsewhere() async throws {
		let style = BoostStyles.Page(isOpaque: true, transparentSites: ["example.com"])
		let page = try await WebPage(html: Self.lookPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let card: String = try await page.run("""
		return getComputedStyle(document.querySelector('.card')).backgroundColor;
		""")
		#expect(card == "rgba(10, 20, 30, 0.25)")

		let elsewhere = BoostStyles.Page(isOpaque: true, transparentSites: ["other.example"])
		let opaque = try await WebPage(html: Self.lookPage, before: [BoostStyles.documentStartScript(boosts: [:], page: elsewhere)])
		try await opaque.waitFor("return !!globalThis.__arxTransparentPages;")
		let kept: String = try await opaque.run("""
		globalThis.__arxTransparentPages.run();
		return getComputedStyle(document.querySelector('.card')).backgroundColor;
		""")
		#expect(kept == "rgb(10, 20, 30)")

		// The site's own mode comes back, not Arx's: a site drawing its own translucency stays so.
		let manual = Self.lookPage.replacingOccurrences(of: "<style>", with: "<style>:root { --arx-transparent-mode: manual; }")
		let own = try await WebPage(html: manual, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await own.waitFor("return !!globalThis.__arxTransparentPages;")
		let mode: String = try await own.run("""
		globalThis.__arxTransparentPages.run();
		return getComputedStyle(document.documentElement).getPropertyValue('--arx-transparent-mode').trim() + ' ' +
			getComputedStyle(document.querySelector('.card')).backgroundColor;
		""")
		#expect(mode == "manual rgb(10, 20, 30)")
	}

	/// Round 3: with the blur on, a faint box over other content blurs what's behind it; one in
	/// the flow, one inside a blurred box and one with its own backdrop filter don't get one.
	@MainActor
	@Test
	internal func faintBoxesOverOtherContentBlurWhatIsBehind() async throws {
		let style = BoostStyles.Page(blur: 20)
		let page = try await WebPage(html: Self.lookPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let filters: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		const filter = (selector) => {
			const style = getComputedStyle(document.querySelector(selector));
			return style.backdropFilter || style.webkitBackdropFilter || 'none';
		};
		return ['body', '.card', '.sheet', '.inner', '.glass'].map(filter);
		""")
		#expect(filters == ["none", "none", "blur(20px)", "none", "blur(4px)"])
	}

	/// A page shaped like Railway's project canvas (round 4): an app wrapper covering the window, a
	/// canvas of cards, a side panel and a toolbar whose positioned boxes paint nothing, with the
	/// background on an in-flow child, and a panel raised by a z-index without leaving the flow.
	private static let canvasPage = """
	<html><head><style>
	html, body { margin: 0; background: rgb(20, 20, 20); }
	.app { position: fixed; inset: 0; }
	.canvas { position: absolute; inset: 0; }
	.card { position: absolute; left: 40px; top: 40px; width: 120px; height: 60px; background: rgb(40, 40, 40); }
	.deep { padding: 4px; }
	.deep .card { position: static; }
	.panel { position: absolute; top: 0; right: 0; bottom: 0; width: 300px; }
	.panel-body { height: 100%; background: rgb(30, 30, 30); }
	.row { height: 40px; background: rgb(50, 50, 50); }
	.toolbar { position: absolute; left: 8px; top: 120px; }
	.group { margin: 4px; border-radius: 8px; background: rgb(35, 35, 35); }
	.group button { background: transparent; }
	.raised { position: relative; z-index: 1; width: 200px; background: rgb(30, 30, 30); }
	.list { position: relative; }
	.list .item { background: rgb(60, 60, 60); }
	</style></head><body>
	<div class="app">
		<div class="canvas"><div class="card" id="canvas-card"></div></div>
		<div class="deep"><div><div><div class="card" id="plain-card"></div></div></div></div>
		<div class="panel"><div class="panel-body"><div class="row" id="row"></div></div></div>
		<div class="toolbar"><div><div class="group" id="group"><button>+</button></div></div></div>
		<div class="raised" id="raised"></div>
		<div class="list"><div class="item" id="item"></div></div>
	</div>
	</body></html>
	"""

	/// The first box that paints inside a box over other content blurs what's behind it, even
	/// when the positioned box paints nothing itself; boxes under it, cards in a wrapper covering
	/// the window, and content in a box only relatively positioned stay unblurred.
	@MainActor
	@Test
	internal func faintPanelsPaintedByAChildBlurWhatIsBehind() async throws {
		let style = BoostStyles.Page(blur: 20)
		let page = try await WebPage(html: Self.canvasPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let filters: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		const filter = (selector) => {
			const style = getComputedStyle(document.querySelector(selector));
			return style.backdropFilter || style.webkitBackdropFilter || 'none';
		};
		return ['.panel-body', '#row', '#group', '#canvas-card', '#plain-card', '#raised', '#item'].map(filter);
		""")
		#expect(filters == ["blur(20px)", "none", "blur(20px)", "blur(20px)", "none", "blur(20px)", "none"])
	}

	/// Railway's side panel as Max read its computed chain (round 5): the painter is a static grid
	/// row; its parent, the pane, is a static grid item raised with `z-index: 30` inside a relative
	/// grid wrapper that covers the canvas; the stack under it is relative and absolute boxes with
	/// `inset: 0` down to a painted page background.
	private static let railwayPanelPage = """
	<html><head><style>
	html, body { margin: 0; }
	.page { position: relative; height: 100vh; background: rgb(19, 17, 28); }
	.inset { position: absolute; inset: 0; display: flex; flex-direction: column; }
	.grow { flex: 1; min-height: 0; display: flex; flex-direction: column; }
	.relative { position: relative; flex: 1; min-height: 0; }
	.cover { position: absolute; inset: 0; overflow: hidden; }
	.grid-cover { position: absolute; inset: 0; display: grid; }
	.stack { position: relative; z-index: 0; display: grid; }
	.nested { position: relative; height: 100%; overflow-y: auto; display: block; }
	.wrapper { position: relative; display: grid; justify-items: end; inset: 0; transform: translateX(-1px); }
	.pane { z-index: 30; width: 300px; }
	.painter { display: grid; width: 100%; background: rgb(24, 22, 34); }
	.content { height: 400px; }
	</style></head><body>
	<div class="page"><div class="inset"><div class="grow"><div class="grow"><div class="relative">
	<div class="cover"><div class="grid-cover"><div class="stack"><div class="nested"><div class="wrapper">
	<div class="pane"><div class="painter" id="painter"><div class="scroller"><div class="content" id="content"></div></div></div></div>
	</div></div></div></div></div>
	</div></div></div></div></div>
	</body></html>
	"""

	/// A static grid item raised with a z-index sits over other content: the first box that
	/// paints inside it blurs what's behind it, and the page under the stack doesn't.
	@MainActor
	@Test
	internal func aGridItemRaisedByAZIndexBlursWhatIsBehind() async throws {
		let style = BoostStyles.Page(blur: 20)
		let page = try await WebPage(html: Self.railwayPanelPage, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return document.querySelector('.page').hasAttribute('\(TransparentPageStyles.attribute)');")
		let filters: [String] = try await page.run("""
		globalThis.__arxTransparentPages.run();
		const filter = (selector) => {
			const style = getComputedStyle(document.querySelector(selector));
			return style.backdropFilter || style.webkitBackdropFilter || 'none';
		};
		return ['#painter', '.page', '.pane', '#content'].map(filter);
		""")
		#expect(filters == ["blur(20px)", "none", "none", "none"])
	}

	/// A z-index alone doesn't raise a static box that isn't a grid or flex item.
	@MainActor
	@Test
	internal func aZIndexOutsideAGridOrFlexDoesNotRaiseAStaticBox() async throws {
		let style = BoostStyles.Page(blur: 20)
		let html = """
		<html><head><style>
		html, body { margin: 0; background: rgb(19, 17, 28); }
		.pane { z-index: 30; }
		.painter { background: rgb(24, 22, 34); height: 40px; }
		</style></head><body><div><div class="pane"><div class="painter" id="painter"></div></div></div></body></html>
		"""
		let page = try await WebPage(html: html, before: [BoostStyles.documentStartScript(boosts: [:], page: style)])
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let filter: String = try await page.run("""
		globalThis.__arxTransparentPages.run();
		const style = getComputedStyle(document.getElementById('painter'));
		return style.backdropFilter || style.webkitBackdropFilter || 'none';
		""")
		#expect(filter == "none")
	}

	/// GitHub's language dots and language bar, as its public pages draw them (round 7): an empty
	/// 12-pixel round span with an inline color beside the name, and an 8-pixel track of colored
	/// segments.
	private static let languagesPage = """
	<!doctype html>
	<html><head><style>
	body { margin: 0; background: #fff; }
	.repo-language-color { border: 1px solid rgba(31, 35, 40, 0.15); border-radius: 50%; width: 12px; height: 12px; display: inline-block; position: relative; top: 1px; }
	.Progress { background-color: rgb(232, 235, 239); border-radius: 6px; height: 8px; display: flex; overflow: hidden; }
	.Progress-item { outline: 2px solid transparent; }
	.Progress-item + .Progress-item { margin-left: 2px; }
	.card { width: 300px; padding: 16px; background: rgb(246, 248, 250); }
	.label { padding: 0 7px; border-radius: 2em; background: rgb(221, 244, 255); }
	</style></head><body>
	<div class="card" id="card">
	<span class="repo-language-color" id="dot" style="background-color: #F05138"></span><span>Swift</span>
	<span class="label" id="label">Public archive with a long label</span>
	<span class="Progress" id="track"><span class="Progress-item" id="segment" style="background-color: #F05138 !important; width: 74.2%;"></span><span class="Progress-item" style="background-color: #555555 !important; width: 25.8%;"></span></span>
	</div>
	</body></html>
	"""

	/// Small solid shapes keep their own colors (round 7): GitHub's language dot, its language bar
	/// and the bar's segments. The card around them and a wide label still fade.
	@MainActor
	@Test
	internal func smallSolidShapesKeepTheirOwnColors() async throws {
		let page = try await WebPage(html: Self.languagesPage)
		try await page.waitFor("return document.getElementById('card').hasAttribute('\(TransparentPageStyles.attribute)');")
		let backgrounds: [String] = try await page.run("""
		return ['#dot', '#track', '#segment', '#card', '#label']
			.map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == [
			"rgb(240, 81, 56)",
			"rgb(232, 235, 239)",
			"rgb(240, 81, 56)",
			"rgba(246, 248, 250, 0.25)",
			"rgba(221, 244, 255, 0.25)",
		])
	}

	/// A second look reads the site's own colors, not the faint ones: nothing gets fainter twice.
	@MainActor
	@Test
	internal func lookingAgainScalesOnce() async throws {
		let page = try await WebPage(html: Self.page)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let background: String = try await page.run("""
		globalThis.__arxTransparentPages.run();
		globalThis.__arxTransparentPages.run();
		return getComputedStyle(document.querySelector('.card')).backgroundColor;
		""")
		#expect(background == "rgba(0, 0, 0, 0.125)")
	}

	/// An element the page adds later is scaled on the next look.
	@MainActor
	@Test
	internal func contentAddedLaterIsScaled() async throws {
		let page = try await WebPage(html: Self.page)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let _: Bool = try await page.run("""
		const added = document.createElement('div');
		added.id = 'added';
		added.style.background = 'rgb(200, 0, 0)';
		document.body.append(added);
		return true;
		""")
		try await page.waitFor("return getComputedStyle(document.getElementById('added')).backgroundColor === 'rgba(200, 0, 0, 0.25)';")
	}

	/// The document-start script runs anywhere without throwing: outside a page it does nothing.
	@Test
	internal func theDocumentStartScriptIsValid() throws {
		let context = try #require(JSContext())
		context.evaluateScript(TransparentPageStyles.documentStartScript)
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
	}

	// MARK: - Helpers

	private var core: JSValue { context.objectForKeyedSubscript("__core") }

	private static func color(_ values: [Double]) -> [String: Double] {
		["r": values[0], "g": values[1], "b": values[2], "a": values[3]]
	}

	private func color(_ text: String) -> [Double]? {
		guard let object = core.objectForKeyedSubscript("parseColor").call(withArguments: [text])?.toObject() as? [String: Any]
		else { return nil }

		return ["r", "g", "b", "a"].compactMap { (object[$0] as? NSNumber)?.doubleValue }
	}

	private func factor(
		tag: String,
		role: String = "",
		isRoot: Bool = false,
		position: String = "static",
		_ more: [String: Any] = [:]
	) -> Double? {
		let descriptor: [String: Any] = ["tag": tag, "role": role, "isRoot": isRoot, "position": position]
			.merging(more) { _, new in new }
		return core.objectForKeyedSubscript("factor").call(withArguments: [descriptor])?.toDouble()
	}

	private func factorValue(_ text: String) -> Double? {
		guard let result = core.objectForKeyedSubscript("factorValue").call(withArguments: [text]), !result.isNull
		else { return nil }

		return result.toDouble()
	}

	private func scaled(
		_ values: [Double]?,
		by factor: Double
	) -> String? {
		let value: Any = values.map { Self.color($0) as Any } ?? NSNull()
		guard let result = core.objectForKeyedSubscript("scaled").call(withArguments: [value, factor]), !result.isNull
		else { return nil }

		return result.toString()
	}

	/// A page at `https://www.example.com/` loaded offscreen, with the document-start script in
	/// the client world.
	@MainActor
	private final class WebPage {
		let view: WKWebView
		let window: NSWindow

		init(
			html: String,
			before scripts: [String] = []
		) async throws {
			let configuration = WKWebViewConfiguration()
			configuration.websiteDataStore = .nonPersistent()
			for script in scripts {
				configuration.userContentController.addUserScript(WKUserScript(
					source: script,
					injectionTime: .atDocumentStart,
					forMainFrameOnly: false,
					in: .defaultClient
				))
			}
			configuration.userContentController.addUserScript(WKUserScript(
				source: TransparentPageStyles.documentStartScript,
				injectionTime: .atDocumentStart,
				forMainFrameOnly: true,
				in: .defaultClient
			))
			view = WKWebView(frame: .init(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
			window = NSWindow(
				contentRect: .init(x: -10_000, y: -10_000, width: 640, height: 480),
				styleMask: [.borderless],
				backing: .buffered,
				defer: false
			)
			window.isReleasedWhenClosed = false
			window.contentView = view
			view.loadHTMLString(html, baseURL: URL(string: "https://www.example.com/"))
			for _ in 0 ..< 100 where view.isLoading {
				try await Task.sleep(for: .milliseconds(50))
			}
		}

		func run<Value: Decodable>(_ script: String) async throws -> Value {
			let wrapped = "const value = await (async () => {\n\(script)\n})();\nreturn JSON.stringify(value);"
			let result = try await view.callAsyncJavaScript(wrapped, contentWorld: .defaultClient)
			let json = try #require(result as? String)
			return try JSONDecoder().decode(Value.self, from: Data(json.utf8))
		}

		func waitFor(_ script: String) async throws {
			for _ in 0 ..< 60 {
				let done: Bool = try await run(script)
				if done { return }
				try await Task.sleep(for: .milliseconds(50))
			}
			Issue.record("never: \(script)")
		}
	}
}
