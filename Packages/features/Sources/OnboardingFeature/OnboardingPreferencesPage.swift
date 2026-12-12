import AppUI
import BrowserCore
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

extension OnboardingView {
	private var destinationProfile: Profile? {
		let workspace: BrowserOrganization = organization()
		let imported: Profile.ID? = store.importedSpaceID.flatMap { workspace.spaces[id: $0]?.profileID }
		guard let id = imported ?? store.destination?.profileID else { return workspace.profiles.first }

		return workspace.profiles[id: id] ?? workspace.profiles.first
	}

	internal var selectedEngine: SearchEngine {
		destinationProfile?.searchEngine ?? .google
	}

	internal var searchPage: some View {
		let current: SearchEngine = selectedEngine
		return OnboardingChoicePage(step: .search) {
			ScrollViewReader { proxy in
				ScrollView {
					VStack(spacing: 3) {
						ForEach(SearchEngine.allCases, id: \.self) { engine in
							OnboardingChoiceRow(
								title: engine.title,
								icon: "magnifyingglass",
								selected: engine == current
							) { selectEngine(engine) }
							.id(engine)
						}
					}
					.padding(9)
				}
				.scrollBounceBehavior(.basedOnSize)
				.onChange(of: current, initial: true) { _, value in
					proxy.scrollTo(value)
				}
				.frame(maxWidth: 371)
				.frame(height: 239)
				.onboardingPane()
				.animation(.smooth(duration: 0.23), value: current)
			}
		}
	}

	internal var themePage: some View {
		OnboardingChoicePage(step: .appearance) {
			AppThemeOptions(
				selection: preferences.appTheme,
				chromeAppearance: preferences.chromeAppearance,
				select: selectTheme
			)
			.frame(maxWidth: 530)
			.animation(.easeInOut(duration: 0.23), value: preferences.appTheme)
			.padding(.vertical, 10)
			OnboardingSettingsHint()
		}
	}

	internal var selectedRoute: OnboardingRoute? {
		OnboardingRoute.matching(preferences.fallback)
	}

	internal var hasMemberNumber: Bool {
		preferences.memberNumber.number != nil
	}

	internal var memberPage: some View {
		OnboardingMemberPage(
			preferences: preferences,
			workspace: organization(),
			select: selectCard
		)
	}

	internal var preferenceFooter: OnboardingFooter {
		let optionalCard: Bool = store.step == .member && !hasMemberNumber
		let title: String = store.step == .ready
		? String.localized(.appUI.common.done)
		: String.localized(.appUI.onboarding.continue)
		let claiming: Bool = if case .signingIn = preferences.memberNumber.status { true } else { false }

		return OnboardingFooter(
			progress: progress,
			back: store.canGoBack ? { store.send(.ui(.back)) } : nil,
			skipTitle: String.localized(.appUI.onboarding.defaultBrowser.notNow),
			skip: nil,
			primaryTitle: title,
			primary: { store.send(.ui(optionalCard ? .skip : .continueSetup)) },
			isEnabled: !optionalCard || !claiming
		)
	}

	internal func selectEngine(_ engine: SearchEngine) {
		guard let profile = destinationProfile else { return }

		if engine != selectedEngine { OnboardingSounds.shared.play(.tick) }
		preferences.selectEngine(engine, for: profile)
	}

	internal func selectTheme(_ theme: AppTheme) {
		if theme != preferences.appTheme { OnboardingSounds.shared.play(.tick) }
		preferences.selectTheme(theme)
	}

	internal func linkPage(note: OnboardingDefaultBrowserPage.Note) -> some View {
		OnboardingChoicePage(step: .defaultBrowser) {
			VStack(spacing: 29) {
				HStack(spacing: 74) {
					OnboardingLinkPaths()
						.layoutPriority(-1)
					VStack(spacing: 4) {
						ForEach(OnboardingRoute.allCases, id: \.self) { route in
							OnboardingChoiceRow(
								title: route.title,
								detail: route.detail,
								icon: route.icon,
								selected: selectedRoute == route
							) { selectRoute(route) }
						}
					}
					.padding(9)
					.frame(maxWidth: 374)
					.onboardingPane()
					.animation(.smooth(duration: 0.23), value: selectedRoute)
					.disabled(!store.canClose)
				}
				.frame(maxWidth: 784)
				OnboardingDefaultBrowserPage(note: note).noteLine
			}
		}
	}

	internal func selectRoute(_ route: OnboardingRoute) {
		if route != selectedRoute { OnboardingSounds.shared.play(.tick) }
		preferences.selectRoute(route.destination)
	}

	internal func selectCard(_ style: IdentityCardStyle) {
		if style != preferences.identityCardStyle { OnboardingSounds.shared.play(.tick) }
		preferences.selectCard(style)
	}
}

/// Leave a custom profile or space destination untouched unless the person
/// explicitly picks a replacement. Both legacy and current Runway settings
/// ask for a profile, even if they open the result in different windows.
internal enum OnboardingRoute: CaseIterable {
	case ask
	case little
	case current

	internal var destination: RoutingDestination {
		switch self {
		case .ask: RoutingPreferences.defaultFallback
		case .little: .init(scope: .currentSpace, mode: .littleArx)
		case .current: .init(scope: .currentSpace, mode: .mainBrowser)
		}
	}

	internal var title: String {
		switch self {
		case .ask: String.localized(.appUI.onboarding.route.ask)
		case .little: String.localized(.appUI.onboarding.route.little)
		case .current: String.localized(.appUI.onboarding.route.current)
		}
	}

	internal var detail: String {
		switch self {
		case .ask: String.localized(.appUI.onboarding.route.askDetail)
		case .little: String.localized(.appUI.onboarding.route.littleDetail)
		case .current: String.localized(.appUI.onboarding.route.currentDetail)
		}
	}

	internal var icon: String {
		switch self {
		case .ask: "arrow.triangle.branch"
		case .little: "macwindow"
		case .current: "square.on.square"
		}
	}

	internal static func matching(_ destination: RoutingDestination?) -> Self? {
		guard let destination else { return .ask }
		if case .ask = destination.scope { return .ask }

		return allCases.first { $0.destination == destination }
	}
}
