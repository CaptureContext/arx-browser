import BrowserCore
import Foundation
import SettingsFeature
import _ComposableArchitecture

/// Preferences the guide can show or change. Each explicit choice reaches its owner,
/// even when the selected value already appears as the default.
@MainActor
public protocol OnboardingSettings {
	var appTheme: AppTheme { get }
	var chromeAppearance: ChromeAppearance { get }
	var fallback: RoutingDestination? { get }
	var identityCardStyle: IdentityCardStyle { get }
	var memberNumber: MemberNumberFeature.State { get }
	var cardMemberSince: Date? { get }

	func selectEngine(
		_ engine: SearchEngine,
		for profile: Profile
	)
	func renameSpace(
		_ space: Space,
		to name: String
	)
	func selectTheme(_ theme: AppTheme)
	func selectRoute(_ destination: RoutingDestination)
	func selectCard(_ style: IdentityCardStyle)
	func cycleCard()
	func memberAppeared()
	func claimMember(_ provider: MemberSignInProvider)
}

/// The browser's existing Settings actions own validation, storage, sync and membership.
/// Keep implicit defaults and custom routes intact until the person chooses a change.
@MainActor
internal struct StoreOnboardingSettings: OnboardingSettings {
	private let store: StoreOf<SettingsFeature>

	internal init(store: StoreOf<SettingsFeature>) {
		self.store = store
	}

	internal var appTheme: AppTheme { store.general.appTheme }
	internal var chromeAppearance: ChromeAppearance { store.appearance.chromeAppearance }
	internal var fallback: RoutingDestination? { store.routingPreferences.fallback }
	internal var identityCardStyle: IdentityCardStyle { store.general.identityCardStyle }
	internal var memberNumber: MemberNumberFeature.State { store.arx.memberNumber }
	internal var cardMemberSince: Date? { store.arx.cardMemberSince }

	internal func selectEngine(
		_ engine: SearchEngine,
		for profile: Profile
	) {
		guard engine != (profile.searchEngine ?? .google) else { return }

		store.send(.organization(.ui(.changeOrganization(.setSearchEngine(profile.id, engine)))))
	}

	internal func renameSpace(
		_ space: Space,
		to name: String
	) {
		let change: OrganizationChange = .updateSpace(
			space.id,
			profileID: space.profileID,
			name: name,
			icon: space.icon
		)
		store.send(.organization(.ui(.changeOrganization(change))))
	}

	internal func selectTheme(_ theme: AppTheme) {
		guard theme != appTheme else { return }

		store.send(.appearance(.ui(.appTheme(theme))))
	}

	internal func selectRoute(_ destination: RoutingDestination) {
		guard destination != OnboardingRoute.matching(fallback)?.destination else { return }

		store.send(.links(.ui(.routing(.fallbackChanged(destination)))))
	}

	internal func selectCard(_ style: IdentityCardStyle) {
		guard style != identityCardStyle else { return }

		store.send(.arx(.ui(.selectIdentityCardStyle(style))))
	}

	internal func cycleCard() {
		store.send(.arx(.ui(.cycleIdentityCardStyle)))
	}

	internal func memberAppeared() {
		store.send(.arx(.memberNumber(.ui(.appeared))))
	}

	internal func claimMember(_ provider: MemberSignInProvider) {
		store.send(.arx(.memberNumber(.ui(.claim(provider)))))
	}
}
