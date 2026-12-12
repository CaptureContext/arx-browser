import BrowserCore
import Foundation
import Testing
import _TestSupport

@testable import MigrationAssistant

/// Each test gives discovery a new, synthetic home, never the signed-in user's.
internal struct SearchSidebarTests {
	private static let first: String = "00000000-0000-0000-0000-000000000001"
	private static let work: String = "00000000-0000-0000-0000-0000000000B2"
	private static let studio: String = "00000000-0000-0000-0000-0000000000C3"
	private static let folder: String = "00000000-0000-0000-0000-0000000000D4"
	private static let nested: String = "00000000-0000-0000-0000-0000000000E5"
	private static let pin: String = "00000000-0000-0000-0000-0000000000F6"

	@Test
	internal func discoveryOnlyChecksMetadataAndHonorsTheUncheckedBrowserGate() async throws {
		try await withHome { home, root in
			#expect(MigrationBrowserSources.adapters(home: home, includesUnchecked: true).isEmpty)
			try write(
				"not JSON",
				to: root,
				file: "session.json"
			)
			#expect(MigrationBrowserSources.adapters(home: home).isEmpty)
			#expect(MigrationBrowserSources.unsupportedBrowsers(home: home).map(\.id) == ["safari", "search"])
			#expect(MigrationBrowserSources.unsupportedBrowsers(home: home, includesUnchecked: true).isEmpty)

			let adapter = try adapter(home)
			let source = adapter.source
			#expect(source.applicationIdentifier == "com.officecommun.search")
			#expect(source.name == "Search")
			#expect(source.categories == [.favorites, .bookmarks, .openTabs])
			#expect(source.preservesOrganization)
			#expect(!source.offersCredentials)
			#expect(source.lastUsed != nil)
			await #expect(throws: DecodingError.self) {
				try await adapter.snapshot()
			}
		}
	}

	@Test
	internal func importsSharedAndSpacePinsAndBookmarksWithoutDuplicatingSessionPins() async throws {
		try await withHome { home, root in
			try write(
				"""
					[{"id":"\(Self.work)", "name":"Work", "home":"\(Self.studio)"}]
				""",
				to: root,
				file: "profiles.json"
			)
			try write(
				"""
					[{"id":"\(Self.first)", "name":"Reading", "colour":0},
					 {"id":"\(Self.studio)", "name":"Studio", "colour":1, "profile":"\(Self.work)"}]
				""",
				to: root,
				file: "spaces.json"
			)
			try write(
				"""
					{"\(Self.first)":[
						{"id":"\(Self.folder)", "name":"Research", "collapsed":true},
						{"id":"\(Self.nested)", "name":"Notes", "parent":"\(Self.folder)"}
					]}
				""",
				to: root,
				file: "pin-folders.json"
			)
			try write(
				"""
					{"\(Self.first)":[{"id":"\(Self.pin)", "title":"Story", "name":"Draft", "letter":"S",
						"home":"https://draft.example", "folder":"\(Self.nested)"}],
					 "shared":[{"id":"\(UUID())","title":"Mail","letter":"M","home":"https://mail.example"}],
					 "shared:\(Self.work)":[{"id":"\(UUID())","title":"Wiki","letter":"W","home":"https://wiki.example"}]}
				""",
				to: root,
				file: "pins.json"
			)
			try write(
				"""
					[{"id":"\(UUID())","title":"Inbox","children":[]}]
				""",
				to: root,
				file: "bookmarks.json"
			)
			try write(
				"""
					[{"id":"\(UUID())","title":"Design","children":[
						{"id":"\(UUID())","title":"Palette","url":"https://palette.example"}
					]}]
				""",
				to: root,
				file: "bookmarks-\(Self.work).json"
			)
			try write(
				"""
					{"tabs":[{"url":"https://draft.example/other","title":"Moved","pin":"S","pinID":"\(Self.pin)"},
						{"url":"https://repeat.example","title":"One"},
						{"url":"https://repeat.example","title":"Two"}],"active":1}
				""",
				to: root,
				file: "session.json"
			)
			try write(
				"""
					{"tabs":[{"url":"https://team.example","title":"Team"}],"active":0}
				""",
				to: root,
				file: "session-\(Self.studio).json"
			)
			try write(
				"not a sidebar file",
				to: root,
				file: "history.json"
			)

			let adapter = try adapter(home)
			let snapshot = try await adapter.snapshot()
			let records = snapshot.records
			let favorites = records.filter { $0.category == .favorites }
			#expect(favorites.map(\.title) == ["Mail", "Wiki"])
			#expect(favorites.compactMap { $0.profile?.name } == ["Personal", "Work"])
			let saved = records.filter { $0.category == .bookmarks && $0.kind == .tab }
			#expect(saved.map(\.title) == ["Draft", "Palette"])
			#expect(saved.map { $0.folders.map(\.name) } == [["Research", "Notes"], ["Design"]])
			#expect(saved.first?.folders.first?.isExpanded == false)
			#expect(saved.last?.space?.name == "Studio")
			let open = records.filter { $0.category == .openTabs }
			#expect(open.map(\.title) == ["One", "Two", "Team"])
			#expect(Set(open.map(\.sourceItemID)).count == 3)
			#expect(try await adapter.snapshot().id == snapshot.id)

			let destination = FixtureDestination()
			let client = MigrationAssistantClient.running(adapters: [adapter], writer: destination.writer)
			var target = MigrationFixtures.destination
			target.defaultRoute = .newProfile
			let preview = try await client.inspect(.search, MigrationCategory.allCases, target)
			#expect(preview.spaces.map(\.name) == ["Reading", "Studio"])
			#expect(preview.profiles.map(\.name) == ["Personal", "Work"])
			#expect(destination.commits.value.isEmpty)
			let plan = MigrationPlan(id: .init(rawValue: UUID()), preview: preview)
			for try await _ in client.execute(plan) {}

			let imported = destination.organization.value
			try imported.validate()
			#expect(imported.profiles.map(\.name) == ["Default", "Personal", "Work"])
			#expect(imported.spaces.map(\.name) == ["Home", "Reading", "Studio"])
			#expect(imported.spaces.map { $0.unpinnedTabs.count } == [1, 2, 1])
			#expect(imported.profiles.map { $0.favorites.count } == [0, 1, 1])
			#expect(imported.folders.map(\.name) == ["Research", "Notes", "Inbox", "Design"])
			for try await _ in client.execute(plan) {}
			#expect(destination.organization.value == imported)
		}
	}

	@Test
	internal func legacySessionPinsAndChangedSourceProtection() async throws {
		try await withHome { home, root in
			try write(
				"""
					{"tabs":[{"url":"https://example.org/elsewhere","title":"Docs","pin":"D",
						"home":"https://docs.example.org"},
						{"url":"https://user:secret@example.org","title":"Unsafe"},
						{"url":"javascript:void(0)","title":"Script"}],"active":0}
				""",
				to: root,
				file: "session.json"
			)
			let adapter = try adapter(home)
			let snapshot = try await adapter.snapshot()
			#expect(snapshot.records.filter { $0.kind == .tab }.first?.url == "https://docs.example.org")
			#expect(
				!snapshot.records.contains { $0.url.contains("secret") || $0.sourceItemID.contains("secret") }
			)

			let destination = FixtureDestination()
			let client = MigrationAssistantClient.running(adapters: [adapter], writer: destination.writer)
			let preview = try await client.inspect(.search, adapter.source.categories, MigrationFixtures.destination)
			#expect(preview.categories.flatMap(\.issues).map(\.reason) == [.invalidURL, .invalidURL])

			let plan = MigrationPlan(id: .init(rawValue: UUID()), preview: preview)
			try write(
				#"{"tabs":[],"active":-1}"#,
				to: root,
				file: "session.json"
			)
			await #expect(throws: MigrationFailure.sourceChanged) {
				for try await _ in client.execute(plan) {}
			}
			#expect(destination.commits.value.isEmpty)
		}
	}

	@Test
	internal func rejectsCyclicFoldersAndSymlinkedFiles() async throws {
		try await withHome { home, root in
			try write(
				"""
					{"\(Self.first)":[{"id":"\(Self.folder)","name":"Loop","parent":"\(Self.folder)"}]}
				""",
				to: root,
				file: "pin-folders.json"
			)
			let adapter = try adapter(home)
			await #expect(throws: CocoaError.self) {
				try await adapter.snapshot()
			}

			try write(
				"{}",
				to: root,
				file: "pin-folders.json"
			)
			try write(
				"[]",
				to: root,
				file: "unrelated.json"
			)
			try FileManager.default.createSymbolicLink(
				at: root.appending(path: "bookmarks.json"),
				withDestinationURL: root.appending(path: "unrelated.json")
			)
			await #expect(throws: CocoaError.self) {
				try await adapter.snapshot()
			}
		}
	}

	private func withHome(_ run: (URL, URL) async throws -> Void) async throws {
		let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
		let root = home.appending(path: "Library/Application Support/Search", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		defer {
			do { try FileManager.default.removeItem(at: home) }
			catch { Issue.record(error) }
		}
		try await run(home, root)
	}

	private func write(
		_ text: String,
		to root: URL,
		file: String
	) throws {
		try text.write(
			to: root.appending(path: file),
			atomically: true,
			encoding: .utf8
		)
	}

	private func adapter(_ home: URL) throws -> MigrationSourceAdapter {
		let sources = MigrationBrowserSources.adapters(home: home, includesUnchecked: true)
		return try #require(sources.first { $0.source.id == .search })
	}
}
