import BrowserCore
import Foundation
import MigrationAssistant
import MigrationAssistantFeature
@testable import OnboardingFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@Suite(.dependencies)
@MainActor
internal struct OnboardingFeatureTests {
	private static let beforeTour: [OnboardingStep] = [.welcome, .migration, .appearance, .search]

	// MARK: - Paging

	@Test
	internal func firstLaunchOpensTheWelcomePage() {
		let state = OnboardingFeature.State()

		#expect(state.steps == OnboardingFlow.steps)
		#expect(state.step == .welcome)
		#expect(state.page == .welcome(.init()))
		#expect(!state.canGoBack)
		#expect(state.showsProgress)
	}

	@Test
	internal func getStartedFinishesTheWelcomeStepAndMovesOn() async {
		let store = TestStore(initialState: OnboardingFeature.State()) {
			OnboardingFeature()
		}

		await store.send(.page(.welcome(.ui(.getStarted))))
		await store.receive(\.page.welcome.delegate.finished) {
			$0.completedSteps = [.welcome]
			$0.index = 1
			$0.page = .migration(.init())
			$0.importWasShown = true
		}
		await store.receive(\.delegate.stepCompleted)
	}

	@Test
	internal func continueAndBackMoveThroughAnUnfinishedImportWithoutRecordingIt() async {
		let completed: [OnboardingStep] = [.welcome]
		let store = TestStore(initialState: OnboardingFeature.State(completedSteps: completed)) {
			OnboardingFeature()
		}
		#expect(store.state.step == .migration)

		await store.send(.ui(.continueSetup)) {
			$0.index = 2
			$0.page = .appearance
		}
		await store.send(.ui(.back)) {
			$0.index = 1
			$0.page = .migration(.init())
			$0.direction = .backward
		}
		await store.send(.ui(.continueSetup)) {
			$0.index = 2
			$0.page = .appearance
			$0.direction = .forward
		}
		#expect(store.state.completedSteps == completed)
	}

	@Test
	internal func searchAndAppearanceOnlyReportEachChoiceOnce() async {
		let store = TestStore(
			initialState: OnboardingFeature.State(completedSteps: [.welcome, .migration]),
			reducer: OnboardingFeature.init
		)
		#expect(store.state.step == .appearance)
		await store.send(.ui(.continueSetup)) {
			$0.index = 3
			$0.page = .search
			$0.completedSteps.append(.appearance)
		}
		await store.receive(\.delegate.stepCompleted, .appearance)
		await store.send(.ui(.back)) {
			$0.index = 2
			$0.page = .appearance
			$0.direction = .backward
		}
		await store.send(.ui(.continueSetup)) {
			$0.index = 3
			$0.page = .search
			$0.direction = .forward
		}
		await store.send(.ui(.continueSetup)) {
			$0.index = 4
			$0.page = .tour(.init())
			$0.completedSteps.append(.search)
		}
		await store.receive(\.delegate.stepCompleted, .search)
	}

	// MARK: - Tour

	@Test
	internal func continueStepsThroughTheTourPagesAndFinishesTheTourAfterTheLast() async {
		let store = TestStore(
			initialState: OnboardingFeature.State(completedSteps: Self.beforeTour),
			reducer: OnboardingFeature.init
		)
		#expect(store.state.step == .tour)
		#expect(store.state.page.tour?.page == .commandBar)

		for index in 1..<OnboardingTour.Page.allCases.count {
			await store.send(.ui(.continueSetup)) {
				$0.page = .tour(.init(index: index))
			}
		}
		#expect(store.state.page.tour?.page == .littleArx)
		#expect(store.state.completedSteps == Self.beforeTour)

		await store.send(.ui(.continueSetup)) {
			$0.index = 5
			$0.page = .defaultBrowser(.init())
			$0.completedSteps.append(.tour)
		}
		await store.receive(\.delegate.stepCompleted, .tour)
	}

	@Test
	internal func backMovesBetweenTourPagesAndReturnsToTheLastOneFromTheNextStep() async {
		let store = TestStore(
			initialState: OnboardingFeature.State(completedSteps: Self.beforeTour + [.tour])
		) {
			OnboardingFeature()
		}
		#expect(store.state.step == .defaultBrowser)

		await store.send(.ui(.back)) {
			$0.index = 4
			$0.page = .tour(.init(index: OnboardingTour.Page.allCases.count - 1))
			$0.direction = .backward
		}
		for index in (0..<(OnboardingTour.Page.allCases.count - 1)).reversed() {
			await store.send(.ui(.back)) {
				$0.page = .tour(.init(index: index))
			}
		}
		#expect(store.state.canGoBack)

		await store.send(.ui(.back)) {
			$0.index = 3
			$0.page = .search
		}
		await store.send(.ui(.back)) {
			$0.index = 2
			$0.page = .appearance
		}

		// A completed import is a one-way boundary.
		#expect(!store.state.canGoBack)
		await store.send(.ui(.back))
	}

