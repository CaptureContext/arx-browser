// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import OSLog
import PasswordsHelperClient
import SettingsFeature
import _ComposableArchitecture

/// DEV-1487 diagnostics: one line per decision from the engine's ask to its answer, reasons only.
/// Never a URL, host, field value, account name or anything the helper says.
/// `log show --predicate 'subsystem == "dev.capturecontext.arx" && category == "ApplePasswords"'`
internal let applePasswordsLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "ApplePasswords")

/// Logins from Apple Passwords in the autofill suggestions (DEV-1487, an experiment compiled only with `ARX_APW_EXPERIMENT=1`).
///
/// Arx is the engine's sign-in provider. When the person clicks or types in a field Chromium's
/// password manager recognizes as a sign-in field, in any frame of an ordinary tab, the engine asks
/// for rows for the site of that field's frame. Arx answers with the accounts Apple Passwords has
/// for it, by name, or with a row to pair; the engine shows them with its own suggestions, above
/// the saved passwords Auto puts last, or alone. When the person picks one, the engine says which:
/// Arx pairs, or asks the Passwords helper for that one password and hands it to the engine, which
/// fills it through Chromium's password manager and keeps nothing.
///
/// A sign-in that asks for the account and the password on separate steps (Google's, or a password
/// field shown later, as App Store Connect's) needs one pick: Arx remembers the picked account's
/// name and site for that tab, for two minutes and one use, and when a password field of the same
/// site takes focus it asks the helper for the password then and has the engine fill it. A click on
/// that field before then lists the remembered account first.
///
/// A profile offers these rows when its Autofill choice (Settings › General › Autofill, or the
/// profile's own in Settings › Profiles, DEV-1492) is Apple Passwords, or Auto once Arx is paired.
/// Only a profile that chose Apple Passwords offers to pair: nothing reaches the helper before the
/// person picks that row, and Auto never starts a pairing. Private windows are never asked about.
/// Where an extension took over the profile's passwords (DEV-1489), the engine asks only for a
/// profile whose choice shows Arx's key (Auto or Always ask): nothing shows by itself, and the key
/// beside the field opens Arx's list below it, over the extension's.
@MainActor
internal final class ApplePasswordsAutofill {
	/// What a row stands for.
	private enum Choice {
		case pair
		case login(PasswordsHelperLogin)

		/// A strong password for a new-password field, made when it's picked (DEV-1496).
		case strongPassword(maxLength: Int?)

		/// A verification code, revealed when it's picked (DEV-1494).
		case oneTimeCode(PasswordsHelperOneTimeCode)
	}

	/// The engine's latest ask for a tab, and what its rows stand for.
	private struct Asked {
		var request: UInt64
		var site: String
		var choices: [UInt32: Choice] = [:]
	}

	/// Codes shown at most, newest first as the helper lists them.
	private static let maximumCodeRows: Int = 3

	/// The pairing row's id; accounts count up from 1.
	private static let pairID: UInt32 = 0

	/// Account names stay this long, so typing in a field doesn't ask the helper on every key.
	private static let namesLifetime: Duration = .seconds(60)

	/// How long a picked account waits for the flow's password step.
	private static let pickLifetime: Duration = .seconds(120)

	@Dependency(\.passwordsHelper)
	private var helper: PasswordsHelperClient

	private let store: StoreOf<AppFeature>
	private let client: BrowserEngineClient
	private let window: @MainActor (BrowserCore.Tab.ID) -> NSWindow?
	private var answering: [BrowserCore.Tab.ID: Task<Void, Never>] = [:]
	private var asked: [BrowserCore.Tab.ID: Asked] = [:]
	private var names: (site: String, logins: [PasswordsHelperLogin], until: ContinuousClock.Instant)?

	/// The account picked in each tab, by name and site only, until its password step or two minutes.
	private var picked: [BrowserCore.Tab.ID: (login: PasswordsHelperLogin, until: ContinuousClock.Instant)] = [:]

	/// Strong passwords filled and not yet submitted or edited (DEV-1531): shown to the person, never
	/// kept in the store.
	internal var generated: GeneratedPasswords = .shared

	/// The tab's page, for showing a filled strong password over it; the autofill list sets it.
	internal var pageView: @MainActor (BrowserCore.Tab.ID) -> NSView? = { _ in nil }

