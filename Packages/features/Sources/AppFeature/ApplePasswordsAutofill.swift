import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import OSLog
import PasswordsHelperClient
import SettingsFeature
import _ComposableArchitecture

/// DEV-1487 diagnostics: one line per decision from a focused field to the list, reasons only. Never
/// a URL, host, field value, account name or anything the helper says.
/// `log show --predicate 'subsystem == "dev.capturecontext.arx" && category == "ApplePasswords"'`
internal let applePasswordsLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "ApplePasswords")

/// Logins from Apple Passwords in the autofill dropdown (DEV-1487, an experiment on its own branch).
///
/// They show in sign-in fields of profiles whose Autofill choice (Settings › General › Autofill, or
/// the profile's own in Settings › Profiles, DEV-1492) is Apple Passwords, or Auto once Arx is
/// paired, as rows the engine never sees: above the engine's saved passwords, which Auto puts last. Arx asks the Passwords helper for account names when
/// a login field takes focus or shows suggestions, and for a password only when the person picks its
/// account; it fills that one password into the page at once and keeps nothing. Pairing waits for
/// the person to pick its row, which only a profile that chose Apple Passwords offers: nothing
/// reaches the helper before they need a login, and Auto never starts a pairing.
@MainActor
internal final class ApplePasswordsAutofill {
	/// The page's focused login field, as the probe script reads it in the translation world.
	internal struct LoginField: Equatable, Sendable {
		/// In the tab's page view, in points from its top left.
		internal var bounds: CGRect
		internal var isRightToLeft: Bool

		/// Account rows narrow to this. Always empty in a password field: its value is never read.
		internal var value: String
		internal var isPassword: Bool
	}

	/// What a row of ours stands for.
	private enum Choice {
		case pair
		case login(PasswordsHelperLogin)
	}

	/// Our rows count down from the top of the engine's index space, which counts up from zero.
	private static let firstID: UInt32 = .max

	/// Account names stay this long, so typing in a field doesn't ask the helper on every key.
	private static let namesLifetime: Duration = .seconds(60)

	@Dependency(\.passwordsHelper)
	private var helper: PasswordsHelperClient

	@Dependency(\.continuousClock)
	private var clock: any Clock<Duration>

	private let store: StoreOf<AppFeature>
	private let client: BrowserEngineClient
	private var choices: [UInt32: Choice] = [:]
	private var names: (site: String, logins: [PasswordsHelperLogin], until: ContinuousClock.Instant)?

	internal init(
		store: StoreOf<AppFeature>,
		client: BrowserEngineClient
	) {
		self.store = store
		self.client = client
	}

	internal func owns(_ id: BrowserAutofillItem.ID) -> Bool {
		choices[id] != nil
	}

	internal func reset() {
		choices = [:]
	}

	/// Whether the tab's profile offers Apple Passwords (Apple Passwords or Auto), on an https page.
	internal func offers(in tabID: BrowserCore.Tab.ID) -> Bool {
		site(for: tabID) != nil
	}

	/// The tab's focused login field, or nil for any other element. Only the page's main frame:
	/// a login form inside a frame gets rows only beside the engine's suggestions.
	internal func probe(
		_ tabID: BrowserCore.Tab.ID,
		backingScale: CGFloat
	) async -> LoginField? {
		guard offers(in: tabID) else { return nil }

		let client = self.client
		let json = await Self.answer(clock: clock) { () throws(BrowserDeveloperFailure) in
			try await client.evaluateTranslationScript(tabID, Self.probeScript, 1024, 1000)
		}
		guard let json else { return nil }
		if json == "null" {
			applePasswordsLog.notice("probe: null answer (no login field in focus)")
			return nil
		}
		guard let field = Self.loginField(json: json, backingScale: backingScale) else {
			applePasswordsLog.notice("probe: answer not decodable")
			return nil
		}
		applePasswordsLog.notice("probe: decoded field, password \(field.isPassword, privacy: .public), empty \(field.value.isEmpty, privacy: .public), \(Int(field.bounds.width), privacy: .public)x\(Int(field.bounds.height), privacy: .public) at \(Int(field.bounds.minX), privacy: .public),\(Int(field.bounds.minY), privacy: .public)")
		return field
	}

