import AppUI
import SwiftUI
import WorkspaceSync
import _ComposableArchitecture

internal struct OnboardingSyncPage: View {
	internal let store: StoreOf<OnboardingICloud>

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var presentsError: Bool = false

	internal init(store: StoreOf<OnboardingICloud>) {
		self.store = store
	}

	internal var body: some View {
		Group {
			if store.phase == .choosing, let selection = store.selection {
				choices(selection)
					.transition(.blurReplace(.downUp))
			} else {
				OnboardingICloudPage(
					status: store.state.status,
					stages: store.selection?.stages.map(OnboardingICloudPage.Stage.init) ?? []
				)
				.transition(.blurReplace(.downUp))
			}
		}
		.animation(reduceMotion ? nil : .smooth(duration: 0.32), value: store.phase == .choosing)
		.onChange(of: store.phase, initial: true) {
			if case .failed = store.phase {
				presentsError = true
				OnboardingSounds.shared.play(.invalid)
			} else {
				presentsError = false
			}
		}
		.sheet(isPresented: $presentsError) {
			if case let .failed(message) = store.phase {
				OnboardingSyncFailure(
					message: message,
					dismiss: { presentsError = false },
					proceed: { store.send(.ui(.continueWithoutWaiting)) },
					retry: { store.send(.ui(.sync)) }
				)
			}
		}
	}

	private func choices(_ selection: OnboardingICloud.Selection) -> some View {
		VStack(spacing: 24) {
			OnboardingPageHeader(
				title: String.localized(.appUI.onboarding.iCloud.choicesTitle),
				message: String.localized(.appUI.onboarding.iCloud.choicesDetail)
			)
			VStack(spacing: 0) {
				ForEach(selection.available, id: \.self) { category in
					if category != selection.available.first {
						Divider().padding(.leading, 34)
					}
					Toggle(isOn: Binding(
						get: { store.selection?.enabled.contains(category) == true },
						set: { enabled in
							guard store.selection?.enabled.contains(category) != enabled else { return }

							OnboardingSounds.shared.play(.toggle)
							store.send(.ui(.toggleCategory(category)))
						}
					)) {
						Label(category.onboardingTitle, systemImage: category.onboardingSymbol)
							.font(.system(size: 15, weight: .medium))
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					.toggleStyle(.switch)
					.frame(minHeight: 50)
					.help(category.onboardingDetail)
					.accessibilityHint(category.onboardingDetail)
				}
			}
			.padding(.horizontal, 18)
			.padding(.vertical, 4)
			.frame(maxWidth: 390)
			.background(.thinMaterial, in: .rect(cornerRadius: 21))
			.overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(.primary.opacity(0.08)) }

			if selection.enabled.isEmpty {
				Text(localized: .appUI.onboarding.iCloud.notNowNote)
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(.secondary)
			} else {
				OnboardingSettingsHint()
			}
		}
		.multilineTextAlignment(.center)
		.padding(.horizontal, 36)
		.padding(.top, 54)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

extension SyncCategory {
	fileprivate var onboardingTitle: String {
		switch self {
		case .organization: String.localized(.appUI.settings.iCloudSync.organization)
		case .preferences: String.localized(.appUI.settings.iCloudSync.preferences)
		case .history: String.localized(.appUI.settings.iCloudSync.history)
		case .archive: String.localized(.appUI.settings.iCloudSync.archive)
		}
	}

	fileprivate var onboardingDetail: String {
		switch self {
		case .organization: String.localized(.appUI.settings.iCloudSync.organizationDetail)
		case .preferences: String.localized(.appUI.settings.iCloudSync.preferencesDetail)
		case .history: String.localized(.appUI.settings.iCloudSync.historyDetail)
		case .archive: String.localized(.appUI.settings.iCloudSync.archiveDetail)
		}
	}

	fileprivate var onboardingSymbol: String {
		switch self {
		case .organization: "person.2"
		case .preferences: "gear"
		case .history: "clock.arrow.circlepath"
		case .archive: "archivebox"
		}
	}
}

extension OnboardingICloud.State {
	/// What the page says under its illustration.
	fileprivate var status: OnboardingICloudPage.Status {
		switch phase {
		case .checking:
			.checking

		case .ready, .choosing:
			.none

		case let .syncing(category):
			isSlow ? .slow(category.map(OnboardingICloudPage.Stage.init)) : .syncing(category.map(OnboardingICloudPage.Stage.init))

		case let .failed(message):
			.failed(message)

		case .finished(.adopted):
			.adopted

		case .finished(.empty):
			.empty

		case .finished(.continuedWithoutWaiting):
			.continuedWithoutWaiting

		case .finished(.notNow), .finished(.unavailable):
			.notNow
		}
	}
}

extension OnboardingICloudPage.Stage {
	fileprivate init(_ category: SyncCategory) {
		switch category {
		case .organization: self = .organization
		case .preferences: self = .preferences
		case .history: self = .history
		case .archive: self = .archive
		}
	}
}
