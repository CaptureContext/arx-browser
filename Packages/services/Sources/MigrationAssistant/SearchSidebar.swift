import CryptoKit
import Foundation

/// The Codable records in Office Commun’s Search, Sources/Search at revision
/// 258ef5bfd05bcf4040fef0c6c258e0f8a5ee3333. Only profile and space indexes can
/// supply a suffix for a file name, and those suffixes must decode as UUIDs.
internal enum SearchSidebar {
	internal static let browser: MigrationUnsupportedBrowser = .init(
		id: MigrationSource.ID.search.rawValue,
		name: "Search",
		applicationIdentifier: "com.officecommun.search"
	)

	private static let personalID: String = "00000000-0000-0000-0000-0000000000A1"
	private static let firstSpaceID: String = "00000000-0000-0000-0000-000000000001"

	internal static func isInstalled(in support: URL) -> Bool {
		let root = support.appending(path: browser.name, directoryHint: .isDirectory)
		return FileManager.default.fileExists(atPath: root.path(percentEncoded: false))
	}

	internal static func adapter(in support: URL) -> MigrationSourceAdapter? {
		let root = support.appending(path: browser.name, directoryHint: .isDirectory)
		guard isInstalled(in: support) else { return nil }

		// Discovery uses metadata alone, even if the indexes are missing or malformed.
		let names: [String] = [
			"profiles.json", "spaces.json", "pins.json", "pin-folders.json", "bookmarks.json", "session.json",
		]
		guard let lastUsed = names.compactMap({ name in
			MigrationBrowserSources.modificationDate(of: root.appending(path: name))
		}).max() else { return nil }

		let source: MigrationSource = .init(
			id: .search,
			kind: .externalBrowser,
			name: browser.name,
			categories: [.favorites, .bookmarks, .openTabs],
			preservesOrganization: true,
			applicationIdentifier: browser.applicationIdentifier,
			lastUsed: lastUsed
		)
		return .init(source: source) {
			try snapshot(in: root)
		}
	}

