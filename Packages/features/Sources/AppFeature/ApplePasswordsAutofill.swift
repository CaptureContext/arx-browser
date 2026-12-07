import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import PasswordsHelperClient
import _ComposableArchitecture

/// Logins from Apple Passwords in the autofill dropdown (DEV-1487, an experiment on its own branch).
///
/// They show only in the one profile Settings › General › Autofill names, below the engine's own
/// suggestions, as rows the engine never sees. Arx asks the Passwords helper for account names when
/// a login field shows suggestions, and for a password only when the person picks its account; it
/// fills that one password into the page at once and keeps nothing.
@MainActor
internal final class ApplePasswordsAutofill {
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

	/// Our rows for these suggestions: the site's accounts, or one to pair, or none when the field
	/// isn't a login field or the tab's profile isn't the one Settings names.
	internal func items(for suggestions: BrowserAutofillSuggestions) async -> [BrowserAutofillItem] {
		choices = [:]
		guard let site = site(for: suggestions.tabID), Self.isLoginField(suggestions.items) else { return [] }

		switch await helper.state() {
		case .paired:
			let logins: [PasswordsHelperLogin]
			if let names, names.site == site, ContinuousClock.now < names.until {
				logins = names.logins
			} else {
				do {
					logins = try await helper.logins(site)
				} catch {
					// Pairing ended: offer it again. Anything else shows nothing.
					return error == .notPaired || error == .helperExited ? [pairItem()] : []
				}
				names = (site, logins, ContinuousClock.now.advanced(by: Self.namesLifetime))
			}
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
			return [pairItem()]
		}
	}

	/// Pairs, or fills the picked account into the tab's focused form.
	internal func accept(
		_ id: BrowserAutofillItem.ID,
		tabID: BrowserCore.Tab.ID,
		window: NSWindow?
	) {
		guard let choice = choices[id] else { return }
		choices = [:]

		Task { @MainActor [weak self] in
			guard let self else { return }
			switch choice {
			case .pair:
				await pair(window: window)
			case let .login(login):
				await fill(login, tabID: tabID, window: window)
			}
		}
	}

	// MARK: - Pairing

	private func pair(window: NSWindow?) async {
		names = nil
		do {
			try await helper.beginPairing()
		} catch {
			present(error, window: window)
			return
		}

		// macOS shows the code in a notification; the person types it here.
		guard let code = await askForCode(window: window) else { return }
		do {
			try await helper.finishPairing(code)
		} catch {
			present(error, window: window)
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
		_ = try? await client.evaluateTranslationScript(
			tabID,
			Self.fillScript(host: site, username: secret.username, password: secret.password),
			256,
			2000
		)
	}

	/// Puts the account into the focused field's form, as typing would: the page's own listeners see
	/// `input` and `change`. Runs in the app's translation world, apart from the page's scripts, and
	/// returns only whether it filled. It checks the host again inside the page.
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
		(() => {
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

	/// The tab's host, when its profile is the one Settings names. Private windows have profiles of
	/// their own and never match.
	private func site(for tabID: BrowserCore.Tab.ID) -> String? {
		guard
			let profileID = store.settings.general.applePasswordsProfileID,
			let tab = store.state.workspace.tabs[id: tabID],
			tab.profileID == profileID,
			let snapshot = client.snapshot(tabID),
			snapshot.nativeProfileID.map({ $0 == profileID }) ?? true,
			let url = snapshot.navigation.url,
			url.scheme == "https",
			let host = url.host(percentEncoded: false)?.lowercased(),
			!host.isEmpty
		else { return nil }
		return host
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
