import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import JavaScriptCore
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-1468: a read says when the page offers a "Sign in with" button for a provider the profile
/// is already signed in to, with the next step, and only then.
@Suite
internal struct AutomationPageSignInsTests {
	@Test
	internal func theAnswerHasTheHintOnlyWhenAProviderIsSignedIn() throws {
		var result = AutomationInspectionTests.result()
		result.signsInWith = [.google]
		let fields = try Self.fields(of: result)
		let hint = try #require(fields["signsInWith"].flatMap { if case let .string(text) = $0 { text } else { nil } })
		#expect(hint.hasPrefix("Google, and this profile is signed in to it: click Continue with Google"))
		#expect(hint.contains("that is signing in, not a handoff"))
		#expect(hint.contains("Google's pop-up in a Little Arx window"))

		for providers: [AutomationSignInProvider]? in [nil, []] {
			result.signsInWith = providers
			#expect(try Self.fields(of: result)["signsInWith"] == nil)
		}
	}

	@Test
	internal func theHintNamesEveryProviderAndNoAccount() throws {
		let one = try #require(AutomationPageSignIns.hint(for: [.github]))
		#expect(one.hasPrefix("GitHub, and this profile is signed in to it: click Continue with GitHub"))
		#expect(one.contains("the provider's pop-up in a Little Arx window, or its page in this tab"))
		#expect(one.contains("browser_sign_in only if it then wants a password"))

		let two = try #require(AutomationPageSignIns.hint(for: [.google, .apple]))
		#expect(two.hasPrefix("Google and Apple, and this profile is signed in to them: click Continue with Google"))
		#expect(!two.contains("@"))

		let all = try #require(AutomationPageSignIns.hint(for: AutomationSignInProvider.allCases))
		#expect(all.hasPrefix("Google, Apple, Microsoft and GitHub, and this profile"))

		#expect(AutomationPageSignIns.hint(for: []) == nil)
	}

	@Test
	internal func signedInProvidersSurviveTheAppsIPC() throws {
		var result = AutomationInspectionTests.result()
		result.signsInWith = [.microsoft]
		let decoded = try JSONDecoder().decode(AutomationInspectionResult.self, from: JSONEncoder().encode(result))
		expectNoDifference(decoded, result)

		result.signsInWith = nil
		let older = try JSONDecoder().decode(AutomationInspectionResult.self, from: JSONEncoder().encode(result))
		expectNoDifference(older.signsInWith, nil)
	}

	@Test
	internal func theScriptsAnswerParsesKnownProvidersInOrder() {
		expectNoDifference(AutomationPageSignIns.parse(#"["github","google","facebook"]"#), [.google, .github])
		expectNoDifference(AutomationPageSignIns.parse("[]"), [])
		expectNoDifference(AutomationPageSignIns.parse(#"{"google":true}"#), nil)
	}

	@Test
	internal func everyProviderHasSecureAndImportedSessionCookies() {
		for provider in AutomationSignInProvider.allCases {
			let cookies = AutomationPageSignIns.sessionCookies(for: provider)
			#expect(!cookies.isEmpty)
			#expect(Set(cookies).count == cookies.count)
			#expect(cookies.allSatisfy { $0.path == "/" })
			let secure = cookies.filter { $0.sourceScheme == 2 && $0.sourcePort == 443 }
			let unset = cookies.filter { $0.sourceScheme == 0 && $0.sourcePort == -1 }
			#expect(secure.count == unset.count)
			#expect(secure.count + unset.count == cookies.count)
		}
		#expect(AutomationPageSignIns.sessionCookies(for: .google).contains {
			$0.domain == ".google.com" && $0.name == "SID"
		})
		#expect(AutomationPageSignIns.sessionCookies(for: .github).contains {
			$0.domain == "github.com" && $0.name == "user_session"
		})
		// A `__Host-` cookie is host-only: never a domain cookie.
		for provider in AutomationSignInProvider.allCases {
			for cookie in AutomationPageSignIns.sessionCookies(for: provider) where cookie.name.hasPrefix("__Host-") {
				#expect(!cookie.domain.hasPrefix("."))
			}
		}
	}

	// MARK: - The script's patterns

	@Test(arguments: [
		("Continue with Google", "google"),
		("Sign in with Apple", "apple"),
		("Sign up using your Microsoft account", "microsoft"),
		("Log in with GitHub", "github"),
		("Login via Google", "google"),
		("SIGN IN WITH GOOGLE", "google"),
		("Continue  with  Google", "google"),
	])
	internal func buttonLabelsNameTheirProvider(label: String, provider: String) throws {
		#expect(try Self.match("phrase", label, group: 6)?.lowercased() == provider)
	}

	@Test(arguments: [
		"Google",
		"Search with Google",
		"Learn more about GitHub",
		"Sign in",
		"Continue with email",
		"Apple Music",
	])
	internal func otherLabelsNameNone(label: String) throws {
		#expect(try Self.match("phrase", label, group: 6) == nil)
	}

	@Test(arguments: [
		"https://accounts.google.com/o/oauth2/v2/auth?client_id=1",
		"https://accounts.google.com/signin/oauth?client_id=1",
		"https://appleid.apple.com/auth/authorize?client_id=1",
		"https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
		"https://login.live.com/oauth20_authorize.srf",
		"https://github.com/login/oauth/authorize?client_id=1",
	])
	internal func providersOAuthAddressesMatch(address: String) throws {
		#expect(try Self.match("address", address) != nil)
	}

	@Test(arguments: [
		"https://github.com/capturecontext/arx-browser",
		"https://www.google.com/search?q=oauth2",
		"https://accounts.google.com/ServiceLogin",
	])
	internal func otherAddressesDont(address: String) throws {
		#expect(try Self.match("address", address) == nil)
	}

	@Test(arguments: [
		("/auth/google", "google"),
		("/oauth/github/start", "github"),
		("/users/auth/microsoft_office365", "microsoft"),
		("/login/apple?next=/", "apple"),
	])
	internal func sitesOwnSignInRoutesMatch(path: String, provider: String) throws {
		#expect(try Self.match("route", path, group: 2)?.lowercased() == provider)
	}

	@Test(arguments: ["/blog/google-io", "/integrations/github", "/auth/googlebot"])
	internal func otherRoutesDont(path: String) throws {
		#expect(try Self.match("route", path) == nil)
	}

	/// Evaluates one of the script's regular expression constants in JavaScriptCore, as the page
	/// would, and answers the whole match or one group.
	private static func match(_ constant: String, _ text: String, group: Int = 0) throws -> String? {
		let line = try #require(
			AutomationPageSignIns.script
				.split(separator: "\n")
				.first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("const \(constant) = /") }
		)
		let context = try #require(JSContext())
		context.evaluateScript(String(line))
		context.setObject(text, forKeyedSubscript: "text" as NSString)
		let value = context.evaluateScript("(text.match(\(constant)) || [])[\(group)] ?? null")
		#expect(context.exception == nil)
		guard let value, !value.isNull, !value.isUndefined else { return nil }
		return value.toString()
	}

	private static func fields(of result: AutomationInspectionResult) throws -> [String: Value] {
		let structured = try #require(try BrowserMCPServer.toolResult(.inspection(result)).structuredContent)
		guard case let .object(envelope) = structured, case let .object(fields) = envelope["result"] else {
			Issue.record("An inspection answer is an object with a result")
			return [:]
		}
		return fields
	}
}
