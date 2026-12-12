import BrowserCore
import Foundation
import Testing
import WorkspaceSync
import _ComposableArchitecture
import _TestSupport

@testable import OnboardingFeature

/// "Sync with iCloud" (DEV-1215) over a fake `WorkspaceSyncClient`: iCloud is never reached.
@Suite(.dependencies)
@MainActor
internal struct OnboardingICloudTests {
	private static let lastUsedSpace: UUID = .init(42)

	// MARK: - Flow

	@Test
	internal func theStepFollowsWelcomeOnlyWhenOffered() {
		#expect(
			OnboardingFlow.steps(offersICloud: true) == [.welcome, .iCloud] + OnboardingFlow.steps.dropFirst()
		)
		#expect(!OnboardingFlow.steps(offersICloud: false).contains(.iCloud))
		#expect(!OnboardingFeature.State().steps.contains(.iCloud))
		#expect(OnboardingFeature.State(offersICloud: true).steps.contains(.iCloud))
		// Settings' single steps never hold Default back, so they never list it.
		#expect(!OnboardingFeature.Mode.flow.steps.contains(.iCloud))
	}

	@Test
	internal func withoutAnAccountThePageStepsAside() async {
		let sync: SyncDouble = .init(account: false)
		let store = makeStore(sync)

		await store.send(.page(.iCloud(.ui(.task))))
		await store.receive(\.page.iCloud.event.accountChecked) {
			$0.page = .iCloud(.init(phase: .finished(.unavailable)))
		}
		await store.receive(\.page.iCloud.delegate.resolved, .unavailable) {
			$0.iCloudResolution = .unavailable
			$0.index = 2
			$0.page = .migration(.init())
			$0.importWasShown = true
		}
		await store.receive(\.delegate.iCloudResolved, .unavailable)
		#expect(store.state.completedSteps == [.welcome])
		#expect(sync.joins.value == 0)
	}

	// MARK: - First connection

	@Test
	internal func firstConnectionKeepsCategoryChangesLocalAcrossBack() async throws {
		let available: [SyncCategory] = [.organization, .preferences, .history]
		let sync: SyncDouble = .init(
			available: available,
			selected: [.organization, .preferences, .archive]
		)
		let store = makeStore(sync)
		let initial: OnboardingICloud.Selection = .init(
			available: available,
			enabled: [.organization, .preferences]
		)
		try await ready(store, selection: initial)
		#expect(store.state.page.iCloud?.selection?.enabled == [.organization, .preferences])

		// Neither a direct Sync nor a toggle on the prompt bypasses the chooser.
		await store.send(.page(.iCloud(.ui(.sync))))
		await store.send(.page(.iCloud(.ui(.toggleCategory(.history)))))
		await store.send(.page(.iCloud(.ui(.chooseCategories)))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: initial))
		}
		await store.send(.page(.iCloud(.ui(.toggleCategory(.archive)))))
		let organization: OnboardingICloud.Selection = .init(available: available, enabled: [.organization])
		await store.send(.page(.iCloud(.ui(.toggleCategory(.preferences))))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: organization))
		}
		let edited: OnboardingICloud.Selection = .init(available: available, enabled: [.history, .organization])
		await store.send(.page(.iCloud(.ui(.toggleCategory(.history))))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: edited))
		}
		#expect(store.state.page.iCloud?.selection?.stages == [.organization, .history])

		await store.send(.ui(.back))
		await store.receive(\.page.iCloud.ui.backToPrompt) {
			$0.page = .iCloud(.init(phase: .ready, selection: edited))
		}
		#expect(store.state.step == .iCloud)
		#expect(store.state.iCloudResolution == nil)
		await store.send(.page(.iCloud(.ui(.sync))))
		await store.send(.page(.iCloud(.ui(.chooseCategories)))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: edited))
		}
		await store.finish()
		#expect(sync.accountChecks.value == 1)
		#expect(sync.joins.value == 0)
		#expect(sync.selections.value.isEmpty)
	}

	@Test(arguments: [false, true])
	internal func emptySelectionRefusesSyncAndAllowsNotNow(startsEmpty: Bool) async throws {
		let initial: OnboardingICloud.Selection = .init(
			available: [.organization],
			enabled: startsEmpty ? [] : [.organization]
		)
		let sync: SyncDouble = .init(available: initial.available, selected: initial.enabled)
		let store = makeStore(sync)
		try await ready(store, selection: initial)
		await store.send(.page(.iCloud(.ui(.chooseCategories)))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: initial))
		}

		let empty: OnboardingICloud.Selection = .init(available: initial.available, enabled: [])
		if !startsEmpty {
			await store.send(.page(.iCloud(.ui(.toggleCategory(.organization))))) {
				$0.page = .iCloud(.init(phase: .choosing, selection: empty))
			}
		}
		await store.send(.page(.iCloud(.ui(.sync))))
		await store.send(.page(.iCloud(.ui(.notNow)))) {
			$0.page = .iCloud(.init(phase: .finished(.notNow), selection: empty))
		}
		await store.receive(\.page.iCloud.delegate.resolved, .notNow) {
			$0.iCloudResolution = .notNow
			$0.index = 2
			$0.page = .migration(.init())
			$0.importWasShown = true
		}
		await store.receive(\.delegate.iCloudResolved, .notNow)
		#expect(store.state.completedSteps == [.welcome])
		#expect(sync.joins.value == 0)
		#expect(sync.selections.value.isEmpty)
	}

	@Test
	internal func retryUsesTheSameConsentThroughProgressAndAdoption() async throws {
		let initial: OnboardingICloud.Selection = .init(
			available: [.organization, .preferences, .history],
			enabled: [.organization]
		)
		let message: String = "Could not save the selection."
		let sync: SyncDouble = .init(
			available: initial.available,
			selected: initial.enabled,
			events: [.failed(message)]
		)
		let store = makeStore(sync)
		try await ready(store, selection: initial)
		await store.send(.page(.iCloud(.ui(.chooseCategories)))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: initial))
		}
		let chosen: OnboardingICloud.Selection = .init(
			available: initial.available,
			enabled: [.organization, .history]
		)
		await store.send(.page(.iCloud(.ui(.toggleCategory(.history))))) {
			$0.page = .iCloud(.init(phase: .choosing, selection: chosen))
		}

		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil), selection: chosen))
		}
		await store.receive(\.page.iCloud.event.sync, .failed(message)) {
			$0.page = .iCloud(.init(phase: .failed(message), selection: chosen))
		}
		#expect(sync.selections.value == [chosen.enabled])
		#expect(!store.state.canGoBack)
		#expect(store.state.page.iCloud?.offersContinueWithoutWaiting == true)
		await store.send(.ui(.back))
		await store.send(.page(.iCloud(.ui(.backToPrompt))))
		await store.send(.page(.iCloud(.ui(.toggleCategory(.preferences)))))
		await store.send(.page(.iCloud(.ui(.notNow))))

		sync.events = [
			.fetching(.organization),
			.fetching(.history),
			.finished(.init(hasWorkspace: true, lastUsedSpaceID: Self.lastUsedSpace)),
		]
		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil), selection: chosen))
		}
		for category in chosen.stages {
			await store.receive(\.page.iCloud.event.sync, .fetching(category)) {
				$0.page = .iCloud(.init(phase: .syncing(category), selection: chosen))
			}
			#expect(!store.state.canGoBack)
		}
		let adopted: OnboardingICloud.Resolution = .adopted(lastUsedSpaceID: Self.lastUsedSpace)
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .finished(adopted), selection: chosen))
		}
		await store.receive(\.page.iCloud.delegate.resolved, adopted) {
			$0.didCheckForWorkspace = true
			$0.iCloudResolution = adopted
			$0.completedSteps = [.welcome, .iCloud]
		}
		await store.receive(\.delegate.stepCompleted, .iCloud)
		await store.receive(\.delegate.iCloudResolved, adopted)
		#expect(!store.state.canGoBack)
		await store.send(.ui(.back))
		#expect(store.state.workspaceCameFromICloud)
		#expect(sync.selections.value == [chosen.enabled, chosen.enabled])
		#expect(sync.joins.value == 0)
		#expect(sync.accountChecks.value == 1)
	}

	// MARK: - The three outcomes

	@Test
	internal func iCloudsWorkspaceIsAdoptedAndTheImportSaysSo() async throws {
		let sync: SyncDouble = .init(events: [
			.fetching(.organization),
			.fetching(.preferences),
			.finished(.init(hasWorkspace: true, lastUsedSpaceID: Self.lastUsedSpace)),
		])
		let store = makeStore(sync)
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil)))
		}
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .syncing(.organization)))
		}
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .syncing(.preferences)))
		}
		let adopted: OnboardingICloud.Resolution = .adopted(lastUsedSpaceID: Self.lastUsedSpace)
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .finished(adopted)))
		}
		await store.receive(\.page.iCloud.delegate.resolved, adopted) {
			$0.iCloudResolution = adopted
			$0.completedSteps = [.welcome, .iCloud]
		}
		await store.receive(\.delegate.stepCompleted, .iCloud)
		await store.receive(\.delegate.iCloudResolved, adopted)
		#expect(sync.joins.value == 1)
		#expect(store.state.workspaceCameFromICloud)

		// Opening Arx is primary. Continue Setup still permits non-synced categories.
		#expect(store.state.step == .iCloud)
		#expect(!store.state.canGoBack)
		await store.send(.ui(.continueSetup)) {
			$0.index = 2
			$0.page = .migration(.init(workspaceCameFromICloud: true))
			$0.importWasShown = true
		}
		let migration = try #require(store.state.page.migration)
		#expect(migration.workspaceCameFromICloud)
		#expect(!store.state.canGoBack)
		await store.send(.ui(.back))
		#expect(store.state.step == .migration)
		#expect(sync.accountChecks.value == 1)
	}

	@Test
	internal func anEmptyICloudKeepsDefaultAsTheStarter() async throws {
		let sync: SyncDouble = .init(events: [
			.fetching(.organization),
			.finished(.init(hasWorkspace: false)),
		])
		let store = makeStore(sync)
		store.exhaustivity = .off
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.sync))))
		await store.receive(\.delegate.iCloudResolved, .empty)
		#expect(store.state.completedSteps == [.welcome, .iCloud])
		#expect(store.state.step == .migration)
		#expect(!store.state.workspaceCameFromICloud)
	}

	@Test
	internal func aSlowFetchOffersContinueWithoutWaiting() async throws {
		let clock: TestClock<Duration> = .init()
		let sync: SyncDouble = .init(events: [.fetching(.organization)], staysOpen: true)
		let store = makeStore(sync) { $0.continuousClock = clock }
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil)))
		}
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .syncing(.organization)))
		}

		// Nothing to press before it's slow.
		#expect(!store.state.canGoBack)
		await store.send(.ui(.back))
		await store.send(.page(.iCloud(.ui(.continueWithoutWaiting))))
		await store.send(.page(.iCloud(.ui(.notNow))))

		await clock.advance(by: OnboardingICloud.patience)
		await store.receive(\.page.iCloud.event.becameSlow) {
			$0.page = .iCloud(.init(phase: .syncing(.organization), isSlow: true))
		}

		await store.send(.page(.iCloud(.ui(.continueWithoutWaiting)))) {
			$0.page = .iCloud(.init(phase: .finished(.continuedWithoutWaiting)))
		}
		await store.receive(\.page.iCloud.delegate.resolved, .continuedWithoutWaiting) {
			$0.iCloudResolution = .continuedWithoutWaiting
			$0.completedSteps = [.welcome, .iCloud]
			$0.index = 2
			$0.page = .migration(.init())
			$0.importWasShown = true
		}
		await store.receive(\.delegate.stepCompleted, .iCloud)
		await store.receive(\.delegate.iCloudResolved, .continuedWithoutWaiting)

		// Onboarding stopped waiting; the fetch it started was cancelled with the page.
		await store.finish()
		#expect(sync.cancellations.value == 1)
	}

	@Test
	internal func offlineOffersTryAgainAndContinueWithoutWaiting() async throws {
		let sync: SyncDouble = .init(events: [.unavailable])
		let store = makeStore(sync)
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil)))
		}
		await store.receive(\.page.iCloud.event.sync, .unavailable) {
			$0.page = .iCloud(.init(phase: .failed(nil)))
		}
		#expect(store.state.page.iCloud?.offersContinueWithoutWaiting == true)

		// Try again runs the join again.
		sync.events = [.failed("The network connection was lost.")]
		await store.send(.page(.iCloud(.ui(.sync)))) {
			$0.page = .iCloud(.init(phase: .syncing(nil)))
		}
		await store.receive(\.page.iCloud.event.sync) {
			$0.page = .iCloud(.init(phase: .failed("The network connection was lost.")))
		}
		#expect(sync.joins.value == 2)

		store.exhaustivity = .off
		await store.send(.page(.iCloud(.ui(.continueWithoutWaiting))))
		await store.receive(\.delegate.iCloudResolved, .continuedWithoutWaiting)
		#expect(store.state.step == .migration)
	}

	@Test
	internal func aJoinStartedBeforeARelaunchResumesInsteadOfAskingAgain() async throws {
		// Sync with iCloud turned sync on, then Arx quit before the fetch ended.
		let sync: SyncDouble = .init(
			syncIsOn: true,
			selected: [.history],
			events: [.finished(.init(hasWorkspace: false))]
		)
		let store = makeStore(sync)
		store.exhaustivity = .off

		await store.send(.page(.iCloud(.ui(.task))))
		await store.receive(\.page.iCloud.event.accountChecked) {
			$0.page = .iCloud(.init(phase: .syncing(nil)))
		}
		await store.receive(\.delegate.iCloudResolved, .empty)
		#expect(sync.joins.value == 1)
		#expect(sync.selections.value.isEmpty)
	}

	// MARK: - Not now

	@Test
	internal func notNowMovesOnWithoutFinishingTheStep() async throws {
		let sync: SyncDouble = .init()
		let store = makeStore(sync)
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.notNow)))) {
			$0.page = .iCloud(.init(phase: .finished(.notNow)))
		}
		await store.receive(\.page.iCloud.delegate.resolved, .notNow) {
			$0.iCloudResolution = .notNow
			$0.index = 2
			$0.page = .migration(.init())
			$0.importWasShown = true
		}
		await store.receive(\.delegate.iCloudResolved, .notNow)
		#expect(store.state.completedSteps == [.welcome])
		#expect(sync.joins.value == 0)
	}

	@Test
	internal func leavingTheUndecidedPageIsNotNow() async throws {
		let sync: SyncDouble = .init()
		let store = makeStore(sync)
		try await ready(store)

		await store.send(.ui(.back)) {
			$0.iCloudResolution = .notNow
			$0.index = 0
			$0.direction = .backward
			$0.page = .welcome(.init())
		}
		await store.receive(\.delegate.iCloudResolved, .notNow)
		#expect(store.state.completedSteps == [.welcome])
	}

	@Test
	internal func leavingWhileSyncingGoesOnWithoutWaiting() async throws {
		let sync: SyncDouble = .init(events: [.fetching(.organization)], staysOpen: true)
		let store = makeStore(sync) { $0.continuousClock = TestClock<Duration>() }
		store.exhaustivity = .off
		try await ready(store)

		await store.send(.page(.iCloud(.ui(.sync))))
		await store.receive(\.page.iCloud.event.sync)
		await store.send(.ui(.skip))
		await store.receive(\.delegate.iCloudResolved, .continuedWithoutWaiting)
		#expect(store.state.completedSteps == [.welcome, .iCloud])
		await store.finish()
		#expect(sync.cancellations.value == 1)
	}

	// MARK: - Helpers

	/// The flow after the welcome page, on "Sync with iCloud".
	private func makeStore(
		_ sync: SyncDouble,
		dependencies: (inout DependencyValues) -> Void = { _ in }
	) -> TestStoreOf<OnboardingFeature> {
		let initial = OnboardingFeature.State(completedSteps: [.welcome], offersICloud: true)
		return TestStore(initialState: initial, reducer: OnboardingFeature.init) {
			$0.workspaceSync = sync.client

			// Never advanced unless a test says so: the fetch is never slow by itself.
			$0.continuousClock = TestClock<Duration>()
			dependencies(&$0)
		}
	}

	/// Appears, and finds an account.
	private func ready(
		_ store: TestStoreOf<OnboardingFeature>,
		selection: OnboardingICloud.Selection? = nil
	) async throws {
		#expect(store.state.step == .iCloud)
		#expect(store.state.page == .iCloud(.init()))
		await store.send(.page(.iCloud(.ui(.task))))
		await store.receive(\.page.iCloud.event.accountChecked) {
			$0.page = .iCloud(.init(phase: .ready, selection: selection))
		}
	}
}

