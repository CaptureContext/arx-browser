import ElementPicker
import Foundation
import WebKit

// MARK: - Boosts (DEV-1555)

/// The profile's Boosts on a WebKit page: a user script that adopts their sheet into each
/// document as it starts, in every frame, in the page's `arx-scripts` world, and the same sheet
/// put into the document the page shows now when they change. The transparent pages script reads
/// the factors it sets, and the mode and blur the sheet sets for the sites a page look keeps
/// opaque and for every site while the blur is on (DEV-1505 round 3).
extension WebKitPage {
	/// The profile's Boosts by site: each later document of the page applies them as it starts.
	/// The document it shows now takes them from ``applyBoosts(_:)``.
	internal func setBoosts(
		_ boosts: [String: Boost],
		page style: BoostStyles.Page = .none
	) {
		let controller = webView.configuration.userContentController
		let previous = boostsScript
		let source = boosts.isEmpty && style == .none ? nil : BoostStyles.documentStartScript(boosts: boosts, page: style)
		guard source != previous?.source else { return }

		let script = source.map { source in WKUserScript(
			source: source,
			injectionTime: .atDocumentStart,
			forMainFrameOnly: false,
			in: Self.scriptWorld
		) }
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
	internal func applyBoosts(
		_ boosts: [String: Boost],
		page style: BoostStyles.Page = .none
	) async {
		_ = try? await evaluate(
			BoostStyles.updateScript(boosts: boosts, page: style) + "\ntry { globalThis.__arxTransparentPages?.run(); } catch (error) {}",
			in: Self.scriptWorld,
			maximumBytes: 64,
			timeout: .seconds(2)
		)
	}
}
