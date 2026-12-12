import BrowserEngineClient
import Foundation

/// The engine switch's cookies back to Chromium (`ARX_ENGINE_HOT_SWAP`): a sign-in or a choice
/// made in a WebKit page reaches the tab's Chromium page when it swaps back. Chromium's store
/// takes them through the credential import (ABI46, DEV-830), which keeps a cookie it already
/// has, so it's for ordinary profiles only: a private window's WebKit cookies stay in its own
/// store.
internal enum WebKitCookieSync {
	/// Whether the cookie goes with a request to `host`: a domain cookie (`.example.com`) for the
	/// domain and its subdomains, a host-only one for its own host.
	internal static func matches(
		_ cookie: HTTPCookie,
		host: String
	) -> Bool {
		let host = host.lowercased()
		let domain = cookie.domain.lowercased()
		guard domain.hasPrefix(".") else { return host == domain }

		let bare = String(domain.dropFirst())
		return host == bare || host.hasSuffix(domain)
	}

	/// The cookie as Chromium's import takes it, or nil for one it can't keep: a session cookie,
	/// which the import would have to make persistent, or one that has already expired.
	internal static func importable(
		_ cookie: HTTPCookie,
		now: Date
	) -> BrowserImportedCookie? {
		guard let expires = cookie.expiresDate, expires > now else { return nil }

		let sameSite: Int = switch cookie.sameSitePolicy {
		case .sameSiteLax?: 1
		case .sameSiteStrict?: 2
		default: -1
		}
		return .init(
			domain: cookie.domain,
			name: cookie.name,
			value: cookie.value,
			path: cookie.path.isEmpty ? "/" : cookie.path,
			created: now,
			expires: expires,
			lastAccessed: now,
			isSecure: cookie.isSecure,
			isHTTPOnly: cookie.isHTTPOnly,
			sameSite: sameSite,
			priority: 1,
			sourceScheme: 0,
			sourcePort: -1,
			topFrameSiteKey: "",
			hasCrossSiteAncestor: false
		)
	}
}
