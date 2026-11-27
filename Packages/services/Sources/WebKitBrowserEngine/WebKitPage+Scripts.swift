import BrowserEngineClient
import Foundation
import WebKit

// MARK: - Scripts

/// Arx's own scripts in a WebKit page (DEV-1353): the same contract as Chromium's developer and
/// translation worlds (`BrowserEngineClient.evaluateScript`, `evaluateTranslationScript`), so the
/// scripts the app already has run unchanged. A script is the body of an async function; its
/// awaited return value comes back as JSON text. It runs in a content world of its own, apart from
/// the page's scripts, which share the document but none of their variables.
extension WebKitPage {
	/// The world translation scripts run in, apart from every other Arx script.
	internal static let translationWorld: WKContentWorld = .world(name: "arx-translation")

	/// The world the app's other page scripts run in: reading the page, counting find matches,
	/// asking about unsent input.
	internal static let scriptWorld: WKContentWorld = .world(name: "arx-scripts")

	/// Runs `script` in `world`, in the main frame or `frame`, and returns what it produced.
	///
	/// - Throws: `.limitExceeded` when the JSON is longer than `maximumBytes`, `.timedOut` when
	///   it hasn't finished within `timeout` (the script may still finish in the page), `.stale`
	///   when the page closed meanwhile, `.unsupported` for a page that isn't an ordinary web
	///   document, and `.failed` when WebKit couldn't run it.
	public func evaluate(
		_ script: String,
		in world: WKContentWorld,
		maximumBytes: Int,
		timeout: Duration,
		frame: WKFrameInfo? = nil
	) async throws(BrowserDeveloperFailure) -> BrowserScriptOutcome {
		guard maximumBytes > 0, timeout > .zero else { throw .invalid }
		guard let url = webView.url, url.hasWebScheme || url.scheme == "data" else { throw .unsupported }

		let source = Self.wrapped(script)
		let webView = webView
		let race = WebKitScriptRace()
		let result: WebKitScriptRace.Result = await withCheckedContinuation { continuation in
			race.continuation = continuation
			Task { @MainActor in
				do {
					let value = try await webView.callAsyncJavaScript(
						source,
						arguments: [:],
						in: frame,
						contentWorld: world
					)
					race.finish(.value(Self.outcome(from: value, maximumBytes: maximumBytes)))
				} catch {
					race.finish(.value(Self.outcome(from: error)))
				}
			}
			Task { @MainActor in
				try? await Task.sleep(for: timeout)
				race.finish(.failure(.timedOut))
			}
		}
		if webView.navigationDelegate == nil { throw .stale }

		switch result {
		case let .value(outcome): return try outcome.get()
		case let .failure(failure): throw failure
		}
	}

	/// The script inside an async function that reports its result, or what it threw, in one
	/// shape: `k` is `v` (JSON in `s`), `u` (undefined), `n` (not JSON, its text in `d`) or `e`
	/// (an exception, its name in `n` and message in `m`).
	internal static func wrapped(_ script: String) -> String {
		"""
		let value;
		try {
			value = await (async () => {
		\(script)
			})();
		} catch (error) {
			const name = error && error.name ? String(error.name) : 'Error';
			const message = error && error.message !== undefined ? String(error.message) : String(error);
			return { k: 'e', n: name, m: message };
		}
		if (value === undefined) return { k: 'u' };
		try {
			const text = JSON.stringify(value);
			return text === undefined ? { k: 'n', d: String(value) } : { k: 'v', s: text };
		} catch (error) {
			return { k: 'n', d: String(error && error.message ? error.message : error) };
		}
		"""
	}

	internal static func outcome(
		from value: Any?,
		maximumBytes: Int
	) -> Result<BrowserScriptOutcome, BrowserDeveloperFailure> {
		guard let report = value as? [String: Any], let kind = report["k"] as? String
		else { return .failure(.failed) }

		switch kind {
		case "v":
			guard let text = report["s"] as? String else { return .failure(.failed) }
			guard text.utf8.count <= maximumBytes else { return .failure(.limitExceeded) }
			return .success(.value(text))

		case "u":
			return .success(.undefined)

		case "n":
			return .success(.unserializable(report["d"] as? String ?? ""))

		case "e":
			return .success(.exception(
				name: report["n"] as? String ?? "Error",
				message: report["m"] as? String ?? ""
			))

		default:
			return .failure(.failed)
		}
	}

	/// A script that doesn't parse throws before it runs; anything else WebKit refused is a
	/// failure to run it.
	internal static func outcome(from error: any Error) -> Result<BrowserScriptOutcome, BrowserDeveloperFailure> {
		let error = error as NSError
		guard
			error.domain == WKError.errorDomain,
			error.code == WKError.Code.javaScriptExceptionOccurred.rawValue
		else { return .failure(.failed) }

		let message = error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
		let line = error.userInfo["WKJavaScriptExceptionLineNumber"] as? Int

		// The wrapper catches what the script throws, so an exception that reaches here is the
		// script failing to parse.
		return .success(.syntaxError(
			name: "SyntaxError",
			message: message.replacingOccurrences(of: "SyntaxError: ", with: ""),
			line: line
		))
	}
}

/// The first of a script's answer and its deadline, whichever comes first; the other is dropped.
@MainActor
private final class WebKitScriptRace {
	enum Result {
		case value(Swift.Result<BrowserScriptOutcome, BrowserDeveloperFailure>)
		case failure(BrowserDeveloperFailure)
	}

	var continuation: CheckedContinuation<Result, Never>?

	func finish(_ result: Result) {
		guard let continuation else { return }

		self.continuation = nil
		continuation.resume(returning: result)
	}
}