	internal init(
		store: StoreOf<AppFeature>,
		client: BrowserEngineClient,
		window: @escaping @MainActor (BrowserCore.Tab.ID) -> NSWindow?
	) {
		self.store = store
		self.client = client
		self.window = window
	}

	/// Asks the engine about new-password and one-time-code fields too (DEV-1496, DEV-1494): only
	/// this experiment does, so normal builds hear of sign-in fields alone.
	internal func start() {
		let asked: Bool = client.setSignInFieldKinds(true, true)
		applePasswordsLog.notice("start: new-password and code fields \(asked ? "asked about" : "not supported by the engine", privacy: .public)")
	}

	internal func stop() {
		_ = client.setSignInFieldKinds(false, false)
		for answer in answering.values { answer.cancel() }
		answering = [:]
		asked = [:]
		picked = [:]
	}

	/// The engine's asks, picks and password steps, from ``SignInProvider``, which subscribes for
	/// both kinds of build and handles Arx's key itself.
	internal func receive(_ event: BrowserSignInEvent) {
		switch event {
		case let .ask(tabID, request, site, field, typed):
			applePasswordsLog.notice("ask: \(Self.name(of: field), privacy: .public) field, typed \(!(typed ?? "").isEmpty, privacy: .public)")
			generated.asked(tabID, field: field)
			answering[tabID]?.cancel()
			guard let source = source(for: tabID) else {
				// Nothing of Apple Passwords for this profile (it chose Chromium, say): answer no rows,
				// so the engine drops any it kept from before the choice changed.
				asked[tabID] = nil
				answer(tabID, request: request, rows: [])
				return
			}
			asked[tabID] = Asked(request: request, site: site)
			answering[tabID] = Task { @MainActor [weak self] in
				guard let self else { return }
				let rows: [BrowserSignInRow] = switch field {
				case .username, .password:
					await rows(for: tabID, request: request, site: site, source: source, typed: typed ?? "")
				case let .newPassword(maxLength):
					await strongPasswordRows(for: tabID, request: request, source: source, maxLength: maxLength)
				case .oneTimeCode:
					await codeRows(for: tabID, request: request, site: site, source: source)
				}
				guard !Task.isCancelled else { return }
				answer(tabID, request: request, rows: rows)
			}

		case let .focused(tabID, request, site):
			// The flow's password step: fill the account picked on its previous step, once.
			guard
				let pick = picked[tabID], pick.login.site == site, ContinuousClock.now < pick.until,
				source(for: tabID) != nil
			else { return }
			picked[tabID] = nil
			applePasswordsLog.notice("focused: filling the picked account's password")
			Task { @MainActor [weak self] in
				await self?.fill(pick.login, tabID: tabID, request: request, site: site, passwordOnly: true)
			}

		case .key, .keyClicked, .refreshed:
			// SignInProvider's.
			break

		case let .picked(tabID, request, row):
			guard let asked = asked[tabID], asked.request == request, let choice = asked.choices[row] else {
				applePasswordsLog.notice("picked: not current")
				return
			}
			switch choice {
			case .pair:
				applePasswordsLog.notice("picked: pair")
				Task { @MainActor [weak self] in
					guard let self, await pair(window: window(tabID)) else { return }
					// Paired: the field the person is still in gets its whole list again, as a fresh
					// focus gives it (Chromium's passkeys too, Max); the engine asks anew. An engine that
					// can't gets the accounts alone, as before.
					guard let source = source(for: tabID), self.asked[tabID]?.request == request else { return }
					if client.refreshSignIn(tabID, request) {
						applePasswordsLog.notice("pair: asked the engine for the field's whole list")
						return
					}
					applePasswordsLog.notice("pair: the engine can't ask again, answering the accounts alone")
					let rows = await rows(for: tabID, request: request, site: asked.site, source: source, typed: "")
					answer(tabID, request: request, rows: rows)
				}

			case let .strongPassword(maxLength):
				applePasswordsLog.notice("picked: strong password")
				Task { @MainActor [weak self] in
					await self?.fillStrongPassword(tabID: tabID, request: request, site: asked.site, maxLength: maxLength)
				}

			case let .oneTimeCode(item):
				applePasswordsLog.notice("picked: verification code")
				Task { @MainActor [weak self] in
					await self?.fillCode(item, tabID: tabID, request: request, site: asked.site)
				}

			case let .login(login):
				applePasswordsLog.notice("picked: account")
				// Kept for the flow's password step, if it has one.
				picked[tabID] = (PasswordsHelperLogin(username: login.username, site: asked.site), ContinuousClock.now.advanced(by: Self.pickLifetime))
				Task { @MainActor [weak self] in
					await self?.fill(login, tabID: tabID, request: request, site: asked.site, passwordOnly: false)
				}
			}
		}
	}