	@Test
	internal func skipLeavesTheWholeTourWithoutRecordingIt() async {
		var state = OnboardingFeature.State(completedSteps: Self.beforeTour)
		state.page = .tour(.init(index: 1))
		let store = TestStore(
			initialState: state,
			reducer: OnboardingFeature.init
		)
		await store.send(.ui(.skip)) {
			$0.index = 5
			$0.page = .defaultBrowser(.init())
		}
		#expect(store.state.completedSteps == Self.beforeTour)
	}

	@Test
	internal func progressCountsEveryTourPage() {
		let pages: Int = OnboardingTour.Page.allCases.count
		let total: Int = OnboardingFlow.steps.count - 1 + pages
		var state = OnboardingFeature.State(completedSteps: Self.beforeTour)
		#expect(state.progress == .init(count: total, current: 4))

		state.page = .tour(.init(index: 2))
		#expect(state.progress == .init(count: total, current: 6))

		let after = OnboardingFeature.State(completedSteps: Self.beforeTour + [.tour])
		#expect(after.progress == .init(count: total, current: 4 + pages))
	}

	@Test
	internal func theTourOpenedOnItsOwnPagesWithBackAndClosesAfterTheLastPage() async {
		let store = TestStore(initialState: OnboardingFeature.State(mode: .step(.tour))) {
			OnboardingFeature()
		}
		#expect(!store.state.canGoBack)
		#expect(store.state.progress == .init(count: OnboardingTour.Page.allCases.count, current: 0))

		await store.send(.ui(.continueSetup)) {
			$0.page = .tour(.init(index: 1))
		}
		#expect(store.state.canGoBack)

		await store.send(.ui(.back)) {
			$0.page = .tour(.init(index: 0))
			$0.direction = .backward
		}
		await store.send(.ui(.skip))
		await store.receive(\.delegate.dismissed)
	}

	@Test
	internal func skipMovesOnWithoutRecordingTheStep() async {
		let completed: [OnboardingStep] = [.welcome]
		let store = TestStore(initialState: OnboardingFeature.State(completedSteps: completed)) {
			OnboardingFeature()
		}

		await store.send(.ui(.skip)) {
			$0.index = 2
			$0.page = .appearance
		}
		#expect(store.state.completedSteps == completed)
	}

	@Test
	internal func skipSetupOnTheWelcomePageHandsOffWithoutRecording() async {
		let store = TestStore(initialState: OnboardingFeature.State()) {
			OnboardingFeature()
		}

		await store.send(.ui(.skipSetup))
		await store.receive(\.delegate.handOff)
		#expect(store.state.completedSteps.isEmpty)
	}

	@Test
	internal func skippingTheOptionalCardLeavesItUnrecordedAndHandsOffWithTheImportedSpace() async {
		let space = Space.ID(rawValue: UUID(9))
		let completed: [OnboardingStep] = Array(OnboardingFlow.steps.dropLast(2))
		let store = TestStore(initialState: OnboardingFeature.State(completedSteps: completed)) {
			OnboardingFeature()
		}
		#expect(store.state.step == .member)

		await store.send(.event(.importCreatedSpace(space))) {
			$0.importedSpaceID = space
		}
		await store.send(.ui(.skip)) {
			$0.index += 1
			$0.page = .ready
		}
		#expect(store.state.completedSteps == completed)
		await store.send(.ui(.continueSetup)) {
			$0.completedSteps.append(.ready)
		}
		await store.receive(\.delegate.stepCompleted, .ready)
		await store.receive(\.delegate.handOff, space)
	}

	@Test
	internal func acceptingTheOptionalCardRecordsItBeforeOpeningArx() async {
		let completed: [OnboardingStep] = Array(OnboardingFlow.steps.dropLast(2))
		let store = TestStore(
			initialState: OnboardingFeature.State(completedSteps: completed),
			reducer: OnboardingFeature.init
		)
		await store.send(.ui(.continueSetup)) {
			$0.index += 1
			$0.page = .ready
			$0.completedSteps.append(.member)
		}
		await store.receive(\.delegate.stepCompleted, .member)
		await store.send(.ui(.continueSetup)) {
			$0.completedSteps.append(.ready)
		}
		await store.receive(\.delegate.stepCompleted, .ready)
		await store.receive(\.delegate.handOff, nil)
	}