	/// What one of our scripts returned, or nil when it couldn't run. A page busy with another of
	/// the app's reads in the translation world is asked again: reading a page's language once it
	/// loads holds it just as a field with `autofocus` takes focus, as Google's sign-in does, and
	/// a busy page read as no login field would show no rows there at all.
	internal static func answer(
		clock: any Clock<Duration>,
		_ evaluate: () async throws(BrowserDeveloperFailure) -> BrowserScriptOutcome
	) async -> String? {
		// `BrowserEngineClient.evaluateWhenFree`'s limits, on the main actor the script is run from.
		var attempt: Int = 0
		while true {
			do {
				let outcome: BrowserScriptOutcome = try await evaluate()
				guard case let .value(json) = outcome else {
					let kind: String = switch outcome {
					case .value: "value"
					case .undefined: "undefined"
					case .unserializable: "unserializable"
					case .exception: "exception"
					case .syntaxError: "syntax error"
					}
					applePasswordsLog.notice("script: no value (\(kind, privacy: .public)) after \(attempt, privacy: .public) busy retries")
					return nil
				}
				if attempt > 0 { applePasswordsLog.notice("script: answered after \(attempt, privacy: .public) busy retries") }
				return json
			} catch .busy where attempt < BrowserEngineClient.busyRetries {
				attempt += 1
				do {
					try await clock.sleep(for: BrowserEngineClient.busyPause)
				} catch {
					applePasswordsLog.notice("script: cancelled while waiting for a busy page")
					return nil
				}
			} catch {
				applePasswordsLog.notice("script: failed (\(String(describing: error), privacy: .public)) after \(attempt, privacy: .public) busy retries")
				return nil
			}
		}
	}

	/// Our rows for the tab: the site's accounts, or one to pair where the profile chose Apple
	/// Passwords, or none when its Autofill choice doesn't offer them.
	internal func items(in tabID: BrowserCore.Tab.ID) async -> [BrowserAutofillItem] {
		choices = [:]
		guard let site = site(for: tabID), let source = source(for: tabID) else { return [] }

		let pairing: [BrowserAutofillItem] = source.offersApplePasswords(paired: false) ? [pairItem()] : []

		let state: PasswordsHelperState = await helper.state()
		applePasswordsLog.notice("items: source \(source.rawValue, privacy: .public), helper \(String(describing: state), privacy: .public), pairing row \(!pairing.isEmpty, privacy: .public)")
		switch state {
		case .paired:
			let logins: [PasswordsHelperLogin]
			if let names, names.site == site, ContinuousClock.now < names.until {
				logins = names.logins
			} else {
				do {
					logins = try await helper.logins(site)
				} catch {
					// Pairing ended: offer it again. Anything else shows nothing.
					applePasswordsLog.notice("items: logins failed (\(String(describing: error), privacy: .public))")
					return error == .notPaired || error == .helperExited ? pairing : []
				}
				names = (site, logins, ContinuousClock.now.advanced(by: Self.namesLifetime))
			}
			applePasswordsLog.notice("items: \(logins.count, privacy: .public) accounts")
			return logins.enumerated().map { index, login in
				let id: UInt32 = Self.firstID - UInt32(index)
				choices[id] = .login(login)
				return BrowserAutofillItem(
					id: id,
					kind: .applePassword,
					title: login.username,
					subtitle: String.localized(.appUI.autofill.applePasswordsSource)
				)
			}

		case .notPaired, .waitingForCode:
			return pairing
		}
	}

