import BrowserCore
import Foundation

/// Each profile's zoom levels for WebKit pages (DEV-1360): the same per-site zoom and default
/// zoom Chromium tabs keep in the profile's site settings, read once a WebKit page needs them,
/// read again whenever they change, and written when a WebKit page zooms.
///
/// A private profile has no site settings. As Chrome's private windows do, it starts from the
/// ordinary profile that opened it, and keeps its own changes in memory until it's released.
@MainActor
internal final class WebKitSiteZoom {
	/// A profile's zoom levels: the default, and each host's own.
	internal struct Levels: Equatable {
		internal var defaultFactor: Double
		internal var hosts: [String: Double]

		internal init(_ settings: SiteSettings) {
			self.defaultFactor = settings.defaultZoom
			self.hosts = Dictionary(settings.zoom.map { ($0.host, $0.factor) }, uniquingKeysWith: { first, _ in first })
		}

		internal func factor(for host: String?) -> Double {
			host.flatMap { hosts[$0] } ?? defaultFactor
		}
	}

	/// Reads a profile's site settings; nil when it has none, or they can't be read.
	private let read: @MainActor (Profile.ID) async -> SiteSettings?

	/// Writes one change and returns the profile's site settings after it; nil when it failed.
	private let write: @MainActor (Profile.ID, SiteSettingsEdit) async -> SiteSettings?

	/// Profiles whose site settings changed, from anywhere.
	private let changes: @MainActor () -> AsyncStream<Profile.ID>

	private var levels: [Profile.ID: Levels] = [:]
	private var reading: Set<Profile.ID> = []

	/// Profiles whose settings changed while being read: they're read again.
	private var changedWhileReading: Set<Profile.ID> = []

	/// Profiles whose read was set aside for overlapping a write: they're read again after it.
	private var readsAfterWrites: Set<Profile.ID> = []

	/// Each profile's writes, counted from launch: a read that started before the latest write
	/// may carry the levels from before it, and is read again.
	private var writeSerials: [Profile.ID: Int] = [:]

	/// What the writes still in flight set, by host (nil: back to the default). They win over
	/// the levels last read until the last of them has finished.
	private var pending: [Profile.ID: [String: Double?]] = [:]
	private var pendingCounts: [Profile.ID: Int] = [:]

	/// The last write each profile started; the next waits for it, so they land in order.
	private var lastWrite: [Profile.ID: Task<Void, Never>] = [:]

	/// Private profiles' own levels by host (nil: back to the default), over their opener's.
	private var privateHosts: [Profile.ID: [String: Double?]] = [:]
	private var observation: Task<Void, Never>?

	/// A profile's levels arrived or changed: its pages, and those of the private windows it
	/// opened, apply them again.
	internal var onChange: @MainActor (Profile.ID) -> Void = { _ in }

	internal init(
		read: @escaping @MainActor (Profile.ID) async -> SiteSettings?,
		write: @escaping @MainActor (Profile.ID, SiteSettingsEdit) async -> SiteSettings?,
		changes: @escaping @MainActor () -> AsyncStream<Profile.ID>
	) {
		self.read = read
		self.write = write
		self.changes = changes
	}

	deinit {
		observation?.cancel()
	}

	/// The host whose zoom a page at `url` follows: an http(s) address's. Nil for any other page,
	/// which takes the default.
	internal static func host(of url: URL) -> String? {
		guard
			let scheme = url.scheme?.lowercased(),
			["http", "https"].contains(scheme)
		else { return nil }

		return SiteSettings.zoomHost(url.absoluteString)
	}

	/// The zoom a page at `url` has in `profile`: its host's, or the default. Nil until the
	/// profile's levels are read, and for a profile whose site settings can't be read.
	///
	/// - Parameter opener: The ordinary profile that opened `profile`, for a private one.
	internal func factor(
		_ profile: Profile.ID,
		opener: Profile.ID? = nil,
		for url: URL
	) -> Double? {
		let host = Self.host(of: url)
		guard let opener else { return ordinaryFactor(profile, host: host) }

		if let host, let own = privateHosts[profile]?[host] {
			return own ?? defaultFactor(opener)
		}
		return ordinaryFactor(opener, host: host)
	}

	/// The profile's default zoom; nil until it's read.
	internal func defaultFactor(_ profile: Profile.ID) -> Double? {
		guard let levels = levels[profile] else {
			load(profile)
			return nil
		}
		return levels.defaultFactor
	}

