// DEV-1496, DEV-1494: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import Foundation
import PasswordsHelperClient
import SettingsFeature
import Testing
import _ComposableArchitecture

/// DEV-1496 and DEV-1494: the strong-password row at a new-password field and the verification-code
/// rows at a one-time-code field. The engine and the helper are fakes; every password and code is a
/// fixture.
@MainActor
@Suite
internal struct ApplePasswordsNewFieldsTests {
	@MainActor
	private final class Engine {
		var kinds: [(newPassword: Bool, oneTimeCode: Bool)] = []
		var answers: [(request: UInt64, rows: [BrowserSignInRow])] = []
		var fills: [(request: UInt64, username: String, password: String)] = []
		let (events, continuation) = AsyncStream<BrowserSignInEvent>.makeStream()

		func client() -> BrowserEngineClient {
			var client: BrowserEngineClient = .init(status: { .notIntegrated })
			let events = self.events
			client.signInEvents = { events }
			client.setSignInFieldKinds = { [unowned self] newPassword, oneTimeCode in
				kinds.append((newPassword, oneTimeCode))
				return true
			}
			client.answerSignIn = { [unowned self] _, request, rows in
				answers.append((request, rows))
				return true
			}
			client.fillSignIn = { [unowned self] _, request, username, password in
				fills.append((request, username, password))
				return true
			}
			return client
		}

		func settle(until done: () -> Bool) async {
			for _ in 0 ..< 200 where !done() { await Task.yield() }
		}
	}

	/// What the fake helper was told.
	private final class Reports: @unchecked Sendable {
		let lock: NSLock = .init()
		var generated: [String] = []
		var codes: [String?] = []
		var rules: [PasswordsHelperPasswordRules] = []
	}

	private nonisolated static let codes: [PasswordsHelperOneTimeCode] = [
		.init(username: "ada", site: "example.com", source: .passwords),
		.init(username: "", site: "example.com", source: .messages, id: "G-1"),
	]

	private static func helper(paired: Bool, reports: Reports) -> PasswordsHelperClient {
		let codes = Self.codes
		return .init(
			state: { paired ? .paired : .notPaired },
			beginPairing: { () async throws(PasswordsHelperFailure) in throw .unexpectedReply },
			finishPairing: { _ async throws(PasswordsHelperFailure) in throw .unexpectedReply },
			logins: { _ async throws(PasswordsHelperFailure) in [] },
			password: { _, _ async throws(PasswordsHelperFailure) in throw .noResults },
			capabilities: { () async throws(PasswordsHelperFailure) in .init(oneTimeCodes: true, strongPasswords: true) },
			strongPassword: { _, rules async throws(PasswordsHelperFailure) in
				reports.lock.withLock { reports.rules.append(rules) }
				return .init(password: "fixture-abcdef-234567", fromHelper: true)
			},
			didFillGeneratedPassword: { _, password async throws(PasswordsHelperFailure) in
				reports.lock.withLock { reports.generated.append(password) }
			},
			oneTimeCodes: { _ async throws(PasswordsHelperFailure) in codes },
			oneTimeCode: { _, item async throws(PasswordsHelperFailure) in
				.init(code: item.source == .messages ? "222222" : "111111", id: item.id)
			},
			didFillOneTimeCode: { _, id async throws(PasswordsHelperFailure) in
				reports.lock.withLock { reports.codes.append(id) }
			},
			disconnect: {}
		)
	}

	private func provider(
		paired: Bool,
		engine: Engine,
		reports: Reports
	) -> (SignInProvider, BrowserCore.Tab.ID) {
		let organization = IntegrationFeatureTests().fixture()
		let tab = organization.tabs[0]
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		@Shared(.signInOverrides) var overrides: SignInOverrides
		$overrides.withLock { $0[tab.profileID].autofill = .applePasswords }

		let provider = withDependencies {
			$0.passwordsHelper = Self.helper(paired: paired, reports: reports)
		} operation: {
			SignInProvider(store: store, client: engine.client(), window: { _ in nil })
		}
		provider.start()
		return (provider, tab.id)
	}

