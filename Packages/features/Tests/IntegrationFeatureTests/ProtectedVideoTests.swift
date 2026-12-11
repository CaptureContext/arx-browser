import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// Protected video (DEV-1519): Widevine, WebKit or Ask each time with "Don't ask again on this
/// website", each profile's choices, and the WebKit offer when Widevine can't play.
@Suite(.dependencies)
@MainActor
internal struct ProtectedVideoTests {
	private static let tab = BrowserCore.Tab.ID(rawValue: UUID(3))
	private static let netflix = URL(string: "https://www.netflix.com/watch/1")!

	/// What the fake engine was told.
	private final class Engine: @unchecked Sendable {
		let enabled = LockIsolated<[Bool]>([])
		let sites = LockIsolated<[(Profile.ID, URL?, BrowserWidevineSiteSetting)]>([])
		let commands = LockIsolated<[BrowserEngineClient.Command]>([])
		let moves = LockIsolated<[PageEngine]>([])
		let cdmReady: Bool

		init(cdmReady: Bool = true) {
			self.cdmReady = cdmReady
		}

		func allowed(_ url: URL) -> Bool {
			sites.value.contains { $0.1 == url && $0.2 == .allow }
		}
	}

	private static func state(_ mode: ProtectedVideoMode) -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.main.viewer.item.tab = organization.tabs[id: tab]
		state.settings.$webKitPages.withLock { $0 = .init() }
		state.settings.$protectedVideo.withLock { $0 = .init(mode: mode) }
		return state
	}

	private static func request(
		_ state: AppFeature.State,
		_ url: URL = netflix,
		profile: Profile.ID? = nil
	) -> ProtectedMediaRequest {
		.init(tabID: tab, profileID: profile ?? state.workspace.profiles[0].id, url: url, reason: .playbackFailed)
	}

	private static func store(
		_ state: AppFeature.State,
		_ engine: Engine,
		widevine isAvailable: Bool = true
	) -> TestStoreOf<AppFeature> {
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.pageEngines.engine = { _ in .chromium }
			$0.pageEngines.move = { _, page, _ in
				engine.moves.withValue { $0.append(page) }
				return true
			}
			$0.browserEngine.snapshot = { _ in .init(navigation: .init(url: netflix), revision: 1) }
			$0.browserEngine.command = { _, command in engine.commands.withValue { $0.append(command) } }
			$0.widevine = .init(
				isAvailable: { isAvailable },
				setEnabled: { enabled in
					engine.enabled.withValue { $0.append(enabled) }
					return enabled && engine.cdmReady
				},
				setSite: { profile, url, setting in
					engine.sites.withValue { $0.append((profile, url, setting)) }
					return true
				},
				clearSites: { _ in true }
			)
		}
		store.exhaustivity = .off
		return store
	}

	@Test
	internal func askEachTimeOffersBothAndRemembersTheSiteForItsProfile() async throws {
		let state = Self.state(.ask)
		let profile = state.workspace.profiles[0].id
		let engine = Engine()
		let store = Self.store(state, engine)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		#expect(store.state.webKitPrompt?.kind == .choose)

		await store.send(.webKitPrompt(.ui(.dontAskAgainChanged(true))))
		await store.send(.webKitPrompt(.ui(.widevineButtonTapped)))
		await store.receive(\.webKitPrompt.delegate.answered)
		await store.finish()

		#expect(store.state.webKitPrompt == nil)
		#expect(store.state.settings.protectedVideo[profile].sites == ["netflix.com": .widevine])
		#expect(engine.allowed(Self.netflix))
		#expect(engine.allowed(URL(string: "https://www.netflix.com")!))
		#expect(engine.commands.value == [.reload])
		#expect(engine.moves.value.isEmpty)
		// Nothing was listed or declined for WebKit.
		#expect(store.state.settings.webKitPages == .init())
	}

	@Test
	internal func aRememberedWebKitChoiceMovesThePageWithoutAsking() async throws {
		let state = Self.state(.ask)
		state.settings.$protectedVideo.withLock {
			$0.remember(.webKit, for: Self.netflix, profile: state.workspace.profiles[0].id)
		}
		let engine = Engine()
		let store = Self.store(state, engine)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		await store.finish()
		#expect(store.state.webKitPrompt == nil)
		#expect(engine.moves.value == [.webKit])
		#expect(engine.commands.value.isEmpty)
	}

	/// A one-time WebKit answer moves the page and remembers nothing.
	@Test
	internal func webKitWithoutDontAskAgainRemembersNothing() async throws {
		let state = Self.state(.ask)
		let engine = Engine()
		let store = Self.store(state, engine)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		await store.send(.webKitPrompt(.ui(.openInWebKitButtonTapped)))
		await store.receive(\.webKitPrompt.delegate.answered)
		await store.finish()
		#expect(store.state.settings.protectedVideo.profiles.isEmpty)
		#expect(engine.moves.value == [.webKit])
		#expect(store.state.settings.webKitPages == .init())
	}

	/// Stay on Page in the choice never declines the site, even with the box ticked.
	@Test
	internal func stayingDeclinesNothing() async throws {
		let state = Self.state(.ask)
		let store = Self.store(state, Engine())

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		await store.send(.webKitPrompt(.ui(.dontAskAgainChanged(true))))
		await store.send(.webKitPrompt(.ui(.stayButtonTapped)))
		await store.receive(\.webKitPrompt.delegate.answered)
		#expect(store.state.webKitPrompt == nil)
		#expect(store.state.settings.webKitPages.declinedSites.isEmpty)
		#expect(store.state.settings.protectedVideo.profiles.isEmpty)
	}

	@Test
	internal func widevineModePlaysWithoutAskingAndOffersWebKitWhenItStillFails() async throws {
		let state = Self.state(.widevine)
		let engine = Engine()
		let store = Self.store(state, engine)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		await store.finish()
		#expect(store.state.webKitPrompt == nil)
		#expect(engine.commands.value == [.reload])

		// The reloaded page failed again: no second reload, WebKit is offered.
		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		#expect(store.state.webKitPrompt?.kind == .offer)
		#expect(engine.commands.value == [.reload])
	}

	@Test
	internal func aMissingCDMOffersWebKit() async throws {
		let state = Self.state(.widevine)
		let engine = Engine(cdmReady: false)
		let store = Self.store(state, engine)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		await store.receive(\.webKitPages.widevineFailed)
		#expect(store.state.webKitPrompt?.kind == .offer)
		#expect(engine.commands.value.isEmpty)
	}

	/// Without Widevine (its flag off, or an engine without it), the old WebKit offer.
	@Test
	internal func withoutWidevineTheWebKitOfferIsUnchanged() async throws {
		let state = Self.state(.ask)
		let engine = Engine()
		let store = Self.store(state, engine, widevine: false)

		await store.send(.webKitPages(.protectedMediaRequested(Self.request(state))))
		#expect(store.state.webKitPrompt?.kind == .offer)
		await store.finish()
		#expect(engine.enabled.value.isEmpty)
		#expect(engine.sites.value.isEmpty)
	}

	/// A private window's profile isn't one of the person's: the old WebKit offer, nothing remembered.
	@Test
	internal func aPrivateWindowGetsTheWebKitOffer() async throws {
		let state = Self.state(.ask)
		let store = Self.store(state, Engine())
		let request = Self.request(state, profile: .init(rawValue: UUID(77)))

		await store.send(.webKitPages(.protectedMediaRequested(request)))
		#expect(store.state.webKitPrompt?.kind == .offer)
	}

	/// The engine hears the preferences: Widevine mode allows every site; WebKit mode with nothing
	/// remembered for Widevine removes the CDM.
	@Test
	internal func theEngineHearsThePreferences() async throws {
		let engine = Engine()
		let profile = Profile.ID(rawValue: UUID(1))
		let client = BrowserWidevineClient(
			isAvailable: { true },
			setEnabled: { enabled in
				engine.enabled.withValue { $0.append(enabled) }
				return true
			},
			setSite: { profile, url, setting in
				engine.sites.withValue { $0.append((profile, url, setting)) }
				return true
			},
			clearSites: { _ in true }
		)

		var preferences = ProtectedVideoPreferences(mode: .widevine)
		preferences.remember(.webKit, for: URL(string: "https://video.example")!, profile: profile)
		await WebKitPageRouting.applyWidevine(preferences, profiles: [profile], widevine: client)
		#expect(engine.enabled.value == [true])
		#expect(engine.sites.value.map(\.2) == [.allow, .block, .block])
		#expect(engine.sites.value.compactMap(\.1?.host) == ["video.example", "www.video.example"])

		engine.enabled.setValue([])
		engine.sites.setValue([])
		await WebKitPageRouting.applyWidevine(.init(mode: .ask), profiles: [profile], widevine: client)
		#expect(engine.enabled.value == [false])
		#expect(engine.sites.value.isEmpty)

		engine.enabled.setValue([])
		await WebKitPageRouting.applyWidevine(.init(mode: .ask), profiles: [profile], widevine: client, removesUnused: false)
		#expect(engine.enabled.value.isEmpty)
		#expect(engine.sites.value.map(\.2) == [.default])
	}

	@Test
	internal func settingsChangesAndRemovesASite() async throws {
		let profile = Profile.ID(rawValue: UUID(1))
		let state = SettingsFeature.State()
		state.$protectedVideo.withLock {
			$0 = .init()
			$0.remember(.webKit, for: Self.netflix, profile: profile)
		}
		let store = TestStore(initialState: state) { SettingsFeature() }
		store.exhaustivity = .off

		await store.send(.advanced(.ui(.protectedVideoMode(.ask))))
		#expect(store.state.protectedVideo.mode == .ask)
		await store.send(.advanced(.ui(.protectedVideoSite(profile, site: "netflix.com", .widevine))))
		#expect(store.state.protectedVideo[profile].sites == ["netflix.com": .widevine])
		// Changing a site nobody remembered adds nothing.
		await store.send(.advanced(.ui(.protectedVideoSite(profile, site: "video.example", .widevine))))
		#expect(store.state.protectedVideo[profile].sites == ["netflix.com": .widevine])
		await store.send(.advanced(.ui(.protectedVideoSite(profile, site: "netflix.com", nil))))
		#expect(store.state.protectedVideo.profiles.isEmpty)
	}
}