	/// The rows to show for what the field holds: accounts whose name contains it, the best
	/// matches (names starting with it) first. Pairing shows only while the field is empty.
	internal static func filter(
		_ items: [BrowserAutofillItem],
		pairID: BrowserAutofillItem.ID?,
		value: String
	) -> [BrowserAutofillItem] {
		let typed: String = value.trimmingCharacters(in: .whitespaces)
		guard !typed.isEmpty else { return items }

		let matching: [BrowserAutofillItem] = items.filter { item in
			item.id != pairID && item.title.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
		}
		let starting: [BrowserAutofillItem] = matching.filter { item in
			item.title.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
		}
		return starting + matching.filter { item in !starting.contains { $0.id == item.id } }
	}

	/// The id of the pairing row, when it's among our rows.
	internal var pairID: BrowserAutofillItem.ID? {
		if case .pair? = choices[Self.firstID] { Self.firstID } else { nil }
	}

	/// Pairs, or fills the picked account into the tab's focused form. `paired` runs once a pairing
	/// finishes, so the accounts can show for the field the person is still in.
	internal func accept(
		_ id: BrowserAutofillItem.ID,
		tabID: BrowserCore.Tab.ID,
		window: NSWindow?,
		paired: @escaping @MainActor () -> Void
	) {
		guard let choice = choices[id] else { return }
		choices = [:]

		Task { @MainActor [weak self] in
			guard let self else { return }
			switch choice {
			case .pair:
				if await pair(window: window) { paired() }
			case let .login(login):
				await fill(login, tabID: tabID, window: window)
			}
		}
	}

	// MARK: - Pairing

	/// The helper starts and answers while the sheet asking for the code is already up: the key
	/// exchange runs on the session's own executor, never the main thread, and takes seconds in a
	/// Debug build.
	private func pair(window: NSWindow?) async -> Bool {
		names = nil
		let helper = self.helper
		let begin: Task<PasswordsHelperFailure?, Never> = Task {
			do throws(PasswordsHelperFailure) {
				try await helper.beginPairing()
				return nil
			} catch {
				return error
			}
		}

		// macOS shows the code in a notification; the person types it here.
		guard let code = await askForCode(window: window) else {
			begin.cancel()
			// The helper may still wait for a code nobody will type: start over next time.
			if await begin.value == nil { await helper.disconnect() }
			return false
		}
		if let failure = await begin.value {
			present(failure, window: window)
			return false
		}
		do {
			try await helper.finishPairing(code)
			return true
		} catch {
			present(error, window: window)
			return false
		}
	}

	private func askForCode(window: NSWindow?) async -> String? {
		let alert: NSAlert = .init()
		alert.messageText = String.localized(.appUI.autofill.applePasswordsCodeTitle)
		alert.informativeText = String.localized(.appUI.autofill.applePasswordsCodeMessage)
		alert.addButton(withTitle: String.localized(.appUI.autofill.applePasswordsPairButton))
		alert.addButton(withTitle: String.localized(.appUI.common.cancel))

		let field: NSTextField = .init(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
		field.placeholderString = "000000"
		field.alignment = .center
		field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize + 2, weight: .regular)
		alert.accessoryView = field
		alert.window.initialFirstResponder = field

		let response: NSApplication.ModalResponse
		if let window {
			response = await alert.beginSheetModal(for: window)
		} else {
			response = alert.runModal()
		}
		guard response == .alertFirstButtonReturn else { return nil }
		return field.stringValue
	}

	// MARK: - Filling

	private func fill(
		_ login: PasswordsHelperLogin,
		tabID: BrowserCore.Tab.ID,
		window: NSWindow?
	) async {
		guard let site = site(for: tabID) else { return }

		let secret: PasswordsHelperSecret
		do {
			secret = try await helper.password(site, login.username)
		} catch {
			// The person declining Touch ID, or the account gone, isn't worth an alert.
			if error != .declined, error != .noResults { present(error, window: window) }
			return
		}

		// The page may have moved on while macOS asked: fill only the site the password is for.
		guard self.site(for: tabID) == site else { return }
		let client = self.client
		let script: String = Self.fillScript(host: site, username: secret.username, password: secret.password)
		_ = await Self.answer(clock: clock) { () throws(BrowserDeveloperFailure) in
			try await client.evaluateTranslationScript(tabID, script, 256, 2000)
		}
	}

