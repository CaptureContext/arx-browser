import BrowserCore
import ElementPicker
import Foundation

/// Each profile's Boosts (DEV-545, DEV-1555): one ``Boost`` per site, the person's own style
/// overrides there, in one small JSON file per profile, `<directory>/<profile UUID>.json`.
/// Profiles are sandboxes: a profile's Boosts apply only on its own pages, and nothing reads
/// another's. Private profiles keep none.
///
/// Boosts are read once a profile's are first needed and kept in memory; writes go to a
/// background queue in order, each file replaced whole. Both engines read them through
/// ``boosts(for:)`` and hear about changes through ``observe(_:)``. Today a Boost holds element
/// background factors for transparent pages; later overrides join ``Boost`` and its file
/// unchanged here.
@MainActor
public final class BoostsStore {
	/// What a profile's file holds.
	internal struct File: Codable, Equatable {
		internal var version: Int = 1
		internal var boosts: [Boost] = []
	}

	private let directory: URL?
	private let queue: DispatchQueue = .init(label: "dev.capturecontext.arx.boosts", qos: .utility)
	private var files: [Profile.ID: File] = [:]
	private var privateProfiles: Set<Profile.ID> = []
	private var observers: [UUID: @MainActor (Profile.ID) -> Void] = [:]

	/// Keeps the Boosts in `directory`; nil keeps them in memory only, as a headless run does.
	public init(directory: URL?) {
		self.directory = directory
	}

	/// The most element overrides a profile keeps; more is refused.
	public static let maximumElements: Int = 4_096

	// MARK: - Reading

	/// The profile's Boosts by site.
	public func boosts(for profile: Profile.ID) -> [String: Boost] {
		Dictionary(file(profile).boosts.map { ($0.site, $0) }, uniquingKeysWith: { first, _ in first })
	}