	@Test
	internal func theExperimentAsksTheEngineAboutNewPasswordAndCodeFieldsAndStopsAsking() async {
		let engine = Engine()
		let (provider, _) = provider(paired: true, engine: engine, reports: Reports())
		provider.stop()
		#expect(engine.kinds.map(\.newPassword) == [true, false])
		#expect(engine.kinds.map(\.oneTimeCode) == [true, false])
	}

	@Test
	internal func aNewPasswordFieldOffersAStrongPasswordThatFillsAndIsReported() async {
		let engine = Engine()
		let reports = Reports()
		let (provider, tab) = provider(paired: true, engine: engine, reports: reports)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 3, site: "example.com", field: .newPassword(maxLength: 64), typed: nil))
		await engine.settle { !engine.answers.isEmpty }
		let rows = engine.answers.first?.rows ?? []
		#expect(rows.count == 1)
		#expect(rows.first?.isFirst == true)

		engine.continuation.yield(.picked(tab, request: 3, row: try! #require(rows.first).id))
		await engine.settle { !reports.lock.withLock { reports.generated.isEmpty } }
		#expect(engine.fills.map(\.username) == [""])
		#expect(engine.fills.map(\.password) == ["fixture-abcdef-234567"])
		#expect(reports.lock.withLock { reports.generated } == ["fixture-abcdef-234567"])
		#expect(reports.lock.withLock { reports.rules } == [PasswordsHelperPasswordRules(maxLength: 64)])
	}

	@Test
	internal func aNewPasswordFieldOffersToPairFirstBeforeAnyPasswordIsMade() async {
		let engine = Engine()
		let reports = Reports()
		let (provider, tab) = provider(paired: false, engine: engine, reports: reports)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .newPassword(maxLength: nil), typed: nil))
		await engine.settle { !engine.answers.isEmpty }
		#expect(engine.answers.first?.rows.map(\.id) == [0])
		#expect(reports.lock.withLock { reports.rules }.isEmpty)
	}

	@Test
	internal func aCodeFieldListsCodesAndFillsThePickedOne() async {
		let engine = Engine()
		let reports = Reports()
		let (provider, tab) = provider(paired: true, engine: engine, reports: reports)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 5, site: "example.com", field: .oneTimeCode, typed: nil))
		await engine.settle { !engine.answers.isEmpty }
		let rows = engine.answers.first?.rows ?? []
		#expect(rows.count == 2)
		#expect(rows.map(\.subtitle) == [
			ApplePasswordsAutofill.subtitle(of: Self.codes[0]),
			ApplePasswordsAutofill.subtitle(of: Self.codes[1]),
		])
		// The rows never carry a code.
		#expect(!rows.contains { ($0.title + ($0.subtitle ?? "")).contains("222222") })

		engine.continuation.yield(.picked(tab, request: 5, row: rows[1].id))
		await engine.settle { !reports.lock.withLock { reports.codes.isEmpty } }
		#expect(engine.fills.map(\.password) == ["222222"])
		#expect(engine.fills.map(\.username) == [""])
		#expect(reports.lock.withLock { reports.codes } == ["G-1"])
	}

	@Test
	internal func aShortFieldGetsThePasswordsFirstCharacters() {
		#expect(ApplePasswordsAutofill.fitting("abcdef-ABCDEF-234567", maxLength: 12) == "abcdef-ABCDE")
		#expect(ApplePasswordsAutofill.fitting("abcdef-ABCDEF-234567", maxLength: nil) == "abcdef-ABCDEF-234567")
		#expect(ApplePasswordsAutofill.fitting("abcdef-ABCDEF-234567", maxLength: 64) == "abcdef-ABCDEF-234567")
	}
}
#endif
