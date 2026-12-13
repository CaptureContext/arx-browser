import ElementPicker
import Foundation
import WebKit

// MARK: - Boosts (DEV-1555)

/// The profile's Boosts on a WebKit page: a user script that adopts their sheet into each
/// document as it starts, in every frame, in the page's `arx-scripts` world, and the same sheet
/// put into the document the page shows now when they change. The transparent pages script reads
/// the factors it sets.
extension WebKitPage {
	/// The profile's Boosts by site: each later document of the page applies them as it starts.
	/// The document it shows now takes them from ``applyBoosts(_:)``.
	internal func setBoosts(_ boosts: [String: Boost]) {
		let controller = webView.configuration.userContentController
		let previous = boostsScript
		let script = boosts.isEmpty ? nil : WKUserScript(
			source: BoostStyles.documentStartScript(boosts: boosts),
			injectionTime: .atDocumentStart,
			forMainFrameOnly: false,
			in: Self.scriptWorld
		)
		boostsScript = script
		guard previous != nil || script != nil else { return }

		// WebKit can't take one script out: the others go back as they were.
		if let previous {
			let others = controller.userScripts.filter { $0 !== previous }
			controller.removeAllUserScripts()
			for other in others { controller.addUserScript(other) }
		}
		if let script { controller.addUserScript(script) }
	}

	/// Applies `boosts` to the document the page shows now and its same-origin frames, and has the
	/// transparent pages script look again.
	internal func applyBoosts(_ boosts: [String: Boost]) async {
		_ = try? await evaluate(
			BoostStyles.updateScript(boosts: boosts) + "\ntry { globalThis.__arxTransparentPages?.run(); } catch (error) {}",
			in: Self.scriptWorld,
			maximumBytes: 64,
			timeout: .seconds(2)
		)
	}
}