	/// The element overrides that apply on `site`: its parent domains' and its own, each with
	/// the site it was saved for, as Hide Element's list shows them.
	public func elements(
		for profile: Profile.ID,
		site: String
	) -> [(site: String, element: Boost.ElementStyle)] {
		let boosts = self.boosts(for: profile)
		var names: [String] = []
		var name = site.lowercased()
		while !name.isEmpty {
			names.append(name)
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }
			name = String(name[name.index(after: dot)...])
		}
		return names.reversed().flatMap { name in
			(boosts[name]?.elements ?? []).filter { !$0.isEmpty }.map { (site: name, element: $0) }
		}
	}

	// MARK: - Writing

	/// Sets the background factor of the elements `selector` finds on `site`, 0 to 1; nil takes
	/// the override away. True when the profile holds it afterwards; false for a private profile,
	/// a selector or site that isn't one, or a full store.
	@discardableResult
	public func setTransparentFactor(
		_ factor: Double?,
		selector: String,
		site: String,
		in profile: Profile.ID
	) -> Bool {
		update(selector: selector, site: site, in: profile) { element in
			element.transparentFactor = factor.map { min(max($0.isFinite ? $0 : 1, 0), 1) }
		}
	}

	/// The page look the profile keeps for `site` itself, nil for Default (DEV-1562).
	public func look(
		for profile: Profile.ID,
		site: String
	) -> Boost.Look? {
		boosts(for: profile)[site.lowercased()]?.look
	}

	/// The Transparency the profile keeps for `site` itself, nil for Default (DEV-1562).
	public func transparency(
		for profile: Profile.ID,
		site: String
	) -> Boost.Transparency? {
		boosts(for: profile)[site.lowercased()]?.transparency
	}

	/// The profile's sites that have a page look, each with its look.
	public func looks(in profile: Profile.ID) -> [String: Boost.Look] {
		var looks: [String: Boost.Look] = [:]
		for boost in file(profile).boosts {
			looks[boost.site] = boost.look
		}
		return looks
	}

	/// The profile's sites that have a Transparency of their own, each with it.
	public func transparencies(in profile: Profile.ID) -> [String: Boost.Transparency] {
		var sites: [String: Boost.Transparency] = [:]
		for boost in file(profile).boosts {
			sites[boost.site] = boost.transparency
		}
		return sites
	}

	/// Every profile's sites that have a page look, from the files on disk and in memory. Reads
	/// each profile's file once.
	public func looksByProfile() -> [Profile.ID: [String: Boost.Look]] {
		byProfile(looks(in:))
	}

	/// Every profile's sites that have a Transparency of their own, as ``looksByProfile()``.
	public func transparenciesByProfile() -> [Profile.ID: [String: Boost.Transparency]] {
		byProfile(transparencies(in:))
	}

	private func byProfile<Value>(_ kept: (Profile.ID) -> [String: Value]) -> [Profile.ID: [String: Value]] {
		var profiles = Set(files.keys)
		if let directory, let names = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
			for file in names where file.pathExtension == "json" {
				if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) { profiles.insert(.init(rawValue: id)) }
			}
		}
		var sites: [Profile.ID: [String: Value]] = [:]
		for profile in profiles where !privateProfiles.contains(profile) {
			let kept = kept(profile)
			if !kept.isEmpty { sites[profile] = kept }
		}
		return sites
	}

	/// Sets the page look of `site`, nil for Default. True when the profile holds it
	/// afterwards; false for a private profile or a site Hide Element can't name.
	@discardableResult
	public func setLook(
		_ look: Boost.Look?,
		site: String,
		in profile: Profile.ID
	) -> Bool {
		setAppearance(site: site, in: profile) { $0.look = look }
	}

	/// Sets the Transparency of `site`, nil for Default. True and false as ``setLook(_:site:in:)``.
	@discardableResult
	public func setTransparency(
		_ transparency: Boost.Transparency?,
		site: String,
		in profile: Profile.ID
	) -> Bool {
		setAppearance(site: site, in: profile) { $0.transparency = transparency }
	}

	private func setAppearance(
		site: String,
		in profile: Profile.ID,
		_ change: (inout Boost) -> Void
	) -> Bool {
		let site = site.lowercased()
		guard
			!privateProfiles.contains(profile),
			ElementPicker.filter(site: site, selector: "html") != nil
		else { return false }

		var file = self.file(profile)
		var boost = file.boosts.first { $0.site == site } ?? .init(site: site)
		change(&boost)
		file.boosts.removeAll { $0.site == site && boost.isEmpty }
		if let index = file.boosts.firstIndex(where: { $0.site == site }) {
			file.boosts[index] = boost
		} else if !boost.isEmpty {
			file.boosts.append(boost)
		}
		guard file != self.file(profile) else { return true }

		store(file, for: profile)
		return true
	}

	/// Takes every override for `selector` on `site` away. True when none is left.
	@discardableResult
	public func remove(
		selector: String,
		site: String,
		from profile: Profile.ID
	) -> Bool {
		var file = self.file(profile)
		let site = site.lowercased()
		guard let index = file.boosts.firstIndex(where: { $0.site == site }) else { return true }

		file.boosts[index].elements.removeAll { $0.selector == selector }
		if file.boosts[index].isEmpty { file.boosts.remove(at: index) }
		store(file, for: profile)
		return true
	}

	/// A private profile: it keeps no Boosts and takes none.
	public func setPrivate(_ profile: Profile.ID) {
		privateProfiles.insert(profile)
	}

	/// At launch: forgets the files of profiles that are gone.
	public func retain(_ profiles: Set<Profile.ID>) {
		guard let directory else { return }

		queue.async {
			let manager = FileManager.default
			let names = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
			for file in names where file.pathExtension == "json" {
				let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
				guard id.map({ !profiles.contains(.init(rawValue: $0)) }) ?? false else { continue }
				try? manager.removeItem(at: file)
			}
		}
	}

	/// Waits for every write so far, as the app quits.
	public func flush() {
		queue.sync {}
	}

	// MARK: - Observing

	/// Calls `handler` with a profile whose Boosts changed. Keep the token to keep observing.
	public func observe(_ handler: @escaping @MainActor (Profile.ID) -> Void) -> Observation {
		let id = UUID()
		observers[id] = handler
		return Observation { [weak self] in
			MainActor.assumeIsolated { _ = self?.observers.removeValue(forKey: id) }
		}
	}

	/// Stops observing when it goes, or when cancelled.
	public final class Observation: @unchecked Sendable {
		private var onCancel: (() -> Void)?

		internal init(_ onCancel: @escaping () -> Void) {
			self.onCancel = onCancel
		}

		public func cancel() {
			onCancel?()
			onCancel = nil
		}

		deinit {
			onCancel?()
		}
	}

	// MARK: - Helpers

	/// Whether `site` and `selector` can carry an override: a site as Hide Element names one and a
	/// plain selector.
	public static func isValid(
		selector: String,
		site: String
	) -> Bool {
		ElementPicker.filter(site: site, selector: selector) != nil
	}

	private func update(
		selector: String,
		site: String,
		in profile: Profile.ID,
		_ change: (inout Boost.ElementStyle) -> Void
	) -> Bool {
		let site = site.lowercased()
		guard
			!privateProfiles.contains(profile),
			Self.isValid(selector: selector, site: site)
		else { return false }

		var file = self.file(profile)
		let index = file.boosts.firstIndex { $0.site == site } ?? {
			file.boosts.append(.init(site: site))
			return file.boosts.count - 1
		}()
		var boost = file.boosts[index]
		var element = boost.elements.first { $0.selector == selector } ?? .init(selector: selector)
		let isNew = !boost.elements.contains { $0.selector == selector }
		if isNew, file.boosts.reduce(0, { $0 + $1.elements.count }) >= Self.maximumElements { return false }

		change(&element)
		if isNew {
			boost.elements.append(element)
		} else if let position = boost.elements.firstIndex(where: { $0.selector == selector }) {
			boost.elements[position] = element
		}
		boost.elements.removeAll(where: \.isEmpty)
		if boost.isEmpty {
			file.boosts.remove(at: index)
		} else {
			file.boosts[index] = boost
		}
		guard file != self.file(profile) else { return true }

		store(file, for: profile)
		return true
	}

	private func file(_ profile: Profile.ID) -> File {
		if privateProfiles.contains(profile) { return .init() }
		if let file = files[profile] { return file }

		let file = read(profile) ?? .init()
		files[profile] = file
		return file
	}

	private func read(_ profile: Profile.ID) -> File? {
		guard
			let url = url(profile),
			let data = try? Data(contentsOf: url),
			var file = try? JSONDecoder().decode(File.self, from: data)
		else { return nil }

		file.boosts = file.boosts.compactMap { boost in
			var boost = boost
			boost.site = boost.site.lowercased()
			boost.elements = boost.elements.filter { !$0.isEmpty && Self.isValid(selector: $0.selector, site: boost.site) }
			return boost.isEmpty ? nil : boost
		}
		return file
	}

	private func store(
		_ file: File,
		for profile: Profile.ID
	) {
		files[profile] = file
		if let url = url(profile), let data = try? JSONEncoder.sorted.encode(file) {
			queue.async {
				try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
				try? data.write(to: url, options: [.atomic])
			}
		}
		for observer in observers.values { observer(profile) }
	}

	private func url(_ profile: Profile.ID) -> URL? {
		directory?.appendingPathComponent("\(profile.rawValue.uuidString.lowercased()).json")
	}
}

extension JSONEncoder {
	fileprivate static var sorted: JSONEncoder {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
		return encoder
	}
}
