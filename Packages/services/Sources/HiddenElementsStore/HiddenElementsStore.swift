import BrowserCore
import ElementPicker
import Foundation

/// Each profile's hidden elements (DEV-1019): the `site##selector` lines Hide Element saved,
/// one small JSON file per profile, `<directory>/<profile UUID>.json`. Profiles are sandboxes:
/// a profile's lines hide only on its own pages, and nothing reads another's. Private profiles
/// keep none.
///
/// Lines are read once a profile's are first needed and kept in memory; writes go to a
/// background queue in order, each file replaced whole. Both engines read the lines through
/// ``sites(for:)`` and hear about changes through ``observe(_:)``.
@MainActor
public final class HiddenElementsStore {
	/// What a profile's file holds.
	internal struct File: Codable, Equatable {
		internal var version: Int = 1
		internal var lines: [String] = []

		/// The profile's lines from uBlock Origin's My filters, which Hide Element saved to before
		/// it had its own store, came over (once, DEV-1019).
		internal var convertedFromMyFilters: Bool = false
	}

	private let directory: URL?
	private let queue: DispatchQueue = .init(label: "dev.capturecontext.arx.hidden-elements", qos: .utility)
	private var files: [Profile.ID: File] = [:]
	private var privateProfiles: Set<Profile.ID> = []
	private var observers: [UUID: @MainActor (Profile.ID) -> Void] = [:]

	/// Keeps the lines in `directory`; nil keeps them in memory only, as a headless run does.
	public init(directory: URL?) {
		self.directory = directory
	}

	/// The most lines a profile keeps, and the longest line; more is refused.
	public static let maximumLines: Int = 4_096

	// MARK: - Reading

	/// The profile's lines, in the order they were saved.
	public func lines(for profile: Profile.ID) -> [String] {
		file(profile).lines
	}

	/// The profile's lines by site, for the hidden-elements sheet.
	public func sites(for profile: Profile.ID) -> [String: [String]] {
		HiddenElementStyles.sites(from: lines(for: profile))
	}

	/// The lines that hide on `site` and on its parent domains, as the site menu and Hide
	/// Element's list show them.
	public func lines(
		for profile: Profile.ID,
		site: String
	) -> [String] {
		let sites = self.sites(for: profile)
		var names: [String] = []
		var name = site.lowercased()
		while !name.isEmpty {
			names.append(name)
			guard !name.hasPrefix("["), let dot = name.firstIndex(of: ".") else { break }
			name = String(name[name.index(after: dot)...])
		}
		return lines(for: profile).filter { line in
			guard let range = line.range(of: "##") else { return false }
			let lineSite = line[..<range.lowerBound].lowercased()
			return names.contains(lineSite) && sites[lineSite] != nil
		}
	}

	// MARK: - Writing

	/// Adds `line`, a `site##selector` line with a plain selector, to the profile's lines. True
	/// when it's there afterwards, already or now; false for a private profile, a line that
	/// isn't one, or a full store.
	@discardableResult
	public func add(
		_ line: String,
		to profile: Profile.ID
	) -> Bool {
		guard
			!privateProfiles.contains(profile),
			Self.isValid(line)
		else { return false }

		var file = self.file(profile)
		if file.lines.contains(line) { return true }
		guard file.lines.count < Self.maximumLines else { return false }

		file.lines.append(line)
		store(file, for: profile)
		return true
	}

	/// Takes `line` out of the profile's lines. True when it isn't there afterwards.
	@discardableResult
	public func remove(
		_ line: String,
		from profile: Profile.ID
	) -> Bool {
		var file = self.file(profile)
		guard file.lines.contains(line) else { return true }

		file.lines.removeAll { $0 == line }
		store(file, for: profile)
		return true
	}

	/// Whether the profile's lines from uBlock Origin's My filters came over already.
	public func hasConvertedFromMyFilters(_ profile: Profile.ID) -> Bool {
		privateProfiles.contains(profile) || file(profile).convertedFromMyFilters
	}

	/// Brings the profile's lines from uBlock Origin's My filters over, once: the plain
	/// `site##selector` lines among `lines`, after any the profile has. Returns those that came.
	@discardableResult
	public func convertFromMyFilters(
		_ lines: [String],
		for profile: Profile.ID
	) -> [String] {
		guard !hasConvertedFromMyFilters(profile) else { return [] }

		var file = self.file(profile)
		var added: [String] = []
		for line in lines where Self.isValid(line) && !file.lines.contains(line) && file.lines.count < Self.maximumLines {
			file.lines.append(line)
			added.append(line)
		}
		file.convertedFromMyFilters = true
		store(file, for: profile)
		return added
	}

	/// A private profile: it keeps no lines and takes none.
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

	/// Calls `handler` with a profile whose lines changed. Keep the token to keep observing.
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

	/// A `site##selector` line with a site and a plain selector, as Hide Element saves.
	public static func isValid(_ line: String) -> Bool {
		guard
			let range = line.range(of: "##"),
			range.lowerBound != line.startIndex,
			ElementPicker.selector(of: line) != nil
		else { return false }

		let site = line[..<range.lowerBound]
		return !site.contains(where: { $0.isWhitespace || $0 == "#" || $0 == "," || $0 == "~" })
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

		file.lines = file.lines.filter(Self.isValid)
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
