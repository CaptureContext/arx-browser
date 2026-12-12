import AppKit
import Foundation
import Testing

@testable import AppFeature

internal struct OnboardingCheckLaunchTests {
	@Test(arguments: [
		["Arx", "--onboarding-check"],
		["Arx", "--onboarding-check", "-AppleLanguages", "(pl, en)", "-AppleLocale", "pl_PL"],
		["Arx", "-AppleLocale", "fr_FR", "--onboarding-check", "-AppleLanguages", "(fr)"],
		["Arx", "-psn_0_42", "--onboarding-check", "-NSDocumentRevisionsDebugMode", "YES"],
		["Arx", "-ApplePersistenceIgnoreState", "NO", "--onboarding-check", "--"],
	])
	internal func acceptsAnExplicitStandaloneCheck(arguments: [String]) {
		#expect(OnboardingCheckLaunch(arguments: arguments) == .check)
	}

	@Test(arguments: [
		["Arx"],
		["--onboarding-check"],
		["Arx", "--headless", "--url", "https://example.org/--onboarding-check"],
		["Arx", "arx://open?target=--onboarding-check"],
		["Arx", "--onboarding-check=true"],
		["Arx", "--", "--onboarding-check"],
		["Arx", "--arx-after-onboarding-check", "--restore-last-session"],
	])
	internal func regularLaunchesDoNotEnterTheCheck(arguments: [String]) {
		#expect(OnboardingCheckLaunch(arguments: arguments) == .ordinary)
	}

	@Test(arguments: [
		["Arx", "--onboarding-check", "--onboarding-check"],
		["Arx", "--headless", "--onboarding-check"],
		["Arx", "--onboarding-check", "--arx-cloudkit-probe"],
		["Arx", "--arx-routing-smoke-root", "/tmp/fixture", "--onboarding-check"],
		["Arx", "arx://open", "--onboarding-check"],
		["Arx", "--onboarding-check", "--", "https://example.org"],
		["Arx", "-NSDocumentRevisionsDebugMode", "--onboarding-check"],
		["Arx", "--onboarding-check", "-AppleLanguages"],
		["Arx", "-AppleLocale", "--onboarding-check"],
		["Arx", "--onboarding-check", "--arx-after-onboarding-check"],
	])
	internal func mixedRequestsCannotOpenEitherApp(arguments: [String]) {
		#expect(OnboardingCheckLaunch(arguments: arguments) == .invalid)
	}

	@Test(arguments: [
		["Arx"],
		["Arx", "arx://open?target=--arx-after-onboarding-check"],
		["Arx", "--", "--arx-after-onboarding-check"],
		["Arx", "--arx-after-onboarding-check=true"],
	])
	internal func onlyTheHandoffCanBypassTheNormalGuide(arguments: [String]) {
		#expect(OnboardingLaunchPolicy.presentsAutomatically(
			environment: [:],
			isHeadless: false,
			arguments: arguments
		))
	}

	@Test
	@MainActor
	internal func activatesTheOtherBrowserInsteadOfOpeningTheWorkspaceTwice() async throws {
		var activations: [Int] = []
		try await OnboardingCheckLaunch.openBrowser(
			bundleIdentifier: "test.arx",
			bundleURL: URL(filePath: "/fixture/Arx.app"),
			processIdentifier: 90,
			environment: [:],
			running: { identifier in
				#expect(identifier == "test.arx")
				return [
					.init(processIdentifier: 90) { activations.append(90); return true },
					.init(processIdentifier: 91) { activations.append(91); return true },
					.init(processIdentifier: 92) { activations.append(92); return true },
				]
			},
			open: { _, _ in Issue.record("A browser is already running") }
		)
		#expect(activations == [91])
	}

	@Test
	@MainActor
	internal func failedActivationNeverFallsBackToLaunchingAnotherBrowser() async {
		await #expect(throws: CocoaError.self) {
			try await OnboardingCheckLaunch.openBrowser(
				bundleIdentifier: "test.arx",
				bundleURL: URL(filePath: "/fixture/Arx.app"),
				processIdentifier: 90,
				environment: [:],
				running: { _ in [.init(processIdentifier: 91) { false }] },
				open: { _, _ in Issue.record("Opening the same workspace twice is unsafe") }
			)
		}
	}

	@Test
	@MainActor
	internal func freshBrowserGetsTheRequestedProfileAndSkipsOnlyThisLaunch() async throws {
		let bundle = URL(filePath: "/fixture/Arx Test.app")
		let environment: [String: String] = [
			"ARX_ENGINE_PROFILE": "/fixture/profile",
			"ARX_SKIP_RELOCATION": "1",
			"UNRELATED": "shell",
		]
		var opened: Bool = false
		try await OnboardingCheckLaunch.openBrowser(
			bundleIdentifier: "test.arx",
			bundleURL: bundle,
			processIdentifier: 90,
			environment: environment,
			running: { _ in [.init(processIdentifier: 90) { false }] },
			open: { url, configuration in
				opened = true
				#expect(url == bundle)
				#expect(configuration.createsNewApplicationInstance)
				#expect(configuration.activates)
				#expect(configuration.arguments == ["--arx-after-onboarding-check"])
				#expect(configuration.environment
				== [
					"ARX_ENGINE_PROFILE": "/fixture/profile",
					"ARX_SKIP_RELOCATION": "1",
				])

				let arguments = ["Arx"] + configuration.arguments
				#expect(OnboardingCheckLaunch(arguments: arguments) == .afterCheck)
				#expect(!OnboardingLaunchPolicy.presentsAutomatically(
					environment: [:],
					isHeadless: false,
					arguments: arguments
				))
			}
		)
		#expect(opened)
		#expect(OnboardingLaunchPolicy.presentsAutomatically(
			environment: [:],
			isHeadless: false,
			arguments: ["Arx"]
		))
	}

	@Test
	@MainActor
	internal func workspaceLaunchErrorsReachTheCheckHost() async {
		await #expect(throws: CocoaError(.fileNoSuchFile)) {
			try await OnboardingCheckLaunch.openBrowser(
				bundleIdentifier: "test.arx",
				bundleURL: URL(filePath: "/fixture/Arx.app"),
				processIdentifier: 90,
				environment: [:],
				running: { _ in [] },
				open: { _, _ in throw CocoaError(.fileNoSuchFile) }
			)
		}
	}
}
