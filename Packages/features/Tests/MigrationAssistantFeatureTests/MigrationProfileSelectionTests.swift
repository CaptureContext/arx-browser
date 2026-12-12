import BrowserCore
import CustomDump
import Foundation
import MigrationAssistant
import MigrationAssistantFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@Suite(.dependencies)
@MainActor
internal struct MigrationProfileSelectionTests {
	@Test
	internal func excludingAProfileInspectsAgainAndCommitsOnlyTheReviewedCategories() async {
		let executed: LockIsolated<[MigrationPlan]> = .init([])
		let store = await review(executed: executed)
		#expect(store.state.mappings.map(\.isIncluded) == [true, true])
		#expect(store.state.mappedProfiles == Sample.profiles)
		#expect(store.state.preview?.importableCount == 2)

		await excludeWork(in: store)
		#expect(store.state.mappedProfiles == [Sample.personal])
		#expect(store.state.preview?.importableCount == 1)
		#expect(store.state.mappings.count == 2)
		#expect(store.state.resolvedDestination == Sample.personalOnly)

		// A stale row and the last included row both leave the review alone.
		await store.send(.ui(.toggleProfile("missing")))
		await store.send(.ui(.toggleProfile(Sample.personal.id)))
		#expect(store.state.canImport)

		let plan = MigrationPlan(
			id: .init(rawValue: UUID(0)),
			sourceID: Sample.source.id,
			snapshotID: Sample.snapshot,
			destination: Sample.personalOnly,
			categories: [.bookmarks]
		)
		await store.send(.ui(.startImport)) {
			$0.phase = .importing
			$0.plan = plan
		}
		await store.finish()
		expectNoDifference(executed.value, [plan])
	}

	@Test
	internal func backKeepsAnExclusionAndRestoringTheProfileRecoversItsEditedName() async {
		let store = await review()
		await store.send(.ui(.renameProfile(Sample.work.id, "Studio"))) {
			$0.mappings[id: Sample.work.id]?.newName = "Studio"
		}
		await excludeWork(in: store)
		await store.send(.ui(.renameProfile(Sample.work.id, "Ignored")))
		await store.send(.ui(.mapProfile(Sample.work.id, Sample.destination.profileID)))
		await store.send(.ui(.back)) {
			$0.phase = .selecting
			$0.preview = nil
		}
		await store.send(.ui(.selectSource(Sample.source.id)))
		await store.send(.ui(.inspect)) { $0.phase = .inspecting }
		await store.receive(\.event.inspected) {
			$0.phase = .previewing
			$0.preview = Sample.preview(Sample.personalOnly)
		}
		#expect(store.state.mappedProfiles == [Sample.personal])
		#expect(store.state.mappings[id: Sample.work.id]?.newName == "Studio")

		await store.send(.ui(.toggleProfile(Sample.work.id))) {
			$0.mappings[id: Sample.work.id]?.isIncluded = true
			$0.phase = .inspecting
		}
		var restored = Sample.personalOnly
		restored.excludedProfileIDs = []
		restored.profileRoutes[Sample.work.id] = .newProfile(name: "Studio")
		await store.receive(\.event.inspected) {
			$0.phase = .previewing
			$0.preview = Sample.preview(restored)
		}
		#expect(store.state.mappedProfiles == Sample.profiles)
		#expect(store.state.preview?.importableCount == 2)
		#expect(store.state.resolvedDestination == restored)
	}

	@Test
	internal func anotherBrowserWithTheSameProfileIDsStartsWithBothIncluded() async {
		let store = await review()
		await excludeWork(in: store)
		await store.send(.ui(.back)) {
			$0.phase = .selecting
			$0.preview = nil
		}
		await store.send(.ui(.selectSource(Sample.other.id))) {
			$0.selectedSourceID = Sample.other.id
			$0.mappings = []
		}
		#expect(store.state.resolvedDestination?.excludedProfileIDs.isEmpty == true)
		await inspectBoth(store, sourceID: Sample.other.id)
		#expect(store.state.mappedProfiles == Sample.profiles)
	}

