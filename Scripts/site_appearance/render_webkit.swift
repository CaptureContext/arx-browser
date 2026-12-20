// Renders the site appearance fixtures in a WKWebView that is never in a window, and writes each
// page's picture with the points its fixture marks (DEV-1562). `compare.py` builds and runs it.
//
//   render_webkit <mode> <out folder> [--script <file>] <fixture.html>...
//
// Modes: `light` and `dark` set only the view's appearance; `adaptive` is dark with WebKit's
// Adaptive Dark Mode, the one Safari 27.3 uses, turned on through `WKPreferences`'
// `_setAXCustomColorModeEnabled:`; `script` is dark with `--script` run in an isolated world as
// each document starts, which is how Arx darkens a WebKit page.
import AppKit
import WebKit

@MainActor
final class Loader: NSObject, WKNavigationDelegate {
	var finished: (() -> Void)?

	func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		finished?()
		finished = nil
	}

	func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
		finished?()
		finished = nil
	}
}

@MainActor
func render(mode: String, out: URL, script: String?, fixtures: [URL]) async {
	for fixture in fixtures {
		let configuration = WKWebViewConfiguration()
		if mode == "adaptive" {
			let selector = NSSelectorFromString("_setAXCustomColorModeEnabled:")
			guard configuration.preferences.responds(to: selector) else {
				FileHandle.standardError.write(Data("This WebKit has no Adaptive Dark Mode preference\n".utf8))
				exit(2)
			}
			typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
			unsafeBitCast(configuration.preferences.method(for: selector), to: Setter.self)(configuration.preferences, selector, true)
		}
		if mode == "script", let script {
			configuration.userContentController.addUserScript(
				WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .world(name: "arx-scripts"))
			)
		}
		let view = WKWebView(frame: .init(x: 0, y: 0, width: 948, height: 900), configuration: configuration)
		view.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
		let loader = Loader()
		view.navigationDelegate = loader
		await withCheckedContinuation { continuation in
			loader.finished = { continuation.resume() }
			view.loadFileURL(fixture, allowingReadAccessTo: fixture.deletingLastPathComponent())
		}

		// Late themes and Adaptive Dark Mode's own look at the page have happened by now.
		try? await Task.sleep(for: .milliseconds(2_000))
		let name = fixture.deletingPathExtension().lastPathComponent
		let points = (try? await view.evaluateJavaScript("JSON.stringify(window.__samplePoints())")) as? String ?? "{}"
		let state = (try? await view.evaluateJavaScript(
			"JSON.stringify({ground: getComputedStyle(document.body).backgroundColor, text: getComputedStyle(document.body).color, prefersDark: matchMedia('(prefers-color-scheme: dark)').matches})"
		)) as? String ?? "{}"
		guard
			let image = try? await view.takeSnapshot(configuration: nil),
			let tiff = image.tiffRepresentation,
			let bitmap = NSBitmapImageRep(data: tiff),
			let png = bitmap.representation(using: .png, properties: [:])
		else { continue }

		try? png.write(to: out.appendingPathComponent("\(name).png"))
		let scale = Double(bitmap.pixelsWide) / Double(view.bounds.width)
		let report: [String: Any] = [
			"points": (try? JSONSerialization.jsonObject(with: Data(points.utf8))) ?? [:],
			"scale": scale,
			"page": (try? JSONSerialization.jsonObject(with: Data(state.utf8))) ?? [:],
		]
		let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
		try? data?.write(to: out.appendingPathComponent("\(name).json"))
	}
	exit(0)
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 else {
	FileHandle.standardError.write(Data("usage: render_webkit <light|dark|adaptive|script> <out> [--script <file>] <fixture>...\n".utf8))
	exit(64)
}
let mode = arguments.removeFirst()
let out = URL(fileURLWithPath: arguments.removeFirst())
var script: String?
if arguments.first == "--script" {
	arguments.removeFirst()
	script = try? String(contentsOfFile: arguments.removeFirst(), encoding: .utf8)
}
let fixtures = arguments.map { URL(fileURLWithPath: $0) }

// Never in the Dock, never active, and no window is ever made.
NSApplication.shared.setActivationPolicy(.prohibited)
Task { @MainActor in await render(mode: mode, out: out, script: script, fixtures: fixtures) }
NSApplication.shared.run()
