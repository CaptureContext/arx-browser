import BrowserCore
import Foundation
import Testing

@testable import WebKitBrowserEngine

/// WebKit pages' zoom levels (DEV-1360): read from the profile's site settings, written in order,
/// and never overtaken by a read older than a write.
@Suite(.serialized)
@MainActor
internal struct WebKitSiteZoomTests {
	private let profile: Profile.ID = .init(rawValue: UUID())
	private let page: URL = URL(string: "https://www.example.com/a")!

	@Test
	internal func onlyWebPagesHaveAHost() {
		#expect(WebKitSiteZoom.host(of: URL(string: "https://WWW.Example.com:8443/a")!) == "www.example.com")
		#expect(WebKitSiteZoom.host(of: URL(string: "http://127.0.0.1:8080/")!) == "127.0.0.1")
		#expect(WebKitSiteZoom.host(of: URL(string: "about:blank")!) == nil)
		#expect(WebKitSiteZoom.host(of: URL(string: "data:text/html,x")!) == nil)
		#expect(WebKitSiteZoom.host(of: URL(string: "file:///tmp/a.html")!) == nil)
	}

	@Test
	internal func levelsAreReadOnceAndAPageWithoutAHostTakesTheDefault() async throws {
		let store = Store(settings: .init(defaultZoom: 1.1, zoom: [.init(host: "www.example.com", factor: 2)]))
		let zoom = store.zoom()

		#expect(zoom.factor(profile, for: page) == nil)
		try await wait { zoom.factor(profile, for: page) == 2 }
		#expect(zoom.factor(profile, for: URL(string: "https://other.example/")!) == 1.1)
		#expect(zoom.factor(profile, for: URL(string: "about:blank")!) == 1.1)
		#expect(store.reads == 1)
		#expect(store.changedProfiles == [profile])
	}

	@Test
	internal func writesLandInOrderAndAnOlderReadDoesntUndoThem() async throws {
		let store = Store(settings: .init())
		let zoom = store.zoom()
		_ = zoom.factor(profile, for: page)
		try await wait { zoom.factor(profile, for: page) == 1 }

		store.writeDelay = .milliseconds(100)
		store.readDelay = .milliseconds(30)
		store.changedProfiles = []
		let first = Task { await zoom.set(1.1, for: page, in: profile) }
		let second = Task { await zoom.set(1.25, for: page, in: profile) }
		try await Task.sleep(for: .milliseconds(10))

		// Pending writes win, and a change read meanwhile, from before them, is read again.
		#expect(zoom.factor(profile, for: page) == 1.25)
		store.announceChange(profile)
		try await Task.sleep(for: .milliseconds(50))
		#expect(zoom.factor(profile, for: page) == 1.25)

		await first.value
		await second.value
		#expect(store.edits == [.setZoom(host: "www.example.com", factor: 1.1), .setZoom(host: "www.example.com", factor: 1.25)])
		try await wait { zoom.factor(profile, for: page) == 1.25 && store.settings.zoom(for: "www.example.com") == 1.25 }

		// Open pages hear of it once the writes are done, though the read set aside finds nothing new.
		#expect(store.changedProfiles == [profile])
	}

	@Test
	internal func theDefaultIsStoredAsNoLevel() async throws {
		let store = Store(settings: .init(defaultZoom: 1.5, zoom: [.init(host: "www.example.com", factor: 2)]))
		let zoom = store.zoom()
		_ = zoom.factor(profile, for: page)
		try await wait { zoom.factor(profile, for: page) == 2 }

		await zoom.set(1.5, for: page, in: profile)
		#expect(store.edits == [.setZoom(host: "www.example.com", factor: nil)])
		#expect(zoom.factor(profile, for: page) == 1.5)
	}

	@Test
	internal func aFailedWriteReadsTheLevelsAgain() async throws {
		let store = Store(settings: .init(zoom: [.init(host: "www.example.com", factor: 2)]))
		let zoom = store.zoom()
		_ = zoom.factor(profile, for: page)
		try await wait { zoom.factor(profile, for: page) == 2 }

		store.failsWrites = true
		store.changedProfiles = []
		await zoom.set(3, for: page, in: profile)
		try await wait { store.reads == 2 }

		// The page that zoomed returns to the stored level.
		#expect(store.changedProfiles == [profile])
		#expect(zoom.factor(profile, for: page) == 2)
	}

	@Test
	internal func aPrivateProfileStartsFromItsOpenerAndForgetsItsOwnLevels() async throws {
		let store = Store(settings: .init(defaultZoom: 1.1, zoom: [.init(host: "www.example.com", factor: 2)]))
		let zoom = store.zoom()
		let privateProfile = Profile.ID(rawValue: UUID())
		_ = zoom.factor(privateProfile, opener: profile, for: page)
		try await wait { zoom.factor(privateProfile, opener: profile, for: page) == 2 }

		await zoom.set(3, for: page, in: privateProfile, isPrivate: true)
		#expect(zoom.factor(privateProfile, opener: profile, for: page) == 3)
		await zoom.set(nil, for: page, in: privateProfile, isPrivate: true)
		#expect(zoom.factor(privateProfile, opener: profile, for: page) == 1.1)
		#expect(zoom.factor(profile, for: page) == 2)
		#expect(store.edits.isEmpty)

		zoom.endPrivateProfile(privateProfile)
		#expect(zoom.factor(privateProfile, opener: profile, for: page) == 2)
	}

	private func wait(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 200 where !condition() {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(condition())
	}
}

/// One profile's site settings, with slow reads and writes when a test asks.
@MainActor
private final class Store {
	internal var settings: SiteSettings
	internal var reads: Int = 0
	internal var edits: [SiteSettingsEdit] = []
	internal var changedProfiles: [Profile.ID] = []
	internal var readDelay: Duration?
	internal var writeDelay: Duration?
	internal var failsWrites: Bool = false
	private var observers: [AsyncStream<Profile.ID>.Continuation] = []

	internal init(settings: SiteSettings) {
		self.settings = settings
	}

	internal func zoom() -> WebKitSiteZoom {
		let zoom = WebKitSiteZoom(
			read: { [weak self] _ in
				guard let self else { return nil }
				self.reads += 1
				let settings = self.settings
				if let delay = self.readDelay { try? await Task.sleep(for: delay) }
				return settings
			},
			write: { [weak self] _, edit in
				guard let self else { return nil }
				if let delay = self.writeDelay { try? await Task.sleep(for: delay) }
				guard !self.failsWrites else { return nil }
				self.edits.append(edit)
				if case let .setZoom(host?, factor) = edit {
					self.settings.zoom = self.settings.zoom.filter { $0.host != host }
					+ (factor.map { [SiteZoom(host: host, factor: $0)] } ?? [])
				}
				return self.settings
			},
			changes: { [weak self] in
				let (stream, continuation) = AsyncStream<Profile.ID>.makeStream()
				self?.observers.append(continuation)
				return stream
			}
		)
		zoom.onChange = { [weak self] profile in self?.changedProfiles.append(profile) }
		return zoom
	}

	internal func announceChange(_ profile: Profile.ID) {
		for observer in observers { observer.yield(profile) }
	}
}
