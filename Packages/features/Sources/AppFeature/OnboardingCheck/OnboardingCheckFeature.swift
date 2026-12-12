import BrowserCore
import Foundation
import OnboardingFeature
import WorkspaceSync
import _ComposableArchitecture

/// Only the guide and its local receipts run during a check. No delegate
/// action is forwarded to AppFeature or the live persistence reducers.
@Reducer
internal struct OnboardingCheckFeature {
	internal enum Exit: Equatable {
		case openBrowser
		case quit
	}

	internal init() {}

	@ObservableState
	internal struct State: Equatable {
		internal var onboarding: OnboardingFeature.State
		internal var exit: Exit?
		internal var categories: [SyncCategory]?
		internal var importedBrowser: String?
		internal var importedCount: Int?

		internal init(
			profile: Profile,
			space: Space
		) {
			self.onboarding = .init(
				destination: .init(profileID: profile.id, spaceID: space.id),
				spaceOptions: [
					.init(
						profileID: profile.id,
						profileName: profile.name,
						spaceID: space.id,
						spaceName: space.name
					),
				],
				offersICloud: true
			)
		}
	}

	@CasePathable
	internal enum Action: Sendable {
		case onboarding(OnboardingFeature.Action)
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		internal enum UI: Sendable {
			case refreshBrowsers
		}

		@CasePathable
		internal enum Event: Sendable {
			case handoffFailed
		}

		@CasePathable
		internal enum Delegate: Sendable {}

		@CasePathable
		internal enum Observation: Equatable, Sendable {}
	}

	internal var body: some ReducerOf<Self> {
		Scope(state: \.onboarding, action: \.onboarding) {
			OnboardingFeature().cached()
		}

		Pullback(\.onboarding.delegate.handOff) { state, _ in
			state.exit = .openBrowser
			return .none
		}

		Pullback(\.event.handoffFailed) { state in
			if state.exit == .openBrowser { state.exit = nil }
			return .none
		}

		Pullback(\.onboarding.delegate.dismissed) { state in
			state.exit = .quit
			return .none
		}

		Pullback(\.onboarding.page.iCloud.ui.sync) { state in
			if let page = state.onboarding.page.iCloud, page.isSyncing {
				state.categories = page.selection?.stages
			}
			return .none
		}

		Pullback(\.onboarding.page.migration.delegate.completed) { state in
			let page = state.onboarding.page.migration
			state.importedBrowser = OnboardingCheckMigration.browserName(for: page)
			state.importedCount = OnboardingCheckMigration.importedCount(for: page)
			return .none
		}

		Pullback(\.onboarding.page.migration.migration.event.execution) { state, event in
			guard case let .finished(report) = event, report.outcome == .completed else { return .none }

			state.importedBrowser = OnboardingCheckMigration.browserName(for: state.onboarding.page.migration)
			state.importedCount = report.importedCount
			return .none
		}

		// Re-run discovery only when the fixture's availability changes. A
		// running transfer and a detailed configuration must keep their state.
		Pullback(\.ui.refreshBrowsers) { state in
			guard
				let page = state.onboarding.page.migration,
				page.phase == .choosing,
				page.migration == nil
			else { return .none }

			state.onboarding.page = .migration(.init(
				destination: page.destination,
				spaceOptions: page.spaceOptions,
				workspaceCameFromICloud: page.workspaceCameFromICloud
			))
			return .send(.onboarding(.page(.migration(.ui(.task)))))
		}
	}
}
