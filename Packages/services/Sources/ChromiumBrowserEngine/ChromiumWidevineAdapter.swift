import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import Foundation

extension ChromiumBrowserEngine {
	/// DEV-1519. Widevine's consent and each profile's sites, for an engine built with Helium 0.23's
	/// Widevine. Without it, every call answers false.
	public var widevine: BrowserWidevineClient {
		.init(
			isAvailable: { [self] in runtime.supportsWidevine },
			setEnabled: { [self] enabled in await runtime.setWidevineEnabled(enabled) },
			setSite: { [self] profile, url, setting in
				runtime.setWidevineSite(
					Self.setting(setting),
					origin: url,
					profile: profile.chromiumProfile(legacy: legacyProfileID)
				)
			},
			clearSites: { [self] profile in
				runtime.clearWidevineSites(profile: profile.chromiumProfile(legacy: legacyProfileID))
			}
		)
	}

	internal static func setting(_ setting: BrowserWidevineSiteSetting) -> ChromiumWidevineSiteSetting {
		switch setting {
		case .default: .default
		case .allow: .allow
		case .block: .block
		}
	}
}
