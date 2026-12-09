// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import Foundation
import PasswordsHelperClient
import SettingsFeature
import Testing
import _ComposableArchitecture

/// DEV-1487: Arx as the engine's sign-in provider for Apple Passwords, in experiment builds only.
/// The engine and the Passwords helper are fakes here; no real helper or password is ever used.
@MainActor
@Suite
internal struct ApplePasswordsAutofillTests {
	/// What the fake engine was told.
	@MainActor
	private final class Engine {
		var answers: [(tab: BrowserCore.Tab.ID, request: UInt64, rows: [BrowserSignInRow])] = []
		var fills: [(tab: BrowserCore.Tab.ID, request: UInt64, username: String, password: String)] = []
		let (events, continuation) = AsyncStream<BrowserSignInEvent>.makeStream()

		func client() -> BrowserEngineClient {
			var client: BrowserEngineClient = .init(status: { .notIntegrated })
			let events = self.events
			client.signInEvents = { events }
			client.answerSignIn = { [unowned self] tab, request, rows in
				answers.append((tab, request, rows))
				return true
			}
			client.fillSignIn = { [unowned self] tab, request, username, password in
				fills.append((tab, request, username, password))
				return true
			}
			return client
		}

		/// Lets the provider's tasks run until `done` holds.
		func settle(until done: () -> Bool) async {
			for _ in 0 ..< 200 where !done() { await Task.yield() }
		}
	}

	private nonisolated static let ada: PasswordsHelperLogin = .init(username: "ada@example.com", site: "example.com")
	private nonisolated static let grace: PasswordsHelperLogin = .init(username: "grace", site: "example.com")

	/// A helper that's paired, or not, and knows two test accounts.
	private static func helper(paired: Bool) -> PasswordsHelperClient {
		let ada = Self.ada
		let grace = Self.grace
		return .init(
			state: { paired ? .paired : .notPaired },
			beginPairing: { () async throws(PasswordsHelperFailure) in throw .unexpectedReply },
			finishPairing: { _ async throws(PasswordsHelperFailure) in throw .unexpectedReply },
			logins: { _ async throws(PasswordsHelperFailure) in [ada, grace] },
			password: { _, username async throws(PasswordsHelperFailure) in .init(username: username, password: "test-only") },
			disconnect: {}
		)
	}

	/// A provider over the fixture's first tab, whose profile's Autofill choice is `source`.
	private func provider(
		source: AutofillSource,
		paired: Bool,
		engine: Engine
	) -> (ApplePasswordsAutofill, BrowserCore.Tab.ID) {
		let organization = IntegrationFeatureTests().fixture()
		let tab = organization.tabs[0]
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		@Shared(.signInOverrides) var overrides: SignInOverrides
		$overrides.withLock { $0[tab.profileID].autofill = source }

		let provider = withDependencies {
			$0.passwordsHelper = Self.helper(paired: paired)
		} operation: {
			ApplePasswordsAutofill(store: store, client: engine.client(), window: { _ in nil })
		}
		provider.start()
		return (provider, tab.id)
	}

