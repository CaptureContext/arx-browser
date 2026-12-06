import BrowserCore
import Foundation

// MARK: - "Sign in with" buttons a signed-in profile can use (DEV-1468)

/// Finds the "Continue with Google" (Apple, Microsoft, GitHub) buttons a page shows now, so an
/// agent's read can say that the tab's profile is already signed in to that provider and the
/// button signs in, instead of handing the sign-in to the person.
///
/// The app's own fixed script, run in Chromium's translation world as ``AutomationPageNeeds``'s
/// is. It reads what buttons and links say, their addresses and Google's and Apple's button
/// frames, never a field's value. Whether the profile is signed in comes from the presence of the
/// provider's session cookies (``sessionCookies(for:)``), never their values or an account name.
public enum AutomationPageSignIns {
	/// The longest answer the script gives.
	public static let maximumBytes: Int = 256

	public static let timeoutMilliseconds: Int = 500

	public static let script: String = #"""
	const shown = (element) => {
		const box = element.getBoundingClientRect();
		if (box.width < 1 || box.height < 1) return false;
		for (let current = element; current && current.nodeType === 1; current = current.parentElement) {
			const style = getComputedStyle(current);
			if (style.display === 'none' || style.visibility === 'hidden' || Number(style.opacity) === 0) return false;
		}
		return true;
	};
	const documents = [document];
	for (const frame of document.querySelectorAll('iframe')) {
		try { if (frame.contentDocument && shown(frame)) documents.push(frame.contentDocument); } catch (error) {}
	}
	const providers = ['google', 'apple', 'microsoft', 'github'];
	const phrase = /\b(continue|sign[\s-]?(in|up|on)|log[\s-]?(in|on)|login|signin|signup|register|join|connect)\b[^.!?]{0,16}?\b(with|using|via|through)\s+(your\s+)?(google|apple|microsoft|github)\b/i;
	const address = /^https:\/\/(accounts\.google\.com\/(o\/oauth2|signin\/oauth|gsi\/)|appleid\.apple\.com\/auth\/authorize|login\.microsoftonline\.com\/[^?#]*oauth2|login\.live\.com\/oauth20|github\.com\/login\/oauth)/i;
	const route = /\/(auth|oauth2?|login|signin|sign-in|sso|connect|social)[\/_-](google|apple|microsoft|github)([\/?#._-]|$)/i;
	const found = new Set();
	const provider = (text) => {
		const lower = text.toLowerCase();
		if (lower.includes('accounts.google') || lower.includes('google')) return 'google';
		if (lower.includes('apple')) return 'apple';
		if (lower.includes('microsoft') || lower.includes('live.com')) return 'microsoft';
		if (lower.includes('github')) return 'github';
		return null;
	};
	const controls = 'button, a[href], [role="button"], [role="link"], input[type="submit"], input[type="button"]';
	for (const page of documents) {
		for (const element of page.querySelectorAll(controls)) {
			if (found.size === providers.length) break;
			const label = [
				element.getAttribute('aria-label'),
				element.getAttribute('title'),
				element.tagName === 'INPUT' ? element.getAttribute('value') : element.textContent,
			].filter(Boolean).join(' ').replace(/\s+/g, ' ').trim().slice(0, 160);
			const href = element.tagName === 'A' ? String(element.href || '') : '';
			let match = null;
			const said = label.match(phrase);
			if (said) match = said[6].toLowerCase();
			else if (address.test(href)) match = provider(href);
			else if (href.startsWith(location.origin) && route.test(new URL(href).pathname)) match = provider(new URL(href).pathname);
			else if (element.tagName !== 'A' && providers.includes(label.toLowerCase())) match = label.toLowerCase();
			if (match && !found.has(match) && shown(element)) found.add(match);
		}
		for (const frame of page.querySelectorAll('iframe[src*="accounts.google.com/gsi/"]')) {
			if (shown(frame)) found.add('google');
		}
		for (const button of page.querySelectorAll('#appleid-signin, .g_id_signin')) {
			if (shown(button)) found.add(button.id === 'appleid-signin' ? 'apple' : 'google');
		}
	}
	return providers.filter((name) => found.has(name));
	"""#

	/// The providers in the script's JSON answer, in ``AutomationSignInProvider``'s order;
	/// unknown ones are left out. Nil when the answer isn't a list.
	public static func parse(_ json: String) -> [AutomationSignInProvider]? {
		guard let names = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else { return nil }
		return AutomationSignInProvider.allCases.filter { names.contains($0.rawValue) }
	}

	/// A cookie whose presence in a profile means it is signed in to a provider. Matched on all
	/// seven fields of the engine's cookie key, so each name comes with the source scheme and port
	/// a secure page sets it from and with the unset ones an imported cookie may carry.
	public struct SessionCookie: Hashable, Sendable {
		public var domain: String
		public var name: String
		public var path: String
		public var sourceScheme: Int
		public var sourcePort: Int

		public init(domain: String, name: String, path: String = "/", sourceScheme: Int, sourcePort: Int) {
			self.domain = domain
			self.name = name
			self.path = path
			self.sourceScheme = sourceScheme
			self.sourcePort = sourcePort
		}
	}

	/// The session cookies that say the profile is signed in to `provider`: any one is enough.
	public static func sessionCookies(for provider: AutomationSignInProvider) -> [SessionCookie] {
		let names: [(domain: String, name: String)] = switch provider {
		case .google: [
			(".google.com", "SID"),
			(".google.com", "__Secure-1PSID"),
			(".google.com", "__Secure-3PSID"),
		]
		case .apple: [
			(".apple.com", "myacinfo"),
		]
		case .microsoft: [
			("login.microsoftonline.com", "ESTSAUTHPERSISTENT"),
			("login.microsoftonline.com", "ESTSAUTH"),
			("login.live.com", "__Host-MSAAUTHP"),
			("login.live.com", "__Host-MSAAUTH"),
			(".login.live.com", "MSPAuth"),
		]
		case .github: [
			("github.com", "user_session"),
			("github.com", "__Host-user_session_same_site"),
		]
		}
		// Chromium's `CookieSourceScheme`: 2 secure (set by an https page on 443), 0 unset.
		return names.flatMap { cookie in
			[
				SessionCookie(domain: cookie.domain, name: cookie.name, sourceScheme: 2, sourcePort: 443),
				SessionCookie(domain: cookie.domain, name: cookie.name, sourceScheme: 0, sourcePort: -1),
			]
		}
	}

	/// The line a read gives an agent when the page offers providers the profile is signed in to;
	/// nil for none. Names the providers, never an account.
	public static func hint(for providers: [AutomationSignInProvider]) -> String? {
		guard let first = providers.first else { return nil }
		let names = providers.map(\.displayName)
		let list = switch names.count {
		case 1: names[0]
		case 2: "\(names[0]) and \(names[1])"
		default: names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
		}
		let them = providers.count == 1 ? "it" : "them"
		let opens = providers == [.google]
			? "It opens Google's pop-up in a Little Arx window"
			: "It opens the provider's pop-up in a Little Arx window, or its page in this tab"
		return """
		\(list), and this profile is signed in to \(them): click Continue with \(first.displayName) \
		(or the like); that is signing in, not a handoff. \(opens): read the inventory again to \
		find it, then pick the user's account (with several, the one used on this site before, \
		else ask the user which). Hand over with browser_sign_in only if it then wants a password, \
		a second factor, a captcha or a new app's permission.
		"""
	}
}
