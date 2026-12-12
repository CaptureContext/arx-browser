import AppUI
import BrowserCore
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

/// The settings store already owns validation, storage, sync, and the member
/// number claim. The guide uses those same actions, never a copy of preferences.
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
					.padding(8)
				}
				.scrollBounceBehavior(.basedOnSize)
				.onChange(of: current, initial: true) { _, value in
					proxy.scrollTo(value)
				}
				.frame(maxWidth: 376, maxHeight: min(360, CGFloat(SearchEngine.allCases.count * 53 + 13)))
				.background(.thinMaterial, in: .rect(cornerRadius: 20))
				.overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.07)) }
			}
		}
	}

	internal var themePage: some View {
		OnboardingChoicePage(step: .appearance) {
			AppThemeOptions(
				selection: settings.general.appTheme,
				chromeAppearance: settings.appearance.chromeAppearance,
				select: selectTheme
			)
			.frame(maxWidth: 530)
			.padding(.vertical, 10)
			OnboardingSettingsHint()
		}
	}

	internal var selectedRoute: OnboardingRoute? {
		guard let destination = settings.routingPreferences.fallback else { return .ask }
		if case .ask = destination.scope { return .ask }

		return OnboardingRoute.allCases.first { $0.destination == destination }
	}

	internal var hasMemberNumber: Bool {
		settings.arx.memberNumber.number != nil
	}

	internal var memberPage: some View {
		let workspace: BrowserOrganization = organization()
		let number: MemberNumberFeature.State = settings.arx.memberNumber
		return ScrollView {
			HStack(spacing: 48) {
				ArxIdentityCard(
					style: settings.general.identityCardStyle,
					stats: .init(
						profiles: workspace.profiles.count,
						spaces: workspace.spaces.count,
						tabs: workspace.tabs.count
					),
					member: number.number,
					memberSince: settings.arx.cardMemberSince,
					cycle: { settings.send(.arx(.ui(.cycleIdentityCardStyle))) }
				)

				VStack(alignment: .leading, spacing: 16) {
					Text(localized: .appUI.onboarding.member.title)
						.font(.system(size: 29, weight: .bold))
						.accessibilityAddTraits(.isHeader)
					Text(localized: .appUI.onboarding.member.detail)
						.font(.title3)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
					ArxCardFinishes(selection: settings.general.identityCardStyle, select: selectCard)
					MemberNumberSection(
						status: number.status,
						providers: number.providers,
						claim: { settings.send(.arx(.memberNumber(.ui(.claim($0))))) }
					)
				}
				.frame(maxWidth: 440, alignment: .leading)
			}
			.padding(.horizontal, 28)
			.padding(.top, 54)
			.padding(.bottom, 12)
			.frame(maxWidth: .infinity)
		}
		.defaultScrollAnchor(.center, for: .alignment)
		.scrollBounceBehavior(.basedOnSize)
		.onboardingFooterEdge()
		.task { settings.send(.arx(.memberNumber(.ui(.appeared)))) }
		.onChange(of: hasMemberNumber) { _, claimed in
			if claimed { OnboardingSounds.shared.play(.valid) }
		}
	}

	internal var preferenceFooter: OnboardingFooter {
		let optionalCard: Bool = store.step == .member && !hasMemberNumber
		let title: String = store.step == .ready
		? String.localized(.appUI.onboarding.ready.open)
		: String.localized(.appUI.onboarding.continue)
		let claiming: Bool = if case .signingIn = settings.arx.memberNumber.status { true } else { false }

		return OnboardingFooter(
			progress: progress,
			back: store.canGoBack ? { store.send(.ui(.back)) } : nil,
			skipTitle: String.localized(.appUI.onboarding.defaultBrowser.notNow),
			skip: optionalCard ? { store.send(.ui(.skip)) } : nil,
			primaryTitle: optionalCard ? nil : title,
			primary: optionalCard ? nil : { store.send(.ui(.continueSetup)) },
			isEnabled: !optionalCard || !claiming
		)
	}

	internal func selectEngine(_ engine: SearchEngine) {
		guard let profile = destinationProfile, engine != selectedEngine else { return }

		OnboardingSounds.shared.play(.tick)
		settings.send(.organization(.ui(.changeOrganization(.setSearchEngine(profile.id, engine)))))
	}

	internal func selectTheme(_ theme: AppTheme) {
		guard theme != settings.general.appTheme else { return }

		OnboardingSounds.shared.play(.toggle)
		settings.send(.appearance(.ui(.appTheme(theme))))
	}

	internal func linkPage(note: OnboardingDefaultBrowserPage.Note) -> some View {
		OnboardingChoicePage(step: .defaultBrowser) {
			VStack(spacing: 24) {
				HStack(spacing: 36) {
					OnboardingLinkPaths()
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
					.padding(8)
					.frame(maxWidth: 378)
					.background(.thinMaterial, in: .rect(cornerRadius: 20))
					.disabled(!store.canClose)
				}
				.frame(maxWidth: 780)
				OnboardingDefaultBrowserPage(note: note).noteLine
			}
		}
	}

	internal func selectRoute(_ route: OnboardingRoute) {
		guard route != selectedRoute else { return }

		OnboardingSounds.shared.play(.tick)
		settings.send(.links(.ui(.routing(.fallbackChanged(route.destination)))))
	}

	internal func selectCard(_ style: IdentityCardStyle) {
		guard style != settings.general.identityCardStyle else { return }

		OnboardingSounds.shared.play(.tick)
		settings.send(.arx(.ui(.selectIdentityCardStyle(style))))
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
}