	// MARK: - Keyboard navigation

	@Test
	internal func plainReturnOnlyAdvancesAnAvailablePrimaryAction() {
		for step in [OnboardingStep.welcome, .appearance, .search, .ready] {
			let state = OnboardingFeature.State(mode: .step(step))
			#expect(state.allowsReturn(hasMemberNumber: false))
		}
		for step in [OnboardingStep.iCloud, .connectAgent, .outsideAgents, .migration, .defaultBrowser, .tour] {
			let state = OnboardingFeature.State(mode: .step(step))
			#expect(!state.allowsReturn(hasMemberNumber: true))
		}
		let member = OnboardingFeature.State(mode: .step(.member))
		#expect(!member.allowsReturn(hasMemberNumber: false))
		#expect(member.allowsReturn(hasMemberNumber: true))

		var browser = OnboardingFeature.State(mode: .step(.defaultBrowser))
		browser.page = .defaultBrowser(.init(status: .otherBrowser("Safari")))
		#expect(browser.allowsReturn(hasMemberNumber: false))
		browser.page = .defaultBrowser(.init(status: .otherBrowser("Safari"), isRequesting: true))
		#expect(!browser.allowsReturn(hasMemberNumber: false))
	}

	@Test
	internal func returnCannotSkipTheOpenCommandBarOrAnUnfinishedImport() {
		var state = OnboardingFeature.State(mode: .step(.tour))
		var tour = OnboardingTour.State(pages: [.commandBar])
		tour.practice.completed = true
		state.page = .tour(tour)
		#expect(state.allowsReturn(hasMemberNumber: false))
		tour.practice.commandVisible = true
		state.page = .tour(tour)
		#expect(!state.allowsReturn(hasMemberNumber: false))

		var migration = migrating()
		#expect(!migration.allowsReturn(hasMemberNumber: false))
		migration.page = .migration(finished(.failed))
		#expect(!migration.allowsReturn(hasMemberNumber: false))
		migration.page = .migration(finished(.completed))
		#expect(migration.allowsReturn(hasMemberNumber: false))
	}

	// MARK: - Resuming

	@Test(
		arguments: [
			([], OnboardingStep.welcome),
			([.welcome], .migration),
			([.welcome, .tour], .migration),
			([.welcome, .migration], .appearance),
			([.welcome, .tour, .migration], .appearance),
			([.welcome, .migration, .appearance], .search),
			([.welcome, .migration, .appearance, .search], .tour),
			([.welcome, .migration, .appearance, .search, .tour], .defaultBrowser),
			(OnboardingFlow.steps, .welcome),
		] as [([OnboardingStep], OnboardingStep)]
	)
	internal func reopeningResumesAtTheFirstUnfinishedStep(
		completed: [OnboardingStep],
		expected: OnboardingStep
	) {
		let state = OnboardingFeature.State(completedSteps: completed)

		#expect(state.step == expected)
		#expect(state.index == OnboardingFlow.steps.firstIndex(of: expected))
	}

	// MARK: - Single steps

	@Test
	internal func aStepOpenedOnItsOwnClosesWhenDone() async {
		let store = TestStore(initialState: OnboardingFeature.State(mode: .step(.defaultBrowser))) {
			OnboardingFeature()
		}
		#expect(store.state.steps == [.defaultBrowser])
		#expect(!store.state.canGoBack)
		#expect(!store.state.showsProgress)

		await store.send(.ui(.back))
		await store.send(.ui(.continueSetup))
		await store.receive(\.delegate.dismissed)
	}

	// MARK: - Dismissal

	@Test
	internal func dismissDelegatesWithoutRecordingCompletedSteps() async {
		let store = TestStore(initialState: OnboardingFeature.State(completedSteps: [.welcome])) {
			OnboardingFeature()
		}

		await store.send(.ui(.dismiss))
		await store.receive(\.delegate.dismissed)
		#expect(store.state.completedSteps == [.welcome])
	}

