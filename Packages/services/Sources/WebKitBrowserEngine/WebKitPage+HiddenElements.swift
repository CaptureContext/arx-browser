import AppKit
import BrowserEngineClient
import ElementPicker
import Foundation
import WebKit

// MARK: - Hide Element (DEV-1019)

/// Arx's own element picker on a WebKit page, the same picker Chromium pages run, in the page's
/// `arx-scripts` world; and the profile's hidden elements, a user script that adopts their sheet
/// into each document as it starts, in every frame.
extension WebKitPage: ElementPickerPage {
	public var elementPickerView: NSView { webView }
	public var elementPickerURL: URL? { webView.url }

	public func evaluateElementPickerScript(
		_ source: String,
		maximumBytes: Int
	) async throws -> ElementPickerReply {
		do {
			switch try await evaluate(source, in: Self.scriptWorld, maximumBytes: maximumBytes, timeout: .seconds(2)) {
			case let .value(text): return .json(text)
			default: return .other
			}
		} catch BrowserDeveloperFailure.timedOut {
			return .timedOut
		}
	}

	/// Whether the picker may run here: an ordinary http(s) page, never a private one.
	public var canPickElements: Bool {
		!isPrivate && webView.url.flatMap(ElementPicker.site(of:)) != nil
	}

	/// The profile's hidden elements by site: each later document of the page hides them as it
	/// starts. The document it shows now takes them from ``applyHiddenElements(_:)``.
	internal func setHiddenElements(_ sites: [String: [String]]) {
		let controller = webView.configuration.userContentController
		let previous = hiddenElementsScript
		let script = sites.isEmpty ? nil : WKUserScript(
			source: HiddenElementStyles.documentStartScript(sites: sites),
			injectionTime: .atDocumentStart,
			forMainFrameOnly: false,
			in: Self.scriptWorld
		)
		hiddenElementsScript = script
		guard previous != nil || script != nil else { return }

		// WebKit can't take one script out: the others go back as they were.
		if let previous {
			let others = controller.userScripts.filter { $0 !== previous }
			controller.removeAllUserScripts()
			for other in others { controller.addUserScript(other) }
		}
		if let script { controller.addUserScript(script) }
	}

	/// Applies `sites` to the document the page shows now and its same-origin frames.
	internal func applyHiddenElements(_ sites: [String: [String]]) async {
		_ = try? await evaluate(
			HiddenElementStyles.updateScript(sites: sites),
			in: Self.scriptWorld,
			maximumBytes: 64,
			timeout: .seconds(2)
		)
	}
}

#if DEBUG
extension WebKitPage {
	/// Picks the first element `selector` finds through the open picker's own testing hook, in the
	/// picker's world: the same pick a click makes. For the app smoke, which can't move a pointer
	/// it trusts. The picker's state after it, or nil when there's no picker or no element.
	public func pickElementForTesting(_ selector: String) async -> String? {
		guard
			let data = try? JSONSerialization.data(withJSONObject: [selector]),
			case let literal = String(decoding: data, as: UTF8.self).dropFirst().dropLast(),
			case let .value(json)? = try? await evaluate(
				"""
				const picker = globalThis.__arxElementPicker;
				const target = document.querySelector(\(literal));
				return picker && target ? picker.pickForTesting(target).state : null;
				""",
				in: Self.scriptWorld,
				maximumBytes: 1_024,
				timeout: .seconds(2)
			)
		else { return nil }

		return try? JSONDecoder().decode(String?.self, from: Data(json.utf8))
	}
}
#endif