	private func answer(
		_ tabID: BrowserCore.Tab.ID,
		request: UInt64,
		rows: [BrowserSignInRow]
	) {
		let answered = client.answerSignIn(tabID, request, rows)
		applePasswordsLog.notice("answer: \(rows.count, privacy: .public) rows, engine took it \(answered, privacy: .public)")
	}

	/// The tab's rows for the site: its accounts that match what the field holds, or one to pair
	/// where the profile chose Apple Passwords, or none.
	private func rows(
		for tabID: BrowserCore.Tab.ID,
		request: UInt64,
		site: String,
		source: SignInSources,
		typed: String
	) async -> [BrowserSignInRow] {
		let offersPairing: Bool = source.offersApplePasswords && typed.trimmingCharacters(in: .whitespaces).isEmpty
		let pairing: [(UInt32, Choice, BrowserSignInRow)] = offersPairing
			? [(Self.pairID, .pair, BrowserSignInRow(
				id: Self.pairID,
				title: String.localized(.appUI.autofill.applePasswordsPair),
				subtitle: String.localized(.appUI.autofill.applePasswordsPairDetail),
				// Above the passkeys and everything else (Max).
				isFirst: true
			))]
			: []

		let state: PasswordsHelperState = await helper.state()
		applePasswordsLog.notice("rows: \(source.offeredOrder.filter(source.isOn).count, privacy: .public) sources on, helper \(String(describing: state), privacy: .public)")

		let made: [(UInt32, Choice, BrowserSignInRow)]
		switch state {
		case .paired:
			let logins: [PasswordsHelperLogin]
			if let names, names.site == site, ContinuousClock.now < names.until {
				logins = names.logins
			} else {
				do {
					logins = try await helper.logins(site)
				} catch {
					applePasswordsLog.notice("rows: logins failed (\(String(describing: error), privacy: .public))")
					// Pairing ended: offer it again. Anything else shows nothing.
					made = error == .notPaired || error == .helperExited ? pairing : []
					return keep(made, for: tabID, request: request)
				}
				names = (site, logins, ContinuousClock.now.advanced(by: Self.namesLifetime))
			}
			let pick: String? = picked[tabID].flatMap { $0.login.site == site && ContinuousClock.now < $0.until ? $0.login.username : nil }
			made = Self.matching(logins, typed: typed, first: pick).enumerated().map { index, login in
				let id: UInt32 = UInt32(index) + 1
				return (id, .login(login), BrowserSignInRow(
					id: id,
					title: login.username,
					subtitle: String.localized(.appUI.autofill.rowApplePasswords)
				))
			}

		case .notPaired, .waitingForCode:
			made = pairing
		}
		return keep(made, for: tabID, request: request)
	}

	/// A new-password field's row (DEV-1496): a strong password, once Arx is paired, so the password
	/// is kept among Apple Passwords' generated passwords as it fills. Before that, the row to pair,
	/// where the profile chose Apple Passwords: a password nothing keeps could be lost.
	private func strongPasswordRows(
		for tabID: BrowserCore.Tab.ID,
		request: UInt64,
		source: SignInSources,
		maxLength: Int?
	) async -> [BrowserSignInRow] {
		let made: [(UInt32, Choice, BrowserSignInRow)]
		switch await helper.state() {
		case .paired:
			made = [(1, .strongPassword(maxLength: maxLength), BrowserSignInRow(
				id: 1,
				title: String.localized(.appUI.autofill.strongPassword),
				subtitle: String.localized(.appUI.autofill.rowApplePasswords),
				isFirst: true
			))]
		case .notPaired, .waitingForCode:
			made = pairingRow(source)
		}
		return keep(made, for: tabID, request: request)
	}

