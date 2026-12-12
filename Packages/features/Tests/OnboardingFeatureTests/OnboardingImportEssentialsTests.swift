import AppUI
import BrowserCore
import Foundation
import MigrationAssistant
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import OnboardingFeature

/// Uses only fixture profiles and bundled artwork, without browser discovery.
@Suite(.dependencies)
@MainActor
internal struct OnboardingImportEssentialsTests {
	private static let source: MigrationSource = .init(
		id: .init(rawValue: "arc"),
		kind: .externalBrowser,
		name: "Arc",
		categories: [.favorites, .bookmarks, .openTabs, .history],
		preservesOrganization: true
	)

	private static var destination: MigrationDestination {
		.init(profileID: .init(rawValue: UUID(1)), spaceID: .init(rawValue: UUID(2)))
	}

	@Test
	internal func allEssentialsIconsAreBundled() {
		let names: [String] = [
			"Search", "Yab", "Safari", "Arc", "Chrome", "Helium", "Ardia", "Cra", "Dia",
			"Arx", "Mail", "Messages", "Slack",
		]
		for name in names {
			#expect(OnboardingIcon.image(for: name.lowercased()) != nil)
		}
		#expect(OnboardingIcon.image(for: "Google Chrome") === OnboardingIcon.image(for: "Chrome"))
	}

	@Test(arguments: [false, true])
	internal func quickImportIncludesBothProfilesAndEveryOfferedCategory(afterICloud: Bool) async throws {
		let source = Self.source
		let offered: [MigrationCategory] = afterICloud ? [.openTabs, .history] : source.categories
		let choice = OnboardingImport.Choice(sourceID: source.id, keepsSpaces: !afterICloud)
		var destination = Self.destination
		if !afterICloud { destination.defaultRoute = .newProfile }
		let preview = Self.preview(categories: offered, destination: destination)
		let state = OnboardingImport.State(
			destination: Self.destination,
			phase: .discovering,
			workspaceCameFromICloud: afterICloud
		)
		let store = TestStore(initialState: state, reducer: OnboardingImport.init) {
			$0.migrationAssistant = .init()
			$0.migrationAssistant.inspect = { sourceID, categories, target in
				#expect(sourceID == source.id)
				#expect(categories == offered)
				#expect(target == preview.destination)
				return preview
			}
		}

		await store.send(.event(.discovered(.init(sources: [source])))) {
			$0.sources = [source]
			$0.phase = .choosing
			$0.selectedSourceID = source.id
			$0.selectedCategories = Set(offered)
			$0.keepsSpaces = !afterICloud
			$0.inspecting = choice
		}
		await store.receive(\.event.inspected) {
			$0.inspecting = nil
			$0.previews = [choice: preview]
		}

		let selected = try #require(store.state.summary.browsers.first)
		#expect(selected.icon === OnboardingIcon.image(for: "Arc"))
		guard case let .choosing(summary) = store.state.summary.content else {
			Issue.record("The quick import should remain on the picker.")
			return
		}
		#expect(summary.profileNames == ["Personal", "Work"])
		#expect(summary.rows.allSatisfy { $0.isOn && $0.count == 2 })
		#expect(summary.offersPasswords)
		#expect(store.state.migration == nil)
		#expect(store.state.plannedCategories == offered)
		#expect(store.state.preview?.destination.excludedProfileIDs == [])
		#expect(store.state.canImport)
	}

	@Test
	internal func summaryCountsOnlyIncludedProfiles() {
		var destination = Self.destination
		destination.excludedProfileIDs = ["work"]
		let choice = OnboardingImport.Choice(sourceID: Self.source.id, keepsSpaces: false)
		let state = OnboardingImport.State(
			phase: .choosing,
			sources: [Self.source],
			selectedSourceID: Self.source.id,
			selectedCategories: [.bookmarks],
			previews: [choice: Self.preview(categories: [.bookmarks], destination: destination)]
		)
		guard case let .choosing(summary) = state.summary.content else {
			Issue.record("Expected a browser preview.")
			return
		}
		#expect(summary.profileNames == ["Personal"])
		#expect(summary.rows.first?.count == 1)
	}

	@Test
	internal func streamRequiresTheFinalReportAndFollowsTheConfiguredSource() throws {
		let preview = Self.preview(categories: [.bookmarks, .openTabs], destination: Self.destination)
		let plan = MigrationPlan(id: .init(rawValue: UUID(0)), preview: preview)
		let search = MigrationSource(
			id: .search,
			kind: .externalBrowser,
			name: "Search",
			categories: [.bookmarks]
		)
		var state = OnboardingImport.State(
			phase: .importing,
			sources: [search, Self.source],
			selectedSourceID: search.id,
			plan: plan,
			progress: .init(
				planID: plan.id,
				category: nil,
				completedCategories: 2,
				totalCategories: 2
			)
		)
		guard case let .importing(progress) = state.summary.content else {
			Issue.record("Expected an active import.")
			return
		}
		#expect(progress.browserName == "Arc")
		#expect(state.summary.browsers.first(where: \.isSelected)?.name == "Arc")
		#expect(!progress.isComplete)
		#expect(!state.eligibleForCompletedStream)
		#expect(progress.fraction == 1)

		state.phase = .finished
		state.report = .init(
			planID: plan.id,
			outcome: .completed,
			categories: preview.categories.map { row in
				.init(
					category: row.category,
					status: .committed,
					imported: row.items.map(\.key)
				)
			}
		)
		guard case let .finished(result) = state.summary.content else {
			Issue.record("Expected a final report.")
			return
		}
		let stream = try #require(result.completedStream)
		#expect(stream.isComplete)
		#expect(state.eligibleForCompletedStream)
		#expect(stream.counts == [.bookmarks: 2, .openTabs: 2])
		#expect(stream.completedCategories == 2)

		state.report?.outcome = .partiallyCompleted
		state.report?.categories[1].status = .failed
		guard case let .finished(partial) = state.summary.content else {
			Issue.record("Partial imports must still show a report.")
			return
		}
		#expect(partial.completedStream == nil)
		#expect(!state.eligibleForCompletedStream)
		#expect(state.canRetry)
	}

	private static func preview(
		categories: [MigrationCategory],
		destination: MigrationDestination
	) -> MigrationPreview {
		let profiles: [MigrationSourceProfile] = [
			.init(id: "personal", name: "Personal"),
			.init(id: "work", name: "Work"),
		]
		let included = profiles.filter { !destination.excludedProfileIDs.contains($0.id) }
		return .init(
			sourceID: source.id,
			snapshotID: "preview",
			destination: destination,
			categories: categories.map { category in
				.init(
					category: category,
					items: included.map { profile in
						.init(
							key: .init(
								sourceID: source.id,
								category: category,
								sourceItemID: profile.id
							),
							title: "Example",
							url: URL(string: "https://example.com"),
							profile: profile
						)
					}
				)
			},
			profiles: profiles
		)
	}
}
