import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import Foundation

extension ChromiumBrowserEngine {
	/// #8. HTTP sign-in prompts for the app's sheet. The engine gives prompts to Chromium's own
	/// dialog until someone listens to `events`; an unattended run cancels every challenge first.
	public var pageSignIns: BrowserPageSignInClient {
		.init(
			events: { [self] in pageSignInEvents() },
			answer: { [self] id, token, credentials in
				guard let page = chromiumPage(id) else { return false }
				return runtime.answerHttpAuthPrompt(
					on: page,
					token: token,
					credentials: credentials.map { ($0.username, $0.password) }
				)
			}
		)
	}

	private func pageSignInEvents() -> AsyncStream<BrowserPageSignInEvent> {
		let (stream, continuation) = AsyncStream<BrowserPageSignInEvent>.makeStream()
		runtime.observeHttpAuthPrompts { [weak self] page, token in
			guard let self, let tabID = self.tabID(ofChromiumPage: page) else {
				// A prompt for a page no tab shows has nobody to answer it.
				if token != 0 { self?.runtime.answerHttpAuthPrompt(on: page, token: token, credentials: nil) }
				return
			}
			let prompt = token == 0 ? nil : self.runtime.httpAuthPrompt(on: page).map(Self.pageSignIn)
			continuation.yield(.init(tabID: tabID, prompt: prompt))
		}
		pageSignInContinuation = continuation
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.runtime.observeHttpAuthPrompts(nil) }
		}
		return stream
	}

	internal static func pageSignIn(_ native: ChromiumHttpAuthPrompt) -> BrowserPageSignIn {
		.init(
			token: native.token,
			origin: native.origin,
			host: native.host,
			realm: native.realm,
			scheme: native.scheme,
			isProxy: native.proxy,
			isSecure: native.secure
		)
	}
}
