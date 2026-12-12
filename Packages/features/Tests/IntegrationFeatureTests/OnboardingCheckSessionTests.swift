import BrowserCore
import CustomDump
import DefaultBrowserClient
import Foundation
import MigrationAssistant
import OnboardingFeature
import Testing
import WorkspaceSync
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// Exercise the guide through the same store and sample responses as the check window.
@Suite(.dependencies)
@MainActor
internal struct OnboardingCheckSessionTests {
	@Test
	internal func retryRestoresTheChosenCategoriesAndWaitsForAnExplicitHandoff() async throws {
		let session = makeSession()
		let guide = session.guide
		session.responses.cloud = .failure
		try await chooseCategories(in: session)
		guide.send(.page(.iCloud(.ui(.toggleCategory(.preferences)))))
		guide.send(.page(.iCloud(.ui(.toggleCategory(.history)))))
		#expect(session.store.categories == nil)

		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		guard case let .failed(message)? = guide.page.iCloud?.phase else {
			Issue.record("The simulated failure should stay on the iCloud page.")
			return
		}
		#expect(message?.isEmpty == false)
		#expect(!guide.canGoBack)
		#expect(guide.iCloudResolution == nil)
		expectNoDifference(session.store.categories, [.organization, .history])
		#expect(session.store.exit == nil)

		session.responses.cloud = .restored
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		expectNoDifference(session.store.categories, [.organization, .history])
		expectNoDifference(guide.iCloudResolution, .adopted(lastUsedSpaceID: nil))
		expectNoDifference(guide.completedSteps, [.welcome, .iCloud])
		#expect(guide.workspaceCameFromICloud)
		#expect(!guide.importWasShown)
		#expect(session.store.exit == nil)
		await guide.send(.ui(.skipSetup)).finish()
		expectNoDifference(session.store.exit, .openBrowser)
	}

	@Test
	internal func emptySyncAdvancesToAnImportInTheSamePrivateWorkspace() async throws {
		let session = makeSession()
		let guide = session.guide
		try await chooseCategories(in: session)
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		expectNoDifference(session.store.categories, [.organization, .preferences])
		expectNoDifference(guide.iCloudResolution, .empty)
		#expect(guide.step == .migration)
		#expect(!guide.workspaceCameFromICloud)
		#expect(!guide.canGoBack)
		#expect(session.store.exit == nil)

		session.responses.migration = .noBrowsers
		await guide.send(.page(.migration(.ui(.task)))).finish()
		#expect(guide.page.migration?.sources.isEmpty == true)
		session.responses.migration = .success
		await session.store.send(.ui(.refreshBrowsers)).finish()
		#expect(guide.page.migration?.selectedSource?.name == "Arc")
		#expect(session.settings.organization.tabs.isEmpty)
		#expect(session.store.importedCount == nil)

		let profile = try #require(session.settings.organization.profiles.first)
		session.settings.selectEngine(.kagi, for: profile)
		await guide.send(.page(.migration(.ui(.bring)))).finish()
		#expect(session.settings.organization.profiles[id: profile.id]?.searchEngine == .kagi)
		#expect(session.store.importedBrowser == "Arc")
		#expect(session.store.importedCount == 55)
		#expect(session.settings.organization.tabs.count == 37)
		#expect(guide.completedSteps.contains(.migration))
		#expect(session.store.exit == nil)
	}

	@Test
	internal func unavailableSyncCanBeLeftWithoutWritingAnyPreferences() async throws {
		let session = makeSession()
		session.responses.cloud = .offline
		try await chooseCategories(in: session)
		let guide = session.guide
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		try #require(guide.page.iCloud?.phase == .failed(nil))
		await guide.send(.page(.iCloud(.ui(.continueWithoutWaiting)))).finish()
		expectNoDifference(guide.iCloudResolution, .continuedWithoutWaiting)
		#expect(guide.step == .migration)
		#expect(session.settings.engine == nil)
		#expect(session.store.exit == nil)
	}

	@Test
	internal func anEmptySelectionDoesNotJoinAndPreferencesAloneCannotRestoreSpaces() async throws {
		let session = makeSession()
		let guide = session.guide
		session.responses.cloud = .restored
		try await chooseCategories(in: session)
		guide.send(.page(.iCloud(.ui(.toggleCategory(.organization)))))
		guide.send(.page(.iCloud(.ui(.toggleCategory(.preferences)))))
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		#expect(guide.page.iCloud?.phase == .choosing)
		#expect(session.store.categories == nil)
		#expect(guide.iCloudResolution == nil)

		guide.send(.page(.iCloud(.ui(.toggleCategory(.preferences)))))
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		expectNoDifference(session.store.categories, [.preferences])
		expectNoDifference(guide.iCloudResolution, .empty)
		#expect(guide.step == .migration)
		#expect(!guide.workspaceCameFromICloud)
	}