	@Test
	internal func dismissIsRefusedWhileAnImportIsRunning() async {
		var state = migrating()
		var migration = MigrationAssistantFeature.State(destination: destination)
		migration.phase = .importing
		state.page = .migration(.init(destination: destination, migration: migration))
		let store = TestStore(initialState: state) { OnboardingFeature() }

		#expect(!store.state.canClose)
		await store.send(.ui(.dismiss))
		await store.send(.ui(.continueSetup))
	}

	// MARK: - Import

	@Test
	internal func importOpensTheImportPageAndItsAssistant() async {
		let store = TestStore(initialState: OnboardingFeature.State(destination: destination)) {
			OnboardingFeature()
		}

		await store.send(.ui(.importData)) {
			$0.index = 1
			$0.page = .migration(.init(destination: self.destination))
			$0.importWasShown = true
		}
		await store.receive(\.page.migration.ui.importData) {
			$0.page = .migration(
				.init(
					destination: self.destination,
					migration: .init(destination: self.destination)
				)
			)
		}
		#expect(!store.state.showsFooter)

		await store.send(.page(.migration(.migration(.delegate(.dismissed))))) {
			$0.page = .migration(.init(destination: self.destination))
		}
		#expect(store.state.completedSteps.isEmpty)
	}

	@Test(arguments: [MigrationReport.Outcome.partiallyCompleted, .failed, .cancelled])
	internal func onlyACompletedImportRecordsTheMigrationStep(
		outcome: MigrationReport.Outcome
	) async {
		let store = TestStore(initialState: migrating()) { OnboardingFeature() }

		await store.send(.page(.migration(.migration(.delegate(.finished(report(outcome))))))) {
			$0.page = .migration(finished(outcome))
		}
	}

	@Test
	internal func completedImportReportsTheStepOnce() async {
		let store = TestStore(initialState: migrating()) { OnboardingFeature() }

		await store.send(.page(.migration(.migration(.delegate(.finished(report(.completed))))))) {
			$0.page = .migration(finished(.completed))
		}
		await store.receive(\.page.migration.delegate.completed) {
			$0.completedSteps = [.migration]
		}
		await store.receive(\.delegate.stepCompleted)

		await store.send(.page(.migration(.ui(.importData)))) {
			var page = finished(.completed)
			page.migration = .init(destination: self.destination)
			$0.page = .migration(page)
		}
		await store.send(.page(.migration(.migration(.delegate(.finished(report(.completed))))))) {
			$0.page = .migration(finished(.completed))
		}
		await store.receive(\.page.migration.delegate.completed)
	}

	@Test
	internal func backLeavesOnceAnImportCompletes() {
		var state = OnboardingFeature.State(mode: .flow, destination: destination)
		state.index = state.steps.firstIndex(of: .migration) ?? 0
		state.page = .migration(finished(.failed))
		#expect(state.canGoBack)

		// What it brought stays in Arx, so there's nothing to go back for.
		state.page = .migration(finished(.completed))
		#expect(!state.canGoBack)
	}

	@Test
	internal func backDoesNotReopenAnImportThatCommittedInThisRun() async {
		var state = OnboardingFeature.State(completedSteps: [.welcome], destination: destination)
		state.page = .migration(finished(.completed))
		let store = TestStore(
			initialState: state,
			reducer: OnboardingFeature.init
		)
		await store.send(.page(.migration(.delegate(.completed)))) {
			$0.completedSteps.append(.migration)
		}
		await store.receive(\.delegate.stepCompleted, .migration)
		await store.send(.ui(.back))
		await store.send(.ui(.continueSetup)) {
			$0.index = 2
			$0.page = .appearance
		}
		#expect(!store.state.canGoBack)
		await store.send(.ui(.back))
	}

	// MARK: - Helpers

	private var destination: MigrationDestination {
		.init(
			profileID: .init(rawValue: UUID(0)),
			spaceID: .init(rawValue: UUID(1))
		)
	}

	private func migrating() -> OnboardingFeature.State {
		var state = OnboardingFeature.State(
			mode: .step(.migration),
			destination: destination
		)
		state.page = .migration(
			.init(
				destination: destination,
				migration: .init(destination: destination)
			)
		)
		return state
	}

	/// The import page showing the result the assistant reported.
	private func finished(_ outcome: MigrationReport.Outcome) -> OnboardingImport.State {
		.init(
			destination: destination,
			phase: .finished,
			report: report(outcome)
		)
	}

	private func report(_ outcome: MigrationReport.Outcome) -> MigrationReport {
		.init(
			planID: .init(rawValue: UUID(2)),
			outcome: outcome,
			categories: []
		)
	}
}
