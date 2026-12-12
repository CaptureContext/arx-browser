import AgentClient
import AppUI
import BrowserCore
import Foundation
import MigrationAssistant
import Observation
import OnboardingFeature
import SettingsFeature
import _ComposableArchitecture

/// Owns a single rehearsal. No AppFeature, saved preferences, workspace document,
/// or SettingsFeature.State is created here, even when Arx has been used before.
@MainActor
internal final class OnboardingCheckSession {
	internal let settings: OnboardingCheckSettings
	internal let responses: OnboardingCheckResponses
	internal let store: StoreOf<OnboardingCheckFeature>
	internal let guide: StoreOf<OnboardingFeature>

	internal init(delay: Duration = .milliseconds(445)) {
		let profile = Profile(id: .init(rawValue: UUID()), name: "Arx")
		let space = Space(
			id: .init(rawValue: UUID()),
			profileID: profile.id,
			name: String.localized(.appUI.settings.example.spaceName)
		)
		let workspace = BrowserOrganization(
			profiles: [profile],
			spaces: [space],
			tabs: []
		)
		let responses = OnboardingCheckResponses()
		let settings = OnboardingCheckSettings(
			organization: workspace,
			responses: responses,
			delay: delay
		)
		self.responses = responses
		self.settings = settings

		// Construct and run the entire guide inside the rehearsal’s dependency scope.
		let store = withDependencies {
			responses.install(
				in: &$0,
				settings: settings,
				delay: delay
			)
		} operation: {
			Store(initialState: OnboardingCheckFeature.State(profile: profile, space: space)) {
				OnboardingCheckFeature().cached()
			}
		}
		self.store = store
		self.guide = store.scope(state: \.onboarding, action: \.onboarding)
	}
}

/// The same values feed the interactive pages and the inspector. An untouched
/// suggestion stays distinguishable from an explicitly chosen default.
@MainActor
@Observable
internal final class OnboardingCheckSettings: OnboardingSettings {
	internal private(set) var organization: BrowserOrganization
	internal private(set) var engine: SearchEngine?
	internal private(set) var theme: AppTheme?
	internal private(set) var route: RoutingDestination?
	internal private(set) var finish: IdentityCardStyle?
	internal private(set) var memberNumber: MemberNumberFeature.State
	private let responses: OnboardingCheckResponses
	private let delay: Duration

	internal init(
		organization: BrowserOrganization,
		responses: OnboardingCheckResponses,
		delay: Duration
	) {
		self.organization = organization
		self.responses = responses
		self.delay = delay
		self.memberNumber = .init(providers: [.apple], isLoaded: true)
	}

	internal var appTheme: AppTheme { theme ?? .system }
	internal var chromeAppearance: ChromeAppearance { .init() }
	internal var fallback: RoutingDestination? { route ?? RoutingPreferences.defaultFallback }
	internal var identityCardStyle: IdentityCardStyle { finish ?? .graphite }
	internal var cardMemberSince: Date? { memberNumber.number?.memberSinceDate }

	// The migration writer owns imported records. Keep choices the user made
	// after skipping import if they go back and transfer data later.
	internal func didImport(_ workspace: BrowserOrganization) {
		var updated = workspace
		for profile in organization.profiles {
			if let selected = profile.searchEngine {
				updated.profiles[id: profile.id]?.searchEngine = selected
			}
		}
		organization = updated
	}

	internal func selectEngine(
		_ engine: SearchEngine,
		for profile: Profile
	) {
		self.engine = engine
		organization.profiles[id: profile.id]?.searchEngine = engine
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
		if let updated = try? organization.applying(change, uuid: UUID.init) {
			organization = updated
		}
	}

	internal func selectTheme(_ theme: AppTheme) {
		self.theme = theme
	}

	internal func selectRoute(_ destination: RoutingDestination) {
		route = destination
	}

	internal func selectCard(_ style: IdentityCardStyle) {
		finish = style
	}

	internal func cycleCard() {
		selectCard(identityCardStyle.next)
	}

	/// The sample provider is ready from the start. Never load a saved member number.
	internal func memberAppeared() {}

	internal func claimMember(_ provider: MemberSignInProvider) {
		guard memberNumber.number == nil else { return }
		if case .signingIn = memberNumber.status { return }

		let succeeds = responses.memberSucceeds
		memberNumber.status = .signingIn(provider)
		Task { [weak self, delay] in
			do {
				try await Task.sleep(for: delay * 3)
			} catch {
				return
			}
			self?.memberNumber.status = succeeds
			? .claimed(.init(
				index: 42,
				registeredOn: "2026-11-18",
				provider: provider
			))
			: .failed(.offline)
		}
	}
}