	private static func snapshot(in root: URL) throws -> MigrationSnapshot {
		let directory = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
		guard directory.isDirectory == true, directory.isSymbolicLink != true
		else { throw CocoaError(.fileReadCorruptFile) }

		var profiles: [Profile] = try read("profiles.json", in: root) ?? []
		var spaces: [Space] = try read("spaces.json", in: root) ?? []
		let pins: [String: [Pin]]? = try read("pins.json", in: root)
		let folders: [String: [Folder]] = try read("pin-folders.json", in: root) ?? [:]

		// An untouched Personal profile has neither index. Its home can be moved later.
		if !profiles.contains(where: { $0.id.uuidString == personalID }) {
			guard let id = UUID(uuidString: personalID), let home = UUID(uuidString: firstSpaceID)
			else { throw CocoaError(.fileReadCorruptFile) }
			profiles.insert(
				.init(
					id: id,
					name: "Personal",
					home: home
				),
				at: 0
			)
		}
		guard
			let personal = profiles.first(where: { $0.id.uuidString == personalID }),
			Set(profiles.map(\.id)).count == profiles.count,
			Set(spaces.map(\.id)).count == spaces.count
		else { throw CocoaError(.fileReadCorruptFile) }
		let hasPersonalHome = spaces.contains { $0.id.uuidString == firstSpaceID || $0.id == personal.home }
		if !hasPersonalHome, let first = UUID(uuidString: firstSpaceID) {
			spaces.insert(
				.init(
					id: first,
					name: "Personal",
					profile: nil
				),
				at: 0
			)
		}

		var records: [MigrationRecord] = []
		for profile in profiles {
			let owner = MigrationSourceProfile(id: profile.id.uuidString, name: profile.name)
			let isPersonal: Bool = owner.id == personalID
			let shared = pins?[isPersonal ? "shared" : "shared:" + owner.id] ?? []
			let sharedIDs = Set(shared.map(\.id))
			for pin in shared {
				records.append(pin.record(profile: owner))
			}

			let owned = spaces.filter { space in
				space.id.uuidString == firstSpaceID ? isPersonal : (space.profile ?? personal.id) == profile.id
			}
			guard let home = owned.first(where: { $0.id == profile.home }) ?? owned.first
			else { throw CocoaError(.fileReadCorruptFile) }

			for space in owned {
				let key: String = space.id.uuidString
				let destination: MigrationSourceSpace = .init(
					id: owner.id + MigrationBrowserSources.spaceSeparator + key,
					name: space.name.isEmpty ? owner.name : space.name,
					profile: owner
				)
				records.append(.init(
					sourceItemID: "space:" + key,
					kind: .space,
					category: .bookmarks,
					space: destination
				))
				let ownPins = pins?[key]?.filter { !sharedIDs.contains($0.id) } ?? []
				try appendPins(
					ownPins,
					folders: folders[key] ?? [],
					space: destination,
					to: &records
				)

				if space.id == home.id {
					let file: String = isPersonal ? "bookmarks.json" : "bookmarks-\(owner.id).json"
					let roots: [Bookmark] = try read(file, in: root) ?? []
					for bookmark in roots {
						bookmark.append(
							to: &records,
							in: destination,
							folders: []
						)
					}
				}

				let file: String = key == firstSpaceID ? "session.json" : "session-\(key).json"
				if let session: Session = try read(file, in: root) {
					session.append(
						to: &records,
						in: destination,
						useSessionPins: pins == nil
					)
				}
			}
		}

		// Search also preserves the profile label and the open state of pin folders.
		// A change to either after review invalidates the preview just like a changed link.
		var hash = SHA256()
		hash.update(data: Data(MigrationBrowserSources.snapshotID(records).utf8))
		for profile in profiles {
			hash.update(data: Data((profile.name + "\u{1F}").utf8))
		}
		for record in records where !record.folders.isEmpty {
			hash.update(data: Data(record.folders.map { $0.isExpanded ? 1 : 0 }))
		}
		let identifier = Data(hash.finalize()).base64EncodedString()
		return .init(id: identifier, records: records)
	}

	private static func read<Value: Decodable>(
		_ name: String,
		in root: URL
	) throws -> Value? {
		let file = root.appending(path: name)
		guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
		let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
		guard attributes.isRegularFile == true, attributes.isSymbolicLink != true
		else { throw CocoaError(.fileReadCorruptFile) }

		return try JSONDecoder().decode(Value.self, from: Data(contentsOf: file))
	}

	/// The normal validation pass reports non-web URLs. Never carry inline credentials
	/// through a preview, its imported keys or the receiving space.
	private static func address(_ raw: String) -> String {
		guard
			let url = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
			url.user == nil,
			url.password == nil
		else { return "" }
		return raw
	}

	private static func appendPins(
		_ pins: [Pin],
		folders: [Folder],
		space: MigrationSourceSpace,
		to records: inout [MigrationRecord]
	) throws {
		let index = Dictionary(grouping: folders, by: \.id)
		var occupied: Set<UUID> = []
		func path(_ id: UUID?) throws -> [MigrationSourceFolder] {
			var next: UUID? = id
			var visited: Set<UUID> = []
			var result: [MigrationSourceFolder] = []
			while let current = next, let choices = index[current], let folder = choices.first {
				guard choices.count == 1, visited.insert(current).inserted
				else { throw CocoaError(.fileReadCorruptFile) }
				occupied.insert(current)
				result.append(.init(
					id: "pin-folder:" + current.uuidString,
					name: folder.name,
					isExpanded: folder.collapsed != true
				))
				next = folder.parent
			}
			return result.reversed()
		}
		for pin in pins {
			records.append(pin.record(space: space, folders: try path(pin.folder)))
		}
		for folder in folders where !occupied.contains(folder.id) {
			records.append(.init(
				sourceItemID: "pin-folder:" + folder.id.uuidString,
				kind: .folder,
				category: .bookmarks,
				folders: try path(folder.id),
				space: space
			))
		}
	}
}

