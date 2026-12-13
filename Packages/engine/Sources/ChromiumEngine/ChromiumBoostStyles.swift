import ElementPicker
import Foundation

extension ChromiumRuntime {
	/// Applies a profile's Boosts (DEV-1555), with the sites kept opaque and the blur (DEV-1505
	/// round 3), to `page`'s current document and its same-origin
	/// frames now, after they changed; each later document takes them from the page's
	/// document-start script. Asked again while another of the app's scripts holds the page.
	/// False when it couldn't.
	@discardableResult
	public func applyBoosts(
		_ boosts: [String: Boost],
		page style: BoostStyles.Page = .none,
		on page: ChromiumPage
	) async -> Bool {
		guard supportsTranslationScripts, page.navigation.url.flatMap(ElementPicker.site(of:)) != nil
		else { return false }

		let source = BoostStyles.updateScript(boosts: boosts, page: style)
		for _ in 0 ..< 20 {
			do {
				_ = try await evaluateTranslationScript(page, source: source, maximumBytes: 64, timeoutMilliseconds: 2_000)
				return true
			} catch ChromiumDeveloperFailure.busy {
				try? await Task.sleep(for: .milliseconds(50))
			} catch {
				return false
			}
		}
		return false
	}
}