	private func excludeWork(in store: TestStoreOf<MigrationAssistantFeature>) async {
		await store.send(.ui(.toggleProfile(Sample.work.id))) {
			$0.mappings[id: Sample.work.id]?.isIncluded = false
			$0.phase = .inspecting
		}
		#expect(!store.state.canImport)
		await store.receive(\.event.inspected) {
			$0.phase = .previewing
			$0.preview = Sample.preview(Sample.personalOnly)
		}
	}

	private func review(
		executed: LockIsolated<[MigrationPlan]> = .init([])
	) async -> TestStoreOf<MigrationAssistantFeature> {
		let initial = MigrationAssistantFeature.State(
			destination: Sample.destination,
			mapsToNewProfiles: true,
			phase: .selecting,
			sources: [Sample.source, Sample.other],
			selectedSourceID: Sample.source.id,
			selectedCategories: Set(Sample.source.categories)
		)
		let store = TestStore(initialState: initial, reducer: MigrationAssistantFeature.init) {
			$0.uuid = .constant(UUID(0))
			$0.migrationAssistant.inspect = { sourceID, _, destination in
				Sample.preview(destination, sourceID: sourceID)
			}
			$0.migrationAssistant.execute = { plan in
				executed.withValue { $0.append(plan) }
				return AsyncThrowingStream { $0.finish() }
			}
		}
		await inspectBoth(store, sourceID: Sample.source.id)
		return store
	}

	private func inspectBoth(
		_ store: TestStoreOf<MigrationAssistantFeature>,
		sourceID: MigrationSource.ID
	) async {
		await store.send(.ui(.inspect)) { $0.phase = .inspecting }
		await store.receive(\.event.inspected) {
			$0.phase = .previewing
			$0.preview = Sample.preview(Sample.initialReview, sourceID: sourceID)
			$0.mappings = [
				.init(id: Sample.personal.id, sourceName: Sample.personal.name),
				.init(id: Sample.work.id, sourceName: Sample.work.name),
			]
		}
	}
}

private enum Sample {
	fileprivate static let snapshot: String = "two-profiles"
	fileprivate static let source: MigrationSource = .init(
		id: .init(rawValue: "fixture-one"),
		kind: .externalBrowser,
		name: "Fixture One",
		categories: [.bookmarks, .openTabs],
		preservesOrganization: true
	)
	fileprivate static let personal: MigrationSourceProfile = .init(id: "Default", name: "Personal")
	fileprivate static let work: MigrationSourceProfile = .init(id: "Profile 1", name: "Work")
	fileprivate static let profiles: [MigrationSourceProfile] = [personal, work]
	fileprivate static let destination: MigrationDestination = .init(
		profileID: .init(rawValue: UUID(1)),
		spaceID: .init(rawValue: UUID(2))
	)

	fileprivate static var other: MigrationSource {
		var browser = source
		browser.id = .init(rawValue: "fixture-two")
		return browser
	}

	fileprivate static var initialReview: MigrationDestination {
		var value = destination
		value.defaultRoute = .newProfile
		return value
	}

	fileprivate static var personalOnly: MigrationDestination {
		var value = initialReview
		value.profileRoutes = [personal.id: .newProfile(name: personal.name)]
		value.excludedProfileIDs = [work.id]
		return value
	}

	/// One category per profile makes a stale review visible in the executed plan.
	/// All rows remain available so an excluded profile can be restored.
	fileprivate static func preview(
		_ target: MigrationDestination,
		sourceID: MigrationSource.ID = source.id
	) -> MigrationPreview {
		let categories: [MigrationPreview.Category] = profiles.map { profile in
			let category: MigrationCategory = profile == personal ? .bookmarks : .openTabs
			let item = MigrationItem(
				key: .init(
					sourceID: sourceID,
					category: category,
					sourceItemID: profile.id
				),
				title: profile.name,
				url: URL(string: "https://example.org"),
				profile: profile
			)
			return .init(category: category, items: target.excludedProfileIDs.contains(profile.id) ? [] : [item])
		}
		return .init(
			sourceID: sourceID,
			snapshotID: snapshot,
			destination: target,
			categories: categories,
			profiles: profiles
		)
	}
}