/// A `WorkspaceSyncClient` whose onboarding join plays back `events`.
private final class SyncDouble: @unchecked Sendable {
	let account: Bool

	private let status: WorkspaceSyncStatus
	var events: [OnboardingSyncEvent]

	/// The join stream stays open after `events`, as a fetch still running.
	let staysOpen: Bool

	/// Count joins using saved settings separately from attempts with a new selection.
	let joins: LockIsolated<Int> = .init(0)
	internal let selections: LockIsolated<[Set<SyncCategory>]> = .init([])
	let accountChecks: LockIsolated<Int> = .init(0)
	let cancellations: LockIsolated<Int> = .init(0)

	init(
		account: Bool = true,
		syncIsOn: Bool = false,
		available: [SyncCategory] = SyncCategory.allCases,
		selected: Set<SyncCategory>? = nil,
		events: [OnboardingSyncEvent] = [],
		staysOpen: Bool = false
	) {
		self.account = account
		self.status = .init(
			isEnabled: syncIsOn,
			availableCategories: available,
			onboardingSelection: selected
		)
		self.events = events
		self.staysOpen = staysOpen
	}

	var client: WorkspaceSyncClient {
		var client: WorkspaceSyncClient = .unavailable
		client.isAvailable = { true }
		client.setEnabled = { _ in Issue.record("Onboarding changed the sync setting outside the join") }
		client.setCategory = { _, _ in Issue.record("Onboarding wrote a category outside the join") }
		client.statusUpdates = { [status] in
			AsyncStream { continuation in
				continuation.yield(status)
				continuation.finish()
			}
		}
		client.accountIsAvailable = { [self] in
			accountChecks.withValue { $0 += 1 }
			return account
		}
		client.joinFromOnboarding = { [self] turningSyncOn in

			// The page always turns sync on; only AppFeature's background wait doesn't.
			#expect(turningSyncOn)
			joins.withValue { $0 += 1 }
			return playback()
		}
		client.joinWithSelection = { [self] categories in
			selections.withValue { $0.append(categories) }
			return playback()
		}
		return client
	}

	private func playback() -> AsyncStream<OnboardingSyncEvent> {
		let events: [OnboardingSyncEvent] = events
		let staysOpen: Bool = staysOpen
		return AsyncStream { continuation in
			for event in events {
				continuation.yield(event)
			}
			continuation.onTermination = { [self] termination in
				if case .cancelled = termination {
					cancellations.withValue { $0 += 1 }
				}
			}
			if !staysOpen {
				continuation.finish()
			}
		}
	}
}