	@Test
	internal func decliningAndThenAcceptingDefaultChangesOnlyThisSession() async throws {
		let session = makeSession()
		let guide = session.guide
		for step in guide.steps.prefix(while: { $0 != .defaultBrowser }) {
			#expect(guide.step == step)
			await guide.send(.ui(.skip)).finish()
		}
		try #require(guide.step == .defaultBrowser)
		await guide.send(.page(.defaultBrowser(.ui(.task)))).finish()
		expectNoDifference(guide.page.defaultBrowser?.status, .otherBrowser("Safari"))
		#expect(session.responses.isDefault == nil)
		session.responses.acceptsDefault = false
		await guide.send(.page(.defaultBrowser(.ui(.makeDefault)))).finish()
		#expect(session.responses.isDefault == false)
		expectNoDifference(guide.page.defaultBrowser?.outcome, .declined)
		#expect(!guide.completedSteps.contains(.defaultBrowser))

		session.responses.acceptsDefault = true
		await guide.send(.page(.defaultBrowser(.ui(.makeDefault)))).finish()
		#expect(session.responses.isDefault == true)
		#expect(guide.completedSteps.contains(.defaultBrowser))
		#expect(guide.step == .member)
		let fresh = makeSession()
		#expect(fresh.responses.isDefault == nil)
		#expect(fresh.guide.completedSteps.isEmpty)
	}

	@Test
	internal func closingARehearsalLeavesNoPreferenceChoicesInTheNextOne() async throws {
		let first = makeSession()
		let settings = first.settings
		let profile = try #require(settings.organization.profiles.first)
		let route = RoutingDestination(scope: .currentSpace, mode: .mainBrowser)
		settings.selectEngine(.kagi, for: profile)
		settings.selectTheme(.dark)
		settings.selectRoute(route)
		settings.selectCard(.titanium)
		expectNoDifference(settings.organization.profiles[id: profile.id]?.searchEngine, .kagi)
		expectNoDifference(settings.appTheme, .dark)
		expectNoDifference(settings.fallback, route)
		expectNoDifference(settings.identityCardStyle, .titanium)
		await first.guide.send(.ui(.dismiss)).finish()
		expectNoDifference(first.store.exit, .quit)

		let fresh = makeSession()
		#expect(fresh.store.exit == nil)
		#expect(fresh.guide.step == .welcome)
		#expect(fresh.settings.organization.profiles[id: profile.id] == nil)
		#expect(fresh.settings.engine == nil)
		#expect(fresh.settings.theme == nil)
		#expect(fresh.settings.route == nil)
		#expect(fresh.settings.finish == nil)
		expectNoDifference(fresh.settings.appTheme, .system)
		expectNoDifference(fresh.settings.fallback, RoutingPreferences.defaultFallback)
		expectNoDifference(fresh.settings.identityCardStyle, .graphite)
	}

	@Test
	internal func rehearsalUsesTheSameEssentialsSequenceAsFirstLaunch() {
		let session = makeSession()
		let expected: [OnboardingStep] = [
			.welcome, .iCloud, .migration, .appearance, .search, .tour, .defaultBrowser, .member, .ready,
		]
		#expect(session.guide.steps == expected)
		#expect(session.guide.steps == OnboardingFlow.steps(offersICloud: true))
	}

	@Test
	internal func memberRetryAndFinishDiscardTheSampleNumber() async throws {
		let session = makeSession()
		let guide = session.guide
		for _ in guide.steps.prefix(while: { $0 != .member }) {
			await guide.send(.ui(.skip)).finish()
		}
		try #require(guide.step == .member)
		for succeeds in [false, true] {
			session.responses.memberSucceeds = succeeds
			session.settings.claimMember(.apple)
			for _ in 0 ..< 100 {
				guard case .signingIn = session.settings.memberNumber.status else { break }

				try await Task.sleep(for: .milliseconds(5))
			}
			if succeeds {
				#expect(session.settings.memberNumber.number?.index == 42)
			} else {
				expectNoDifference(session.settings.memberNumber.status, .failed(.offline))
			}
		}
		await guide.send(.ui(.continueSetup)).finish()
		try #require(guide.step == .ready)
		await guide.send(.ui(.continueSetup)).finish()
		expectNoDifference(session.store.exit, .openBrowser)
		session.store.send(.event(.handoffFailed))
		#expect(session.store.exit == nil)
		#expect(guide.step == .ready)
		await guide.send(.ui(.continueSetup)).finish()
		expectNoDifference(session.store.exit, .openBrowser)
		#expect(makeSession().settings.memberNumber.number == nil)
	}

	private func makeSession() -> OnboardingCheckSession {
		withDependencies {
			$0.continuousClock = TestClock<Duration>()
			$0.uuid = .incrementing
			$0.date = .constant(Date(timeIntervalSince1970: 0))
		} operation: {
			OnboardingCheckSession(delay: .zero)
		}
	}

	private func chooseCategories(in session: OnboardingCheckSession) async throws {
		let guide = session.guide
		await guide.send(.page(.welcome(.ui(.getStarted)))).finish()
		try #require(guide.step == .iCloud)
		await guide.send(.page(.iCloud(.ui(.task)))).finish()
		try #require(guide.page.iCloud?.phase == .ready)
		guide.send(.page(.iCloud(.ui(.chooseCategories))))
		try #require(guide.page.iCloud?.phase == .choosing)
	}
}
