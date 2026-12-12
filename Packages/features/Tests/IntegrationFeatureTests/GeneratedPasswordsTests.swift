// DEV-1531, DEV-1524: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
import PasswordsHelperClient
import SettingsFeature
import Testing
import _ComposableArchitecture

/// DEV-1531: the strong password Arx filled, shown to the person and never to agents. Fixtures only;
/// no real helper or password.
@MainActor
@Suite(.serialized)
internal struct GeneratedPasswordsTests {
	private nonisolated static let password: String = "fixture-abcdef-234567"

	@Test
	internal func aFilledPasswordNeverShowsInDescriptionsOrDumps() {
		let filled: GeneratedPassword = .init(tabID: .init(rawValue: UUID()), site: "example.com", password: Self.password)
		#expect(String(describing: filled) == "GeneratedPassword(<redacted>)")
		#expect(!String(reflecting: filled).contains(Self.password))
		#expect(!String(customDumping: filled).contains(Self.password))
		#expect(Mirror(reflecting: filled).children.isEmpty)
	}

	@Test
	internal func aPickedStrongPasswordIsKeptForThePersonAndNotInTheStore() async throws {
		let generated: GeneratedPasswords = .shared
		let organization = IntegrationFeatureTests().fixture()
		let tab = organization.tabs[0]
		defer { generated.forget(tab.id) }
		let store = Store(initialState: AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))) {
			AppFeature()
		}
		@Shared(.signInOverrides) var overrides: SignInOverrides
		$overrides.withLock { $0[tab.profileID].autofill = .applePasswords }

		let (events, continuation) = AsyncStream<BrowserSignInEvent>.makeStream()
		var client: BrowserEngineClient = .init(status: { .notIntegrated })
		client.signInEvents = { events }
		client.setSignInFieldKinds = { _, _ in true }
		let answers: LockIsolated<[[BrowserSignInRow]]> = .init([])
		client.answerSignIn = { _, _, rows in
			answers.withValue { $0.append(rows) }
			return true
		}
		let fills: LockIsolated<[String]> = .init([])
		client.fillSignIn = { _, _, _, password in
			fills.withValue { $0.append(password) }
			return true
		}
		let provider = withDependencies {
			$0.passwordsHelper = PasswordsHelperClient(
				state: { .paired },
				beginPairing: { () async throws(PasswordsHelperFailure) in },
				finishPairing: { _ async throws(PasswordsHelperFailure) in },
				logins: { _ async throws(PasswordsHelperFailure) in [] },
				password: { _, _ async throws(PasswordsHelperFailure) in throw .noResults },
				strongPassword: { _, _ async throws(PasswordsHelperFailure) in .init(password: Self.password, fromHelper: true) },
				disconnect: {}
			)
		} operation: {
			SignInProvider(store: store, client: client, window: { _ in nil })
		}
		provider.start()
		defer { provider.stop() }

		continuation.yield(.ask(tab.id, request: 7, site: "example.com", field: .newPassword(maxLength: nil), typed: nil))
		for _ in 0 ..< 200 where answers.value.isEmpty { await Task.yield() }
		let row = try #require(answers.value.first?.first)
		continuation.yield(.picked(tab.id, request: 7, row: row.id))
		// Wait on this test's own fill: other suites share the fixture's tab IDs and `GeneratedPasswords.shared`.
		for _ in 0 ..< 2000 where fills.value.isEmpty { await Task.yield() }

		#expect(fills.value == [Self.password])
		#expect(generated.current(tab.id)?.password == Self.password)
		// Agents read, snapshot and inventory through the store: the password is never there.
		#expect(!String(customDumping: store.state).contains(Self.password))
	}

	@Test
	internal func typingInThePasswordFieldForgetsItButTypingAUsernameDoesnt() {
		let generated: GeneratedPasswords = .init()
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID())
		generated.filled(.init(tabID: tabID, site: "example.com", password: Self.password), view: nil, client: .init(status: { .notIntegrated }))

		generated.asked(tabID, field: .username)
		generated.typed(in: tabID)
		#expect(generated.current(tabID) != nil)

		generated.asked(tabID, field: .newPassword(maxLength: nil))
		generated.typed(in: tabID)
		#expect(generated.current(tabID) == nil)
	}

	@Test
	internal func aSaveOfferTakesItOnceForTheSameTabAndHost() {
		var clock: ContinuousClock.Instant = .now
		let generated: GeneratedPasswords = .init(now: { clock })
		let tabID: BrowserCore.Tab.ID = .init(rawValue: UUID())
		generated.filled(.init(tabID: tabID, site: "localhost", password: Self.password), view: nil, client: .init(status: { .notIntegrated }))

		let elsewhere: BrowserPasswordSaveOffer = .init(tabID: tabID, token: 1, origin: "https://example.com", username: "ada", isUpdate: false)
		#expect(generated.take(for: elsewhere) == nil)
		let otherTab: BrowserPasswordSaveOffer = .init(tabID: .init(rawValue: UUID()), token: 2, origin: "http://localhost:3200", username: "ada", isUpdate: false)
		#expect(generated.take(for: otherTab) == nil)

		let offer: BrowserPasswordSaveOffer = .init(tabID: tabID, token: 3, origin: "http://localhost:3200", username: "ada", isUpdate: false)
		// Asking whether it holds one doesn't take it.
		#expect(!generated.holds(for: elsewhere))
		#expect(generated.holds(for: offer))
		#expect(generated.holds(for: offer))
		#expect(generated.take(for: offer)?.password == Self.password)
		#expect(!generated.holds(for: offer))
		#expect(generated.take(for: offer) == nil)

		// After the page changed, its form submitted, an offer that comes much later isn't its own.
		generated.filled(.init(tabID: tabID, site: "localhost", password: Self.password), view: nil, client: .init(status: { .notIntegrated }))
		generated.pageChanged(tabID)
		clock = clock.advanced(by: GeneratedPasswords.submitGrace + .seconds(1))
		#expect(generated.take(for: offer) == nil)
	}

	@Test
	internal func thePanelIsLeftOutOfScreenCaptureAndNeverTakesTheKeyboard() {
		let panel: GeneratedPasswordPanel = .init(content: NSView())
		#expect(panel.sharingType == .none)
		#expect(!panel.canBecomeKey)
		#expect(!panel.canBecomeMain)
	}

	@Test
	internal func onlyKeysThatEditTextCountAsEditing() throws {
		func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
			try #require(NSEvent.keyEvent(
				with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
				characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
			))
		}
		#expect(GeneratedPasswordReveal.edits(try key("a", code: 0)))
		#expect(GeneratedPasswordReveal.edits(try key("\u{7F}", code: 51)))
		#expect(GeneratedPasswordReveal.edits(try key("v", code: 9, modifiers: .command)))
		#expect(!GeneratedPasswordReveal.edits(try key("c", code: 8, modifiers: .command)))
		#expect(!GeneratedPasswordReveal.edits(try key("\t", code: 48)))
		#expect(!GeneratedPasswordReveal.edits(try key("\r", code: 36)))
	}

	@Test
	internal func theModelMasksUntilShown() {
		let model: GeneratedPasswordModel = .init()
		model.show(Self.password)
		#expect(model.shown == String(repeating: "•", count: Self.password.count))
		model.toggle()
		#expect(model.shown == Self.password)
		model.clear()
		#expect(!model.shown.contains("fixture"))
	}
}
#endif
