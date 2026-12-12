import BrowserCore

extension OnboardingStep {
	/// The step's name, as listed in Settings.
	public var title: String {
		switch self {
		case .welcome: String.localized(.appUI.onboarding.step.welcome)
		case .iCloud: String.localized(.appUI.onboarding.step.iCloud)
		case .tour: String.localized(.appUI.onboarding.step.tour)
		case .migration: String.localized(.appUI.onboarding.step.migration)
		case .connectAgent: String.localized(.appUI.onboarding.step.connectAgent)
		case .outsideAgents: String.localized(.appUI.onboarding.step.outsideAgents)
		case .defaultBrowser: String.localized(.appUI.onboarding.step.defaultBrowser)
		case .search: String.localized(.appUI.onboarding.search.title)
		case .appearance: String.localized(.appUI.appearance.theme)
		case .member: String.localized(.appUI.settings.identity.member.section)
		case .ready: String.localized(.appUI.onboarding.ready.title)
		}
	}

	/// The page's headline.
	public var headline: String {
		switch self {
		case .welcome: String.localized(.appUI.onboarding.title)
		case .iCloud: String.localized(.appUI.onboarding.headline.iCloud)
		case .tour: String.localized(.appUI.onboarding.headline.tour)
		case .migration: String.localized(.appUI.onboarding.makeItYours.question)
		case .connectAgent: String.localized(.appUI.onboarding.headline.connectAgent)
		case .outsideAgents: String.localized(.appUI.onboarding.headline.outsideAgents)
		case .defaultBrowser: String.localized(.appUI.onboarding.headline.defaultBrowser)
		case .search: String.localized(.appUI.onboarding.search.title)
		case .appearance: String.localized(.appUI.onboarding.theme.title)
		case .member: String.localized(.appUI.onboarding.member.title)
		case .ready: String.localized(.appUI.onboarding.ready.title)
		}
	}

	/// The one-line message under the headline.
	public var message: String {
		switch self {
		case .welcome: String.localized(.appUI.onboarding.welcome.tagline)
		case .iCloud: String.localized(.appUI.onboarding.message.iCloud)
		case .tour: String.localized(.appUI.onboarding.message.tour)
		case .migration: String.localized(.appUI.onboarding.makeItYours.chooseBrowser)
		case .connectAgent: String.localized(.appUI.onboarding.message.connectAgent)
		case .outsideAgents: String.localized(.appUI.onboarding.message.outsideAgents)
		case .defaultBrowser: String.localized(.appUI.onboarding.message.defaultBrowser)
		case .search: String.localized(.appUI.onboarding.search.detail)
		case .appearance: String.localized(.appUI.onboarding.theme.detail)
		case .member: String.localized(.appUI.onboarding.member.detail)
		case .ready: String.localized(.appUI.onboarding.ready.detail)
		}
	}
}