	@Test
	internal func aProfileThatChoseApplePasswordsOffersToPair() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: false, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "idmsa.apple.com", field: .username, typed: ""))
		await engine.settle { !engine.answers.isEmpty }

		#expect(engine.answers.count == 1)
		#expect(engine.answers.first?.request == 1)
		#expect(engine.answers.first?.rows.map(\.id) == [0])
	}

	/// Max: in experiment builds Auto offers to pair too, at the very top of the list.
	@Test
	internal func autoOffersToPairAtTheTopUntilPaired() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .auto, paired: false, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .password, typed: nil))
		await engine.settle { !engine.answers.isEmpty }

		let rows = engine.answers.first?.rows ?? []
		#expect(rows.map(\.id) == [0])
		#expect(rows.allSatisfy { $0.isFirst })
	}

	/// Once paired, Auto lists the accounts where the engine puts provider rows, below the passkeys:
	/// none of them goes first.
	@Test
	internal func autoOncePairedListsAccountsBelowThePasskeys() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .auto, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { !engine.answers.isEmpty }

		let rows = engine.answers.first?.rows ?? []
		#expect(rows.map(\.title) == ["ada@example.com", "grace"])
		#expect(!rows.contains { $0.isFirst })
	}

	/// "Always ask": Apple Passwords is one of the sources, and opens to the row to pair until Arx is
	/// paired, then to the accounts.
	@Test
	internal func alwaysAskOffersApplePasswordsAsASource() async {
		let engine = Engine()
		let (unpaired, tab) = provider(source: .alwaysAsk, paired: false, engine: engine)
		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { !engine.answers.isEmpty }
		#expect(engine.answers.first?.rows.map(\.id) == [0])
		unpaired.stop()

		let pairedEngine = Engine()
		let (paired, pairedTab) = provider(source: .alwaysAsk, paired: true, engine: pairedEngine)
		defer { paired.stop() }
		pairedEngine.continuation.yield(.ask(pairedTab, request: 1, site: "example.com", field: .username, typed: ""))
		await pairedEngine.settle { !pairedEngine.answers.isEmpty }
		#expect(pairedEngine.answers.first?.rows.map(\.title) == ["ada@example.com", "grace"])
	}

	@Test
	internal func theRowToPairGoesFirstForApplePasswordsToo() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: false, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { !engine.answers.isEmpty }

		#expect(engine.answers.first?.rows.first?.isFirst == true)
	}

	/// Max saw the pairing row on a profile switched to Chromium: the engine kept the rows from
	/// before the switch, as nothing answered it any more. A profile with nothing of Apple Passwords
	/// answers no rows, so the engine drops them.
	@Test
	internal func aProfileOnChromiumIsAnsweredWithNoRows() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .chromium, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { !engine.answers.isEmpty }

		#expect(engine.answers.count == 1)
		#expect(engine.answers.first?.request == 1)
		#expect(engine.answers.first?.rows == [])
	}

	@Test
	internal func pairedAccountsNarrowAsYouTypeAndAPickFillsThroughTheEngine() async throws {
		let engine = Engine()
		let (provider, tab) = provider(source: .auto, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { engine.answers.count == 1 }
		#expect(engine.answers.last?.rows.map(\.title) == ["ada@example.com", "grace"])

		engine.continuation.yield(.ask(tab, request: 2, site: "example.com", field: .username, typed: "gr"))
		await engine.settle { engine.answers.count == 2 }
		let rows = try #require(engine.answers.last?.rows)
		#expect(rows.map(\.title) == ["grace"])

		engine.continuation.yield(.picked(tab, request: 2, row: rows[0].id))
		await engine.settle { !engine.fills.isEmpty }
		#expect(engine.fills.count == 1)
		#expect(engine.fills.first?.request == 2)
		#expect(engine.fills.first?.username == "grace")
	}

	@Test
	internal func aPickFromAnOlderAskFillsNothing() async {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { engine.answers.count == 1 }
		engine.continuation.yield(.ask(tab, request: 2, site: "example.com", field: .password, typed: nil))
		await engine.settle { engine.answers.count == 2 }

		engine.continuation.yield(.picked(tab, request: 1, row: 1))
		await engine.settle { false }
		#expect(engine.fills.isEmpty)
	}

	@Test
	internal func anAccountPickedOnTheUsernameStepFillsThePasswordStepOnce() async throws {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: true, engine: engine)
		defer { provider.stop() }

		// Google's first step: the account field alone.
		engine.continuation.yield(.ask(tab, request: 1, site: "accounts.example.com", field: .username, typed: ""))
		await engine.settle { engine.answers.count == 1 }
		let rows = try #require(engine.answers.last?.rows)
		engine.continuation.yield(.picked(tab, request: 1, row: rows[1].id))
		await engine.settle { engine.fills.count == 1 }
		#expect(engine.fills.last?.username == "grace")

		// The next step's password field takes focus: its password alone, without a pick.
		engine.continuation.yield(.focused(tab, request: 2, site: "accounts.example.com"))
		await engine.settle { engine.fills.count == 2 }
		#expect(engine.fills.count == 2)
		#expect(engine.fills.last?.request == 2)
		#expect(engine.fills.last?.username == "")
		#expect(engine.fills.last?.password == "test-only")

		// Once only.
		engine.continuation.yield(.focused(tab, request: 3, site: "accounts.example.com"))
		await engine.settle { false }
		#expect(engine.fills.count == 2)
	}

	@Test
	internal func aPickedAccountNeverFillsAnotherSite() async throws {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "accounts.example.com", field: .username, typed: ""))
		await engine.settle { engine.answers.count == 1 }
		let rows = try #require(engine.answers.last?.rows)
		engine.continuation.yield(.picked(tab, request: 1, row: rows[0].id))
		await engine.settle { engine.fills.count == 1 }

		engine.continuation.yield(.focused(tab, request: 2, site: "elsewhere.example.net"))
		await engine.settle { false }
		#expect(engine.fills.count == 1)
	}

	@Test
	internal func aClickOnThePasswordStepListsThePickedAccountFirst() async throws {
		let engine = Engine()
		let (provider, tab) = provider(source: .applePasswords, paired: true, engine: engine)
		defer { provider.stop() }

		engine.continuation.yield(.ask(tab, request: 1, site: "example.com", field: .username, typed: ""))
		await engine.settle { engine.answers.count == 1 }
		let rows = try #require(engine.answers.last?.rows)
		engine.continuation.yield(.picked(tab, request: 1, row: rows[1].id))
		await engine.settle { engine.fills.count == 1 }

		engine.continuation.yield(.ask(tab, request: 2, site: "example.com", field: .password, typed: nil))
		await engine.settle { engine.answers.count == 2 }
		#expect(engine.answers.last?.rows.map(\.title) == ["grace", "ada@example.com"])
	}

	@Test
	internal func theListShowsRowsInTheOrderTheArrowsReachThem() {
		// The engine's list for a field on Auto: a passkey, Arx's Apple Passwords rows, the saved
		// password Auto puts last, then the footer. The arrows step through it in this order.
		let passkey: BrowserAutofillItem = .init(id: 0, kind: .passkey, title: "ada")
		let apple1: BrowserAutofillItem = .init(id: 1, kind: .applePassword, title: "grace")
		let apple2: BrowserAutofillItem = .init(id: 2, kind: .applePassword, title: "linus")
		let saved: BrowserAutofillItem = .init(id: 3, kind: .password, title: "ada")
		let manage: BrowserAutofillItem = .init(id: 4, kind: .manage(.passwords), title: "Manage")
		let engine = [passkey, apple1, apple2, saved, manage]

		let shown = AutofillSuggestionList.entries(engine) + engine.filter(\.isAction)
		#expect(shown.map(\.id) == engine.map(\.id))
	}

	@Test
	internal func typingNarrowsTheAccountsBestMatchFirst() {
		let linus: PasswordsHelperLogin = .init(username: "Linus.Ada", site: "example.com")
		let all = [Self.ada, Self.grace, linus]

		#expect(ApplePasswordsAutofill.matching(all, typed: "") == all)
		#expect(ApplePasswordsAutofill.matching(all, typed: "  ") == all)
		#expect(ApplePasswordsAutofill.matching(all, typed: "ADA") == [Self.ada, linus])
		#expect(ApplePasswordsAutofill.matching(all, typed: "g") == [Self.grace])
		#expect(ApplePasswordsAutofill.matching(all, typed: "zed").isEmpty)

		// The account picked on the flow's previous step comes first.
		#expect(ApplePasswordsAutofill.matching(all, typed: "", first: "grace") == [Self.grace, Self.ada, linus])
		#expect(ApplePasswordsAutofill.matching(all, typed: "ada", first: "Linus.Ada") == [linus, Self.ada])
	}

	@Test
	internal func theApplePasswordsChoiceIsInBothPickers() {
		// Settings › General › Autofill and each profile's choice list every case.
		#expect(AutofillSource.allCases.contains(.applePasswords))
		#expect(!AutofillSource.applePasswords.title.isEmpty)
		#expect(AutofillSource.applePasswords.title != AutofillSource.auto.title)
	}
}
#endif