	/// Puts the account into the focused field's form, as typing would: the page's own listeners see
	/// `input` and `change`. Runs in the app's translation world, apart from the page's scripts, and
	/// returns only whether it filled. It checks the host again inside the page. The engine runs it
	/// as the body of an async function, so it returns its value.
	internal static func fillScript(
		host: String,
		username: String,
		password: String
	) -> String {
		let literal: (String) -> String = { value in
			let data: Data = (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8)
			return String(decoding: data, as: UTF8.self)
		}
		return """
		return (() => {
		  if (location.hostname !== \(literal(host))) return false;
		  const set = (input, value) => {
		    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
		    input.dispatchEvent(new Event("input", { bubbles: true }));
		    input.dispatchEvent(new Event("change", { bubbles: true }));
		  };
		  let active = document.activeElement;
		  while (active && active.shadowRoot && active.shadowRoot.activeElement) active = active.shadowRoot.activeElement;
		  if (!(active instanceof HTMLInputElement)) return false;
		  const inputs = [...(active.form || document).querySelectorAll("input")]
		    .filter((input) => !input.disabled && input.type !== "hidden" && input.getClientRects().length > 0);
		  const password = active.type === "password" ? active : inputs.find((input) => input.type === "password");
		  let account = active.type === "password" ? null : active;
		  if (!account && password) {
		    account = inputs.slice(0, inputs.indexOf(password)).reverse()
		      .find((input) => ["text", "email", "tel", ""].includes(input.type)) || null;
		  }
		  if (account) set(account, \(literal(username)));
		  if (password) set(password, \(literal(password)));
		  return Boolean(account || password);
		})()
		"""
	}

	// MARK: - Helpers

	/// The tab's host, when its profile's Autofill choice offers Apple Passwords. Only the main
	/// workspace's tabs: a private window's are never there, so they never get these rows.
	private func site(for tabID: BrowserCore.Tab.ID) -> String? {
		guard let tab = store.state.workspace.tabs[id: tabID] else {
			applePasswordsLog.notice("site: no tab in store")
			return nil
		}
		guard source(for: tabID) != nil else {
			let source: AutofillSource = SignInSettings.saved.autofill(for: tab.profileID)
			applePasswordsLog.notice("site: no source (profile \(tab.profileID.rawValue.uuidString, privacy: .public) has \(source.rawValue, privacy: .public))")
			return nil
		}
		guard let snapshot = client.snapshot(tabID) else {
			applePasswordsLog.notice("site: no snapshot")
			return nil
		}
		guard snapshot.nativeProfileID.map({ $0 == tab.profileID }) ?? true else {
			applePasswordsLog.notice("site: profile mismatch (tab \(tab.profileID.rawValue.uuidString, privacy: .public), page \(snapshot.nativeProfileID?.rawValue.uuidString ?? "none", privacy: .public))")
			return nil
		}
		guard let url = snapshot.navigation.url else {
			applePasswordsLog.notice("site: no url")
			return nil
		}
		guard url.scheme == "https" else {
			applePasswordsLog.notice("site: not https (\(url.scheme ?? "no scheme", privacy: .public))")
			return nil
		}
		guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else {
			applePasswordsLog.notice("site: no host")
			return nil
		}
		return host
	}

	/// The tab's Autofill choice (DEV-1492), when it can offer Apple Passwords: Apple Passwords, or
	/// Auto, which shows them only once paired.
	private func source(for tabID: BrowserCore.Tab.ID) -> AutofillSource? {
		guard let tab = store.state.workspace.tabs[id: tabID] else { return nil }

		let source: AutofillSource = SignInSettings.saved.autofill(for: tab.profileID)
		return source.offersApplePasswords(paired: true) ? source : nil
	}