	/// A one-time-code field's rows (DEV-1494): the codes the helper offers for the site, without the
	/// codes, from Apple Passwords and from what macOS found in Messages and Mail.
	private func codeRows(
		for tabID: BrowserCore.Tab.ID,
		request: UInt64,
		site: String,
		source: SignInSources
	) async -> [BrowserSignInRow] {
		let made: [(UInt32, Choice, BrowserSignInRow)]
		switch await helper.state() {
		case .paired:
			let codes: [PasswordsHelperOneTimeCode]
			do {
				guard try await helper.capabilities().oneTimeCodes else {
					applePasswordsLog.notice("codes: the helper doesn't offer them")
					return keep([], for: tabID, request: request)
				}
				codes = try await helper.oneTimeCodes(site)
			} catch {
				applePasswordsLog.notice("codes: failed (\(String(describing: error), privacy: .public))")
				made = error == .notPaired || error == .helperExited ? pairingRow(source) : []
				return keep(made, for: tabID, request: request)
			}
			made = codes.prefix(Self.maximumCodeRows).enumerated().map { index, item in
				let id: UInt32 = UInt32(index) + 1
				return (id, .oneTimeCode(item), BrowserSignInRow(
					id: id,
					title: String.localized(.appUI.autofill.oneTimeCode),
					subtitle: Self.subtitle(of: item),
					isFirst: true
				))
			}
		case .notPaired, .waitingForCode:
			made = pairingRow(source)
		}
		return keep(made, for: tabID, request: request)
	}

	internal static func subtitle(of item: PasswordsHelperOneTimeCode) -> String {
		switch item.source {
		case .messages: String.localized(.appUI.autofill.oneTimeCodeFromMessages)
		case .mail: String.localized(.appUI.autofill.oneTimeCodeFromMail)
		case .passwords, .other:
			String.localized(.appUI.autofill.oneTimeCodeFromPasswords(item.username.isEmpty ? item.site : item.username))
		}
	}

	/// The row to pair, where the profile chose Apple Passwords.
	private func pairingRow(_ source: SignInSources) -> [(UInt32, Choice, BrowserSignInRow)] {
		guard source.offersApplePasswords else { return [] }
		return [(Self.pairID, .pair, BrowserSignInRow(
			id: Self.pairID,
			title: String.localized(.appUI.autofill.applePasswordsPair),
			subtitle: String.localized(.appUI.autofill.applePasswordsPairDetail),
			isFirst: true
		))]
	}

	/// The field's kind, for the log.
	private static func name(of field: BrowserSignInEvent.Field) -> String {
		switch field {
		case .username: "username"
		case .password: "password"
		case .newPassword: "newPassword"
		case .oneTimeCode: "oneTimeCode"
		}
	}

	/// Remembers what the rows stand for, while the ask is still the tab's latest.
	private func keep(
		_ made: [(UInt32, Choice, BrowserSignInRow)],
		for tabID: BrowserCore.Tab.ID,
		request: UInt64
	) -> [BrowserSignInRow] {
		guard asked[tabID]?.request == request else { return [] }
		asked[tabID]?.choices = Dictionary(uniqueKeysWithValues: made.map { ($0.0, $0.1) })
		return made.map(\.2)
	}

	/// The accounts for what the field holds: names containing it, those starting with it first, and
	/// the account picked on the flow's previous step (`first`) before them all.
	internal static func matching(
		_ logins: [PasswordsHelperLogin],
		typed value: String,
		first: String? = nil
	) -> [PasswordsHelperLogin] {
		let typed: String = value.trimmingCharacters(in: .whitespaces)
		var ordered: [PasswordsHelperLogin] = logins
		if !typed.isEmpty {
			let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
			let containing: [PasswordsHelperLogin] = logins.filter { $0.username.range(of: typed, options: options) != nil }
			let starting: [PasswordsHelperLogin] = containing.filter {
				$0.username.range(of: typed, options: options.union(.anchored)) != nil
			}
			ordered = starting + containing.filter { login in !starting.contains(login) }
		}
		if let first, let index = ordered.firstIndex(where: { $0.username == first }) {
			ordered.insert(ordered.remove(at: index), at: 0)
		}
		return ordered
	}

	// MARK: - Pairing

