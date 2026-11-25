import BrowserCore
import Foundation

// MARK: - What a page asks of the person (DEV-1377)

/// Finds a password field, a one-time code field or a captcha a page shows now, so an agent's
/// read says to hand the sign-in to the person instead of guessing from the page.
///
/// The app's own fixed script, run in Chromium's translation world or a WebKit page's, as page
/// translation's are: the same on both engines. It looks at what each field is, never at what it
/// holds, and counts only what can be seen. Same-origin frames are looked into, others aren't.
public enum AutomationPageNeeds {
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
	const inputs = documents.flatMap((page) => Array.from(page.querySelectorAll('input')));
	const kind = (input) => String(input.getAttribute('type') || 'text').toLowerCase();
	const tokens = (input) => String(input.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/);
	const code = /(^|[^a-z])(otp|totp|mfa|2fa|one[\s_-]?time|verification[\s_-]?code|auth(entication)?[\s_-]?code|passcode|security[\s_-]?code)([^a-z]|$)/i;
	const needs = [];
	if (inputs.some((input) => kind(input) === 'password' && shown(input))) needs.push('password');
	const codeField = inputs.some((input) => {
		if (!shown(input) || ['hidden', 'password', 'checkbox', 'radio', 'submit', 'button', 'file'].includes(kind(input))) return false;
		if (tokens(input).some((token) => token.startsWith('cc-'))) return false;
		if (tokens(input).includes('one-time-code')) return true;
		const words = [input.name, input.id, input.getAttribute('aria-label'), input.getAttribute('placeholder')].join(' ');
		return code.test(words);
	});
	if (codeField) needs.push('oneTimeCode');
	const captchaFrame = /(recaptcha|hcaptcha|challenges\.cloudflare\.com|turnstile|arkoselabs|funcaptcha|captcha)/i;
	const captcha = documents.some((page) =>
		Array.from(page.querySelectorAll('iframe')).some((frame) => {
			const source = String(frame.getAttribute('src') || '');
			return captchaFrame.test(source) && !/size=invisible/.test(source) && shown(frame);
		})
		|| Array.from(page.querySelectorAll('.g-recaptcha, .h-captcha, .cf-turnstile'))
			.some((widget) => widget.getAttribute('data-size') !== 'invisible' && shown(widget))
	);
	if (captcha) needs.push('captcha');
	return needs;
	"""#

	/// The needs in the script's JSON answer; unknown ones are left out. Nil when the answer isn't
	/// a list.
	public static func parse(_ json: String) -> [AutomationPageNeed]? {
		guard let names = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else { return nil }
		return AutomationPageNeed.allCases.filter { names.contains($0.rawValue) }
	}
}