	/// Reads the focused element in the translation world: a password field, or a text field in a
	/// form with a visible password field or marked as a user name. Never a password's value. A
	/// field for a new password isn't a login field. The engine runs it as the body of an async
	/// function (`WrapDeveloperScript`), so it returns its value: a bare expression came back
	/// undefined and no field ever showed rows.
	internal static let probeScript: String = #"""
	return (() => {
	  let active = document.activeElement;
	  while (active && active.shadowRoot && active.shadowRoot.activeElement) active = active.shadowRoot.activeElement;
	  if (!(active instanceof HTMLInputElement) || active.disabled || active.readOnly) return null;
	  const type = (active.getAttribute("type") || "text").toLowerCase();
	  const complete = (active.getAttribute("autocomplete") || "").toLowerCase();
	  if (complete.includes("new-password")) return null;
	  const password = type === "password";
	  const textual = ["text", "email", "tel"].includes(type);
	  const visible = (input) => input.getClientRects().length > 0;
	  const scope = active.form || document;
	  const login = password || (textual && (/\b(username|email|webauthn)\b/.test(complete) ||
	    [...scope.querySelectorAll("input[type=password]")].some(visible)));
	  if (!login) return null;
	  const rect = active.getBoundingClientRect();
	  return {
	    password,
	    value: password ? "" : String(active.value).slice(0, 256),
	    rtl: getComputedStyle(active).direction === "rtl",
	    x: rect.x, y: rect.y, width: rect.width, height: rect.height,
	    ratio: window.devicePixelRatio || 1
	  };
	})()
	"""#

	/// The probe's answer. Its bounds are CSS pixels of the viewport; the page view's points are
	/// those times the page's zoom, which is the device pixel ratio over the screen's scale.
	internal static func loginField(
		json: String,
		backingScale: CGFloat
	) -> LoginField? {
		struct Answer: Decodable {
			var password: Bool
			var value: String
			var rtl: Bool
			var x: Double
			var y: Double
			var width: Double
			var height: Double
			var ratio: Double
		}

		guard
			let answer = try? JSONDecoder().decode(Answer.self, from: Data(json.utf8)),
			[answer.x, answer.y, answer.width, answer.height, answer.ratio].allSatisfy(\.isFinite),
			answer.ratio > 0, answer.width >= 0, answer.height >= 0,
			backingScale > 0
		else { return nil }

		let zoom: Double = answer.ratio / Double(backingScale)
		return LoginField(
			bounds: CGRect(x: answer.x * zoom, y: answer.y * zoom, width: answer.width * zoom, height: answer.height * zoom),
			isRightToLeft: answer.rtl,
			value: answer.password ? "" : answer.value,
			isPassword: answer.password
		)
	}

	/// A field the engine offers passwords or passkeys for, or its Manage Passwords row.
	internal static func isLoginField(_ items: [BrowserAutofillItem]) -> Bool {
		items.contains { item in
			switch item.kind {
			case .password, .passkey, .manage(.passwords): true
			default: false
			}
		}
	}

	private func pairItem() -> BrowserAutofillItem {
		choices[Self.firstID] = .pair
		return BrowserAutofillItem(
			id: Self.firstID,
			kind: .applePassword,
			title: String.localized(.appUI.autofill.applePasswordsPair)
		)
	}

	private func present(
		_ failure: PasswordsHelperFailure,
		window: NSWindow?
	) {
		let alert: NSAlert = .init()
		alert.messageText = switch failure {
		case .wrongCode: String.localized(.appUI.autofill.applePasswordsWrongCode)
		case .helperMissing, .launchRefused: String.localized(.appUI.autofill.applePasswordsUnavailable)
		default: String.localized(.appUI.autofill.applePasswordsFailed)
		}
		if let window {
			alert.beginSheetModal(for: window)
		} else {
			alert.runModal()
		}
	}
}
