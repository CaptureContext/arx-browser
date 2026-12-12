import Foundation
import MigrationAssistant
import Testing
import _TestSupport

internal struct MigrationProfileSelectionTests {
	private static let source: MigrationSource = .init(
		id: MigrationFixtures.sourceID,
		kind: .externalBrowser,
		name: "Fixture Browser",
		categories: [.favorites, .openTabs, .extensions],
		preservesOrganization: true
	)

	@Test
	internal func exclusionsNarrowThePreviewButLeaveProfilesAvailableForReselection() async throws {
		let destination = FixtureDestination()
		let client = Self.client(destination)
		var target = MigrationFixtures.destination
		target.excludedProfileIDs = ["work", "study", "manual"]

		let preview = try await client.inspect(Self.source.id, Self.source.categories, target)
		#expect(preview.profiles.map(\.id) == ["personal", "work", "study", "manual"])
		#expect(preview.spaces.map(\.name) == ["Reading"])
		#expect(preview.importableCount == 3)
		#expect(preview.categories.flatMap(\.items).map(\.key.sourceItemID) == ["home", "shared", "news"])
		#expect(preview.categories.flatMap(\.issues).count == 2)
		#expect(preview.categories.flatMap(\.reinstalls).map(\.id) == ["reader", "common"])
		#expect(preview.extensionProfiles.map(\.id) == ["personal"])

		target.excludedProfileIDs.removeAll()
		let all = try await client.inspect(Self.source.id, Self.source.categories, target)
		#expect(all.snapshotID == preview.snapshotID)
		#expect(all.profiles == preview.profiles)
		#expect(all.spaces.map(\.name) == ["Reading", "Projects"])
		#expect(all.importableCount == 5)
		#expect(all.extensionProfiles.map(\.id) == ["personal", "study"])
		#expect(all.categories.flatMap(\.issues).contains { $0.reason == .invalidURL })
		#expect(destination.commits.value.isEmpty)
	}

	@Test
	internal func exclusionSurvivesExplicitProfileCreationAndPartialRetry() async throws {
		let destination = FixtureDestination()
		destination.failures.setValue([.openTabs: 1])
		let client = Self.client(destination)
		var target = MigrationFixtures.destination
		target.defaultRoute = .newProfile
		target.excludedProfileIDs = ["work", "study", "manual"]
		let preview = try await client.inspect(Self.source.id, Self.source.categories, target)
		var plan = MigrationPlan(id: .init(rawValue: UUID()), preview: preview)

		// An earlier selection may still name profiles the user has since excluded.
		plan.profiles = preview.profiles

		let first = try await execute(plan, with: client)
		#expect(first.retryableCategories == [.openTabs])
		#expect(first.importedCount == 2)
		let retry = try await execute(plan, with: client)
		#expect(retry.outcome == .completed)
		#expect(retry.categories.flatMap(\.imported).map(\.sourceItemID) == ["news"])
		#expect(retry.categories.flatMap(\.issues) == preview.categories.flatMap(\.issues))
		let organization = destination.organization.value
		try organization.validate()
		#expect(organization.profiles.map(\.name) == ["Default", "Personal"])
		#expect(organization.spaces.map(\.name) == ["Home", "Reading"])

		let commits = destination.commits.value.count
		let again = try await execute(plan, with: client)
		#expect(again.importedCount == 0)
		#expect(destination.commits.value.count == commits)

		target.excludedProfileIDs = ["personal", "study", "manual"]
		let work = try await client.inspect(Self.source.id, Self.source.categories, target)
		#expect(work.importableCount == 2)
		#expect(work.categories.flatMap(\.alreadyImported).map(\.sourceItemID) == ["shared"])
		#expect(work.categories.flatMap(\.reinstalls).map(\.id) == ["tools", "common"])
	}

	@Test
	internal func excludingEveryProfilePreservesOnlyUnscopedItems() async throws {
		let destination = FixtureDestination()
		let client = Self.client(destination)
		var target = MigrationFixtures.destination
		target.defaultRoute = .newProfile
		target.excludedProfileIDs = ["personal", "work", "study", "manual"]
		let preview = try await client.inspect(Self.source.id, Self.source.categories, target)
		#expect(preview.profiles.count == 4)
		#expect(preview.spaces.isEmpty)
		#expect(preview.extensionProfiles.isEmpty)
		#expect(preview.categories.flatMap(\.reinstalls).map(\.id) == ["common"])
		let plan = MigrationPlan(id: .init(rawValue: UUID()), preview: preview)
		let report = try await execute(plan, with: client)
		#expect(report.categories.flatMap(\.imported).map(\.sourceItemID) == ["shared"])
		#expect(destination.organization.value.profiles.map(\.name) == ["Default"])
	}

	private func execute(
		_ plan: MigrationPlan,
		with client: MigrationAssistantClient
	) async throws -> MigrationReport {
		var report: MigrationReport?
		for try await event in client.execute(plan) {
			if case let .finished(value) = event { report = value }
		}
		return try #require(report)
	}

	private static func client(_ destination: FixtureDestination) -> MigrationAssistantClient {
		let personal = MigrationSourceProfile(id: "personal", name: "Personal")
		let work = MigrationSourceProfile(id: "work", name: "Work")
		let study = MigrationSourceProfile(id: "study", name: "Study")
		let manual = MigrationSourceProfile(id: "manual", name: "Manual")
		let reading = MigrationSourceSpace(
			id: "a",
			name: "Reading",
			profile: personal
		)
		let projects = MigrationSourceSpace(
			id: "b",
			name: "Projects",
			profile: work
		)
		let snapshot = MigrationSnapshot(
			id: "fixture",
			records: [
				.init(
					sourceItemID: "home",
					category: .favorites,
					url: "https://home.example",
					profile: personal
				),
				.init(
					sourceItemID: "docs",
					category: .favorites,
					url: "https://docs.example",
					profile: work
				),
				.init(
					sourceItemID: "shared",
					category: .favorites,
					url: "https://shared.example"
				),
				.init(
					sourceItemID: "news",
					category: .openTabs,
					url: "https://news.example",
					space: reading
				),
				.init(
					sourceItemID: "mail",
					category: .openTabs,
					url: "https://mail.example",
					space: projects
				),
				.init(
					sourceItemID: "invalid",
					category: .openTabs,
					url: "",
					space: projects
				),
			],
			issues: [
				reinstall("reader", profile: personal),
				reinstall(
					"tools",
					profile: work,
					fromStore: false
				),
				reinstall("notes", profile: study),
				reinstall(
					"custom",
					profile: manual,
					fromStore: false
				),
				reinstall("common", profile: nil),
			]
		)
		return .running(adapters: [.init(source: source) { snapshot }], writer: destination.writer)
	}

	private static func reinstall(
		_ id: String,
		profile: MigrationSourceProfile?,
		fromStore: Bool = true
	) -> MigrationIssue {
		.init(
			sourceItemID: id,
			category: .extensions,
			reason: .reinstallManually(.init(
				id: id,
				name: id,
				fromWebStore: fromStore,
				profile: profile
			))
		)
	}
}
