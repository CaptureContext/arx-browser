import AppUI
import BrowserCore
import DefaultBrowserClient
import Foundation
import MigrationAssistant
import MigrationAssistantFeature
import OnboardingFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

@Suite(.dependencies)
@MainActor
internal struct OnboardingCheckMigrationTests {
	@Test
	internal func rehearsalPacesCommitsBySizeAndAllowsAZeroDelay() {
		let base = Duration.milliseconds(445)
		#expect(OnboardingCheckMigration.commitDuration(
			base: .zero,
			items: 300,
			outcome: .large
		)
		== .zero)
		#expect(
			OnboardingCheckMigration.commitDuration(
				base: base,
				items: 7,
				outcome: .success
			)
			== .milliseconds(494)
		)
		#expect(
			OnboardingCheckMigration.commitDuration(
				base: base,
				items: 90,
				outcome: .success
			)
			== .milliseconds(760)
		)
		#expect(
			OnboardingCheckMigration.commitDuration(
				base: base,
				items: 90,
				outcome: .large
			)
			== .milliseconds(3800)
		)
	}

	@Test
	internal func aFailedImportIsBusyUntilItsReportAndRetriesTheSamePlan() async throws {
		let outcome: LockIsolated<OnboardingCheckMigration.Outcome> = .init(.failure)
		let updates: LockIsolated<[BrowserOrganization]> = .init([])
		let store = makeStore(outcome: outcome, updates: updates) {
			// Change the next run's response as soon as this retry commits its first
			// category. The remaining categories must keep the response it started with.
			outcome.setValue(.failure)
		}
		await store.send(.ui(.task)).finish()
		#expect(store.selectedSource?.name == "Arc")
		#expect(store.selectedSource?.applicationIdentifier == "company.thebrowser.Browser")
		let preview = try #require(store.preview)
		#expect(preview.profiles.map(\.name)
		== [
			String.localized(.appUI.profile.createPlaceholder),
			String.localized(.appUI.settings.example.profileName),
		])
		#expect(store.preview?.categories.map(\.tabCount) == [7, 24, 6, 18])
		#expect(updates.value.isEmpty)

		let first = store.send(.ui(.bring))
		let plan = try #require(store.plan)
		#expect(!store.canClose)
		#expect(!store.canRetry)
		store.send(.ui(.customize))
		#expect(store.migration == nil)
		await first.finish()
		#expect(store.report?.outcome == .failed)
		#expect(store.report?.retryableCategories == plan.categories)
		#expect(store.canClose)
		#expect(store.canRetry)
		#expect(updates.value.isEmpty)

		outcome.setValue(.success)
		let retry = store.send(.ui(.retry))
		#expect(store.plan == plan)
		#expect(!store.canClose)
		await retry.finish()
		#expect(outcome.value == .failure)
		#expect(store.isCompleted)
		#expect(store.canClose)
		#expect(!store.canRetry)
		#expect(store.report?.importedCount == 55)
		// The history batch is recorded by the check ledger, never the browser's history.
		#expect(updates.value.map { $0.tabs.count } == [7, 31, 37, 37])
		let result = try #require(updates.value.last)
		#expect(result.profiles.map(\.name) == ["Home"] + preview.profiles.map(\.name))
		#expect(result.spaces.map(\.name) == ["Home"] + preview.spaces.map(\.name))
	}

	@Test
	internal func configureUsesOnlyTheChosenSampleProfilesAndCategories() async throws {
		let updates: LockIsolated<[BrowserOrganization]> = .init([])
		let store = makeStore(updates: updates)
		await store.send(.ui(.task)).finish()
		#expect(store.sources.map(\.id.rawValue)
		== [
			"search", "yab", "safari", "arc", "chrome", "helium", "ardia", "cra", "dia",
		])
		#expect(store.sources.allSatisfy { !$0.offersCredentials && !$0.requiresFullDiskAccess })
		#expect(OnboardingCheckMigration.browserName(for: store.state) == "Arc")
		store.send(.ui(.customize))
		await store.send(.migration(.ui(.selectSource(.search)))).finish()
		#expect(OnboardingCheckMigration.browserName(for: store.state) == "Search")
		store.send(.migration(.ui(.toggleCategory(.openTabs))))
		#expect(store.migration?.canClearExistingData == false)
		store.send(.migration(.ui(.toggleCredentials)))
		#expect(store.migration?.credentials == nil)
		await store.send(.migration(.ui(.inspect))).finish()
		#expect(store.migration?.preview?.importableCount == 17)
		await store.send(.migration(.ui(.toggleProfile("search.work")))).finish()
		#expect(store.migration?.preview?.importableCount == 9)
		store.send(.migration(.ui(.renameProfile("search.personal", "Horizon"))))
		#expect(updates.value.isEmpty)

		let run = store.send(.migration(.ui(.startImport)))
		#expect(!store.canClose)
		await run.finish()
		#expect(store.migration?.report?.importedCount == 9)
		#expect(store.migration?.progress?.fractionCompleted == 1)
		#expect(store.canClose)
		let result = try #require(updates.value.last)
		#expect(result.profiles.map(\.name) == ["Home", "Horizon"])
		#expect(result.spaces.map(\.name) == ["Home", String.localized(.appUI.chat.recentsToday)])
		#expect(result.tabs.count == 9)
		#expect(OnboardingCheckMigration.importedCount(for: store.state) == 9)
		await store.send(.migration(.ui(.done))).finish()
		#expect(store.migration == nil)
		#expect(store.isCompleted)
		#expect(OnboardingCheckMigration.browserName(for: store.state) == "Search")
		#expect(OnboardingCheckMigration.importedCount(for: store.state) == 9)
	}

	@Test
	internal func noBrowsersAlsoKeepsConfigureEmptyAndRejectsFiles() async {
		let updates: LockIsolated<[BrowserOrganization]> = .init([])
		let store = makeStore(outcome: .init(.noBrowsers), updates: updates)
		await store.send(.ui(.task)).finish()
		#expect(store.sources.isEmpty)
		#expect(store.unsupportedBrowsers.isEmpty)
		#expect(!store.canImport)
		store.send(.ui(.customize))
		await store.send(.migration(.ui(.fileChosen(URL(filePath: "/sample.json"))))).finish()
		#expect(store.migration?.problem == .unreadableFile)
		#expect(store.migration?.sources.isEmpty == true)
		#expect(store.migration?.canInspect == false)
		#expect(updates.value.isEmpty)
	}

	private func makeStore(
		outcome: LockIsolated<OnboardingCheckMigration.Outcome> = .init(.success),
		updates: LockIsolated<[BrowserOrganization]>,
		afterCommit: @escaping @Sendable () -> Void = {}
	) -> StoreOf<OnboardingImport> {
		let destination = MigrationDestination(
			profileID: .init(rawValue: UUID(0)),
			spaceID: .init(rawValue: UUID(1))
		)
		let organization = BrowserOrganization(
			profiles: [.init(id: destination.profileID, name: "Home")],
			spaces: [.init(
				id: destination.spaceID,
				profileID: destination.profileID,
				name: "Home"
			)]
		)
		let initial = OnboardingImport.State(destination: destination)
		return Store(initialState: initial, reducer: OnboardingImport.init) {
			$0.defaultBrowser = .unavailable
			$0.uuid = .incrementing
			$0.date = .constant(Date(timeIntervalSince1970: 0))
			OnboardingCheckMigration.install(
				in: &$0,
				organization: organization,
				outcome: { outcome.value },
				stepDelay: .zero,
				onImport: { updated in
					updates.withValue { $0.append(updated) }
					afterCommit()
				}
			)
		}
	}
}
