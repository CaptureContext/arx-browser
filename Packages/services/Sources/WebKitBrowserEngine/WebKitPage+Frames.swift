import Foundation
import WebKit

// MARK: - Child frames for agents (DEV-1375)

/// The child frames of a WebKit page, so agents read and act in them as in a Chromium page's:
/// WebKit has no public list of a page's frames, so each frame tells Arx's world it exists as its
/// document starts, and Arx keeps the `WKFrameInfo` that message carries to run scripts there.
extension WebKitPage {
	internal static let frameHandlerName: String = "arxFrame"

	/// The frames that told Arx's world they exist, newest last; a navigated or removed one fails
	/// its next script and is dropped then.
	internal static let maximumKnownFrames: Int = 64

	internal static let frameScript = WKUserScript(
		source: """
		(() => {
			if (window === window.top) return;
			window.webkit?.messageHandlers?.\(frameHandlerName)?.postMessage('frame');
		})();
		""",
		injectionTime: .atDocumentStart,
		forMainFrameOnly: false,
		in: WebKitPage.scriptWorld
	)

	internal func watchFrames() {
		let controller = webView.configuration.userContentController
		controller.addUserScript(Self.frameScript)
		controller.add(WebKitFrameMessages(self), contentWorld: Self.scriptWorld, name: Self.frameHandlerName)
	}

	internal func stopWatchingFrames() {
		webView.configuration.userContentController.removeScriptMessageHandler(
			forName: Self.frameHandlerName,
			contentWorld: Self.scriptWorld
		)
		knownFrames = []
		automationFrames = [:]
	}

	internal func frameStarted(_ frame: WKFrameInfo) {
		guard !frame.isMainFrame else { return }

		knownFrames.append(frame)
		if knownFrames.count > Self.maximumKnownFrames {
			knownFrames.removeFirst(knownFrames.count - Self.maximumKnownFrames)
		}
	}

	/// The child frames alive now, each with the ID agents know it by and its place in the frame
	/// tree: the indexes of `window.frames` from the top, joined with dots. Remembers each frame
	/// by its ID for the actions that follow a read.
	internal func childFrames() async -> [(id: String, path: String)] {
		var alive: [WKFrameInfo] = []
		var found: [(id: String, path: String)] = []
		var frames: [String: WKFrameInfo] = [:]
		for frame in knownFrames {
			struct Reply: Decodable {
				var id: String
				var path: String
			}
			guard
				case let .value(text)? = try? await evaluate(
					WebKitPageAutomationScript.script(#"{"action":"frame"}"#),
					in: Self.scriptWorld,
					maximumBytes: 1_024,
					timeout: .seconds(1),
					frame: frame
				),
				let reply = try? JSONDecoder().decode(Reply.self, from: Data(text.utf8)),
				!reply.path.isEmpty,
				frames[reply.id] == nil
			else { continue }

			alive.append(frame)
			found.append((reply.id, reply.path))
			frames[reply.id] = frame
		}
		knownFrames = alive
		automationFrames = frames
		return found
	}
}

/// The frame script's messages, held weakly so the page's controller doesn't keep the page alive.
private final class WebKitFrameMessages: NSObject, WKScriptMessageHandler {
	private weak var page: WebKitPage?

	internal init(_ page: WebKitPage) {
		self.page = page
	}

	internal func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		MainActor.assumeIsolated {
			page?.frameStarted(message.frameInfo)
		}
	}
}