	private func ordinaryFactor(
		_ profile: Profile.ID,
		host: String?
	) -> Double? {
		guard let levels = levels[profile] else {
			load(profile)
			return nil
		}
		if let host, let own = pending[profile]?[host] {
			return own ?? levels.defaultFactor
		}
		return levels.factor(for: host)
	}

	/// Remembers a page's zoom for its site: `factor`, or the default with nil. A private
	/// profile keeps it in memory; an ordinary one writes it to its site settings, where
	/// Chromium tabs and Settings › Site Settings see it.
	internal func set(
		_ factor: Double?,
		for url: URL,
		in profile: Profile.ID,
		isPrivate: Bool = false
	) async {
		guard let host = Self.host(of: url) else { return }

		if isPrivate {
			privateHosts[profile, default: [:]][host] = .some(factor)
			onChange(profile)
			return
		}

		// The profile's default, as Chromium stores it: a host at the default has no level.
		let stored = factor.flatMap { factor in
			levels[profile].map { SiteSettings.sameZoom(factor, $0.defaultFactor) } == true ? nil : factor
		}
		pending[profile, default: [:]][host] = .some(stored)
		pendingCounts[profile, default: 0] += 1
		writeSerials[profile, default: 0] += 1
		let previous = lastWrite[profile]
		let task = Task { [weak self, write] in
			await previous?.value
			let settings = await write(profile, .setZoom(host: host, factor: stored))
			self?.wrote(settings, in: profile)
		}
		lastWrite[profile] = task
		await task.value
	}

	private func wrote(
		_ settings: SiteSettings?,
		in profile: Profile.ID
	) {
		let remaining = (pendingCounts[profile] ?? 1) - 1
		pendingCounts[profile] = remaining > 0 ? remaining : nil
		if let settings { accept(settings, in: profile) }
		guard remaining <= 0 else { return }

		pending[profile] = nil
		lastWrite[profile] = nil

		// The pages show what the writes left, and a failed write's page returns to the stored
		// level. A failed write may have left the levels as they were, and a read set aside for a
		// write may have brought other changes: both are read again.
		let readsAgain = settings == nil || readsAfterWrites.remove(profile) != nil
		onChange(profile)
		if readsAgain { reload(profile) }
	}

	/// Settings another part of the app just changed, such as the site menu's Reset Zoom: they
	/// apply at once, without waiting for the change to be read again.
	internal func update(
		_ settings: SiteSettings,
		in profile: Profile.ID
	) {
		guard levels[profile] != nil else { return }

		accept(settings, in: profile)
		onChange(profile)
	}

	private func accept(
		_ settings: SiteSettings,
		in profile: Profile.ID
	) {
		levels[profile] = .init(settings)
	}

	/// A private profile's window closed: its own levels go with it.
	internal func endPrivateProfile(_ profile: Profile.ID) {
		privateHosts[profile] = nil
	}

	private func observe() {
		guard observation == nil else { return }

		let stream = changes()
		observation = Task { [weak self] in
			for await profile in stream {
				guard let self, self.levels[profile] != nil || self.reading.contains(profile) else { continue }
				self.reload(profile)
			}
		}
	}

	/// Reads a profile's levels for the first time; asking again while they're read waits for
	/// the same read.
	private func load(_ profile: Profile.ID) {
		observe()
		guard !reading.contains(profile) else { return }

		reload(profile)
	}

	private func reload(_ profile: Profile.ID) {
		guard reading.insert(profile).inserted else {
			changedWhileReading.insert(profile)
			return
		}
		let serial = writeSerials[profile, default: 0]
		let overlapsWrite = pendingCounts[profile] != nil
		Task { [weak self, read] in
			let settings = await read(profile)
			guard let self else { return }
			self.reading.remove(profile)

			// A read that overlapped a write may hold the levels from before it: the writes' own
			// results bring the newer ones, and once they're done the levels are read again.
			let changedAgain = self.changedWhileReading.remove(profile) != nil
			if overlapsWrite || self.writeSerials[profile, default: 0] != serial || self.pendingCounts[profile] != nil {
				if self.pendingCounts[profile] == nil {
					self.reload(profile)
				} else {
					self.readsAfterWrites.insert(profile)
				}
				return
			}
			if changedAgain { self.reload(profile) }

			// A profile whose site settings can't be read keeps its pages' own zoom.
			guard let settings else { return }
			let next = Levels(settings)
			guard next != self.levels[profile] else { return }
			self.levels[profile] = next
			self.onChange(profile)
		}
	}
}