	/// The helper starts and answers while the sheet asking for the code is already up: the key
	/// exchange runs on the session's own executor, never the main thread, and takes seconds in a
	/// Debug build. A code that doesn't match keeps the sheet up, clears it and asks macOS for a new
	/// code; any other failure closes it with an alert.
	private func pair(window: NSWindow?) async -> Bool {
		names = nil
		let helper = self.helper
		let model: PairingSheetModel = .init()
		let sheet: PairingSheetPresenter = .init(model: model, parent: window)
		let flow: PairingFlow = .init(begin: Self.beginPairing(helper))

		applePasswordsLog.notice("pair: started, asking the helper for a code")
		return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			let finish: @MainActor (Bool) -> Void = { paired in
				guard !flow.finished else { return }
				flow.finished = true
				sheet.close()
				continuation.resume(returning: paired)
			}

			// Each start, the first and any after a wrong code: macOS shows its code, or the start
			// failed and no code will come, so the sheet closes and says why at once.
			let watch: @MainActor (Task<PasswordsHelperFailure?, Never>) -> Void = { [weak self] begin in
				Task { @MainActor [weak self] in
					let failure = await begin.value
					guard !flow.finished, flow.begin == begin else { return }
					guard let failure else {
						applePasswordsLog.notice("pair: macOS is showing a code")
						return
					}
					applePasswordsLog.notice("pair: failed to start (\(String(describing: failure), privacy: .public))")
					finish(false)
					self?.present(failure, window: window)
				}
			}

			model.cancel = {
				applePasswordsLog.notice("pair: cancelled")
				let started = flow.begin
				started.cancel()
				// The helper may still wait for a code nobody will type: start over next time.
				Task { if await started.value == nil { await helper.disconnect() } }
				finish(false)
			}
			model.pair = { [weak self] code in
				applePasswordsLog.notice("pair: code submitted")
				model.isChecking = true
				Task { @MainActor [weak self] in
					if let failure = await flow.begin.value {
						// The start's own watch already said so and closed the sheet.
						guard !flow.finished else { return }
						applePasswordsLog.notice("pair: failed to start (\(String(describing: failure), privacy: .public))")
						finish(false)
						self?.present(failure, window: window)
						return
					}
					do throws(PasswordsHelperFailure) {
						try await helper.finishPairing(code)
						applePasswordsLog.notice("pair: paired")
						finish(true)
					} catch {
						if error == .wrongCode {
							applePasswordsLog.notice("pair: wrong code, asking for a new one")
							model.isChecking = false
							model.code.clear()
							model.message = String.localized(.appUI.autofill.applePasswordsWrongCodeAgain)
							flow.begin = Self.beginPairing(helper)
							watch(flow.begin)
							return
						}
						applePasswordsLog.notice("pair: failed (\(String(describing: error), privacy: .public))")
						finish(false)
						self?.present(error, window: window)
					}
				}
			}
			sheet.show()
			watch(flow.begin)
			// macOS's code notification takes Arx's focus (Max): about a second in, Arx and the
			// sheet's code field come back so the code can be typed at once, again every half
			// second while that's refused, never once the sheet is gone.
			Task { @MainActor in
				for delay in Self.refocusDelays {
					try? await Task.sleep(for: delay)
					guard !flow.finished else { return }
					if sheet.bringForward() {
						model.focusRequests += 1
						applePasswordsLog.notice("pair: code field focused again")
						return
					}
				}
				applePasswordsLog.notice("pair: Arx couldn't take focus back for the code")
			}
		}
	}

	/// When the sheet tries to take focus back after pairing starts: a second in, then every half
	/// second for a few seconds more.
	internal static let refocusDelays: [Duration] = [.seconds(1)] + Array(repeating: .milliseconds(500), count: 8)

	/// One pairing's start, replaced when a wrong code asks macOS for a new one, and whether it ended.
	@MainActor
	private final class PairingFlow {
		var begin: Task<PasswordsHelperFailure?, Never>
		var finished: Bool = false

		init(begin: Task<PasswordsHelperFailure?, Never>) {
			self.begin = begin
		}
	}

	/// Starts a pairing: macOS shows a code. Nil once it waits for the code.
	private static func beginPairing(_ helper: PasswordsHelperClient) -> Task<PasswordsHelperFailure?, Never> {
		Task {
			do throws(PasswordsHelperFailure) {
				try await helper.beginPairing()
				return nil
			} catch {
				return error
			}
		}
	}

	// MARK: - Filling

	/// Asks the helper for the one password and hands it to the engine to fill, with the account
	/// unless `passwordOnly`. macOS may ask the person first; the engine fills only if the field's
	/// page, host and focus are still where they were.
	private func fill(
		_ login: PasswordsHelperLogin,
		tabID: BrowserCore.Tab.ID,
		request: UInt64,
		site: String,
		passwordOnly: Bool
	) async {
		let secret: PasswordsHelperSecret
		do {
			secret = try await helper.password(site, login.username)
		} catch {
			applePasswordsLog.notice("fill: password failed (\(String(describing: error), privacy: .public))")
			// The person declining Touch ID, or the account gone, isn't worth an alert.
			if error != .declined, error != .noResults { present(error, window: window(tabID)) }
			return
		}
		let filled: Bool = client.fillSignIn(tabID, request, passwordOnly ? "" : secret.username, secret.password)
		applePasswordsLog.notice("fill: engine filled \(filled, privacy: .public)")
	}

	/// Makes a strong password and has the engine fill it into the new password and its
	/// confirmation, then tells the helper, which keeps it among the generated passwords. Nothing of
	/// it is logged or kept here.
	private func fillStrongPassword(
		tabID: BrowserCore.Tab.ID,
		request: UInt64,
		site: String,
		maxLength: Int?
	) async {
		let suggested: PasswordsHelperGeneratedPassword
		do {
			suggested = try await helper.strongPassword(site, PasswordsHelperPasswordRules(maxLength: maxLength))
		} catch {
			applePasswordsLog.notice("strong password: failed (\(String(describing: error), privacy: .public))")
			return
		}
		let password: String = Self.fitting(suggested.password, maxLength: maxLength)
		let filled: Bool = client.fillSignIn(tabID, request, "", password)
		applePasswordsLog.notice("strong password: from the helper \(suggested.fromHelper, privacy: .public), engine filled \(filled, privacy: .public)")
		if let fallback = suggested.fallback {
			// Reasons only: a status code or the reply's key names, never the password.
			applePasswordsLog.notice("strong password: Security's generator, because \(String(describing: fallback), privacy: .public)")
		}
		guard filled else { return }
		generated.filled(GeneratedPassword(tabID: tabID, site: site, password: password), view: pageView(tabID), client: client)
		Self.report { [helper] () async throws(PasswordsHelperFailure) in
			try await helper.didFillGeneratedPassword(site, password)
		} failed: { error in
			applePasswordsLog.notice("strong password: report failed (\(String(describing: error), privacy: .public))")
		}
	}

	/// Sends a report to the helper off the fill path (DEV-1532): nothing waits for it, and a failure
	/// is only logged.
	private static func report(
		_ send: @escaping @Sendable () async throws(PasswordsHelperFailure) -> Void,
		failed: @escaping @Sendable (PasswordsHelperFailure) -> Void
	) {
		Task.detached {
			do throws(PasswordsHelperFailure) {
				try await send()
			} catch {
				failed(error)
			}
		}
	}

	/// A password the field takes: Security's generator ignores `maxlength`, so a shorter field gets
	/// its first characters.
	internal static func fitting(_ password: String, maxLength: Int?) -> String {
		guard let maxLength, maxLength > 0, password.count > maxLength else { return password }
		return String(password.prefix(maxLength))
	}

	/// Asks the helper for the picked code, has the engine fill it, and reports it used.
	private func fillCode(
		_ item: PasswordsHelperOneTimeCode,
		tabID: BrowserCore.Tab.ID,
		request: UInt64,
		site: String
	) async {
		let code: PasswordsHelperCode
		do {
			code = try await helper.oneTimeCode(site, item)
		} catch {
			applePasswordsLog.notice("code: failed (\(String(describing: error), privacy: .public))")
			if error != .declined, error != .noResults { present(error, window: window(tabID)) }
			return
		}
		let filled: Bool = client.fillSignIn(tabID, request, "", code.code)
		applePasswordsLog.notice("code: engine filled \(filled, privacy: .public)")
		guard filled else { return }
		let id: String? = code.id
		Self.report { [helper] () async throws(PasswordsHelperFailure) in
			try await helper.didFillOneTimeCode(site, id)
		} failed: { error in
			applePasswordsLog.notice("code: report failed (\(String(describing: error), privacy: .public))")
		}
	}

	// MARK: - Helpers

	/// The tab's profile's sources (DEV-1487), when Apple Passwords is one of them that's on. Only
	/// the main workspace's tabs: a private window's are never there.
	private func source(for tabID: BrowserCore.Tab.ID) -> SignInSources? {
		guard let tab = store.state.workspace.tabs[id: tabID] else {
			applePasswordsLog.notice("source: no tab in store")
			return nil
		}
		let sources: SignInSources = SignInSettings.saved.sources(for: tab.profileID)
		guard sources.offersApplePasswords else {
			applePasswordsLog.notice("source: Apple Passwords is off for the profile")
			return nil
		}
		return sources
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
#endif
