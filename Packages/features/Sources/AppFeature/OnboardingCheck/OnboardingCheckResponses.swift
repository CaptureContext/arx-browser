import AppUI
import BrowserCore
import BrowserEngineClient
import DefaultBrowserClient
import Foundation
import Observation
import OnboardingFeature
import WorkspaceSync
import _ComposableArchitecture

/// Each response belongs to one run. Read the selection when the request
/// starts, including retries, so a menu change cannot rewrite a past result.
@MainActor
@Observable
internal final class OnboardingCheckResponses {
	internal enum Cloud: CaseIterable, Sendable {
		case empty
		case restored
		case failure
		case offline
		case slow
	}

	internal var cloud: Cloud = .empty
	internal var memberSucceeds: Bool = true
	internal var acceptsDefault: Bool = true
	internal private(set) var isDefault: Bool?
	internal var migration: OnboardingCheckMigration.Outcome = .success {
		didSet {
			let outcome = migration
			migrationResponse.setValue(outcome)
		}
	}

	// Import discovery runs synchronously outside the main actor.
	private let migrationResponse: LockIsolated<OnboardingCheckMigration.Outcome> = .init(.success)

	internal init() {}

	internal func install(
		in dependencies: inout DependencyValues,
		settings: OnboardingCheckSettings,
		delay: Duration
	) {
		dependencies.defaultAppStorage = .inMemory
		dependencies.defaultFileStorage = .inMemory
		dependencies.openURL = .init { _ in false }
		dependencies.browserEngine = .init { .notIntegrated }
		dependencies.workspaceSync = cloudClient(delay: delay)
		dependencies.defaultBrowser = .init(
			isAvailable: { true },
			isDefault: { [self] _ in isDefault == true },
			currentBrowserName: { "Safari" },
			requestDefault: { [self] _ in
				let accepts = acceptsDefault
				try await Task.sleep(for: delay * 2)
				isDefault = accepts
			},
			currentBrowserIdentifier: { "com.apple.Safari" }
		)
		OnboardingCheckMigration.install(
			in: &dependencies,
			organization: settings.organization,
			outcome: { [migrationResponse] in migrationResponse.value },
			stepDelay: delay
		) { workspace in
			await MainActor.run { settings.didImport(workspace) }
		}
	}

	private func cloudClient(delay: Duration) -> WorkspaceSyncClient {
		var client: WorkspaceSyncClient = .unavailable
		client.isAvailable = { true }
		client.accountIsAvailable = {
			do {
				try await Task.sleep(for: delay / 2)
				return true
			} catch {
				return false
			}
		}
		client.statusUpdates = {
			AsyncStream { continuation in
				continuation.yield(.init(onboardingSelection: [.organization, .preferences]))
				continuation.finish()
			}
		}
		client.joinWithSelection = { [self] categories in
			await Self.stream(
				cloud,
				categories: categories,
				delay: delay
			)
		}
		return client
	}

	private static func stream(
		_ response: Cloud,
		categories: Set<SyncCategory>,
		delay: Duration
	) -> AsyncStream<OnboardingSyncEvent> {
		AsyncStream { continuation in
			let fetch = Task {
				defer { continuation.finish() }
				do {
					// The first round trip can fail before a single category arrives.
					try await Task.sleep(for: delay)
					if response == .offline {
						continuation.yield(.unavailable)
						return
					}
					for category in SyncCategory.allCases where categories.contains(category) {
						continuation.yield(.fetching(category))
						let retrieving = response == .restored || response == .slow
						let cost: Int = switch category {
						case .organization: 6
						case .history, .archive: 4
						case .preferences: 2
						}
						try await Task.sleep(for: retrieving ? delay * cost : delay * 5 / 4)
						if response == .failure { break }
					}
					switch response {
					case .offline:
						return
					case .failure:
						continuation.yield(.failed(String.localized(.appUI.onboarding.check.simulatedError)))
					case .slow:
						// Exercise the actual patience timer and the continue-in-background path.
						try await Task.sleep(for: OnboardingICloud.patience + .seconds(5))
						continuation.yield(.finished(.init(hasWorkspace: false)))
					case .restored, .empty:
						let restored: Bool = response == .restored && categories.contains(.organization)
						continuation.yield(.finished(.init(hasWorkspace: restored)))
					}
				} catch {
					return
				}
			}
			continuation.onTermination = { _ in fetch.cancel() }
		}
	}
}