// MARK: - Search files

extension SearchSidebar {
	private struct Profile: Decodable {
		internal let id: UUID
		internal let name: String
		internal let home: UUID
	}

	private struct Space: Decodable {
		internal let id: UUID
		internal let name: String
		internal let profile: UUID?
	}

	private struct Folder: Decodable {
		internal let id: UUID
		internal let name: String
		internal let parent: UUID?
		internal let collapsed: Bool?
	}

	private struct Pin: Decodable {
		internal let id: UUID
		internal let title: String
		internal let home: String
		internal let name: String?
		internal let folder: UUID?

		internal func record(
			profile: MigrationSourceProfile? = nil,
			space: MigrationSourceSpace? = nil,
			folders: [MigrationSourceFolder] = []
		) -> MigrationRecord {
			.init(
				sourceItemID: "pin:" + id.uuidString,
				category: profile == nil ? .bookmarks : .favorites,
				title: name ?? title,
				url: address(home),
				folders: folders,
				space: space,
				profile: profile,
				customTitle: name
			)
		}
	}

	private struct Bookmark: Decodable {
		internal let id: UUID
		internal let title: String
		internal let url: String?
		internal let children: [Bookmark]?

		internal func append(
			to records: inout [MigrationRecord],
			in space: MigrationSourceSpace,
			folders: [MigrationSourceFolder]
		) {
			let key: String = "bookmark:" + id.uuidString
			if let url {
				records.append(.init(
					sourceItemID: key,
					category: .bookmarks,
					title: title,
					url: address(url),
					folders: folders,
					space: space
				))
				return
			}
			let path = folders + [MigrationSourceFolder(id: key, name: title)]
			guard let children, !children.isEmpty else {
				records.append(.init(
					sourceItemID: key,
					kind: .folder,
					category: .bookmarks,
					folders: path,
					space: space
				))
				return
			}
			for child in children {
				child.append(
					to: &records,
					in: space,
					folders: path
				)
			}
		}
	}

	private struct Session: Decodable {
		internal let tabs: [Entry]

		internal struct Entry: Decodable {
			internal let url: String
			internal let title: String
			internal let pin: String?
			internal let name: String?
			internal let home: String?
			internal let pinID: UUID?

			internal init(
				url: String,
				title: String,
				pin: String?,
				name: String?,
				home: String?,
				pinID: UUID?
			) {
				self.url = url
				self.title = title
				self.pin = pin
				self.name = name
				self.home = home
				self.pinID = pinID
			}
		}

		internal func append(
			to records: inout [MigrationRecord],
			in space: MigrationSourceSpace,
			useSessionPins: Bool
		) {
			var occurrences: [String: Int] = [:]
			for tab in tabs {
				let pinned: Bool = tab.pin != nil
				guard !pinned || useSessionPins else { continue }
				let url = address(pinned ? tab.home ?? tab.url : tab.url)

				// Sessions repeat pins. Only releases before pins.json use them as
				// the source of truth. Unpinned entries may have no stable ID.
				let kind = pinned ? "pin" : "tab"
				let digest = Data(SHA256.hash(data: Data(url.utf8))).base64EncodedString()
				let key = space.id + "/" + kind + "/" + digest
				let occurrence = occurrences[key, default: 0]
				occurrences[key] = occurrence + 1
				let id = pinned ? tab.pinID.map { "pin:" + $0.uuidString } : nil
				records.append(.init(
					sourceItemID: id ?? "\(key)#\(occurrence)",
					category: pinned ? .bookmarks : .openTabs,
					title: tab.name ?? tab.title,
					url: url,
					space: space,
					customTitle: tab.name
				))
			}
		}
	}
}
