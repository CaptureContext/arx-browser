import Foundation
import Testing

@testable import WebKitBrowserEngine

internal struct WebKitCookieSyncTests {
	private func cookie(
		domain: String,
		expires: Date? = Date.now.addingTimeInterval(86_400),
		sameSite: HTTPCookieStringPolicy? = nil
	) throws -> HTTPCookie {
		var properties: [HTTPCookiePropertyKey: Any] = [.domain: domain, .path: "/", .name: "n", .value: "v"]
		if let expires { properties[.expires] = expires }
		if let sameSite { properties[.sameSitePolicy] = sameSite.rawValue }
		return try #require(HTTPCookie(properties: properties))
	}

	@Test
	internal func aDomainCookieGoesToTheDomainAndItsSubdomains() throws {
		let domain = try cookie(domain: ".example.com")
		#expect(WebKitCookieSync.matches(domain, host: "example.com"))
		#expect(WebKitCookieSync.matches(domain, host: "www.example.com"))
		#expect(WebKitCookieSync.matches(domain, host: "WWW.Example.com"))
		#expect(!WebKitCookieSync.matches(domain, host: "badexample.com"))
		#expect(!WebKitCookieSync.matches(domain, host: "other.com"))
	}

	@Test
	internal func aHostOnlyCookieGoesToItsHostAlone() throws {
		let host = try cookie(domain: "www.example.com")
		#expect(WebKitCookieSync.matches(host, host: "www.example.com"))
		#expect(!WebKitCookieSync.matches(host, host: "example.com"))
		#expect(!WebKitCookieSync.matches(host, host: "a.www.example.com"))
	}

	@Test
	internal func onlyUnexpiredPersistentCookiesAreImported() throws {
		// HTTPCookie keeps at most 400 days from the real clock, so the dates follow it.
		let now = Date.now
		#expect(WebKitCookieSync.importable(try cookie(domain: ".example.com", expires: nil), now: now) == nil)
		#expect(
			WebKitCookieSync.importable(try cookie(domain: ".example.com", expires: now.addingTimeInterval(-1)), now: now) == nil
		)

		let imported = try #require(WebKitCookieSync.importable(try cookie(domain: ".example.com", sameSite: .sameSiteLax), now: now))
		#expect(imported.domain == ".example.com")
		#expect(imported.name == "n")
		#expect(imported.path == "/")
		#expect(imported.expires > now)
		#expect(imported.sameSite == 1)
		#expect(imported.sourcePort == -1)
		#expect(imported.topFrameSiteKey.isEmpty)
	}
}
