import AppUI
import BrowserCore
import BrowserExtensionsClient
import Foundation
import MigrationAssistant
import OnboardingFeature
import _ComposableArchitecture

/// Run the normal preview, mapping, cancellation and retry logic against one check session's
/// sample browsers. Neither the live browser adapters nor the app's workspace bridge take part.
internal enum OnboardingCheckMigration {
	internal enum Outcome: CaseIterable, Sendable {
		case success
		case large
		case failure
		case noBrowsers
	}

	/// The runner starts its execution task inside this scope. Its snapshot read and
	/// every category commit inherit the same decision, even when the inspector changes.
	@TaskLocal
	private static var executionOutcome: Outcome?

	private static let adapters: [MigrationSourceAdapter] = makeAdapters()

	/// Essentials paces each category by its item count. The large-library
	/// scenario spends additional time opening and writing the same sample.
	internal static func commitDuration(
		base: Duration,
		items: Int,
		outcome: Outcome
	) -> Duration {
		guard base > .zero else { return .zero }

		let work = base + .milliseconds(min(45, items) * 7)
		return outcome == .large ? work * 5 : work
	}

	/// Configure can choose another source without moving the wheel. After Done,
	/// the assistant is gone but its confirmed plan still identifies that source.
	internal static func browserName(for page: OnboardingImport.State?) -> String? {
		guard let page else { return nil }
		if let assistant = page.migration { return assistant.selectedSource?.name }
		if let sourceID = page.plan?.sourceID {
			return adapters.first { $0.source.id == sourceID }?.source.name
		}
		return page.selectedSource?.name
	}

	internal static func importedCount(for page: OnboardingImport.State?) -> Int? {
		if let assistant = page?.migration { return assistant.report?.importedCount }
		return page?.report?.importedCount
	}

	internal static func install(
		in dependencies: inout DependencyValues,
		organization: BrowserOrganization,
		outcome: @escaping @Sendable () -> Outcome,
		stepDelay: Duration = .milliseconds(445),
		onImport: @escaping @Sendable (BrowserOrganization) async -> Void
	) {
		let destination: LockIsolated<MigrationDestinationState> = .init(
			.init(organization: organization, ledger: .init())
		)
		let writer = MigrationDestinationWriter(
			state: { destination.value },
			commit: { batch in
				guard let outcome = executionOutcome else { throw CocoaError(.fileWriteUnknown) }
				let duration = commitDuration(
					base: stepDelay,
					items: batch.items.count,
					outcome: outcome
				)
				try await Task.sleep(for: duration)
				guard outcome == .success || outcome == .large else { throw CocoaError(.fileWriteUnknown) }

				let updated = try destination.withValue { state in
					let current = state.organization
					state.organization = try current.applyingMigration(
						batch,
						ledger: &state.ledger,
						makeID: UUID.init
					)
					return state.organization
				}
				await onImport(updated)
			}
		)
		let runner = MigrationAssistantClient.running(adapters: adapters, writer: writer)

		// A running client can normally register a real file adapter. Only expose its
		// sample-backed operations and keep addFile at its rejecting default.
		dependencies.migrationAssistant = .init(
			discover: {
				let unavailable = outcome() == .noBrowsers
				try await Task.sleep(for: stepDelay / 3)
				return unavailable ? [] : try await runner.discover()
			},
			inspect: { source, categories, target in
				guard outcome() != .noBrowsers else { throw MigrationFailure.unknownSource }

				try await Task.sleep(for: outcome() == .large ? stepDelay * 2 : stepDelay / 4)
				return try await runner.inspect(source, categories, target)
			},
			execute: { plan in
				$executionOutcome.withValue(outcome()) { runner.execute(plan) }
			},
			cancel: runner.cancel,
			receivingProfile: runner.receivingProfile
		)
		dependencies.fullDiskAccess = .constant(true)
		dependencies.credentialMigration = .unattended
		dependencies.browserExtensions = .init()
	}

	private static func makeAdapters() -> [MigrationSourceAdapter] {
		func browser(
			_ id: String,
			_ name: String,
			favorites: Int,
			bookmarks: Int,
			tabs: Int,
			history: Int
		) -> MigrationSourceAdapter {
			var counts: [(MigrationCategory, Int)] = [
				(.favorites, favorites),
				(.bookmarks, bookmarks),
				(.openTabs, tabs),
			]
			if history > 0 { counts.append((.history, history)) }

			// Model a synthetic export. Archives offer no credentials. The picker uses
			// the bundle identifier for the icon only, never for the sample records.
			let source = MigrationSource(
				id: .init(rawValue: id),
				kind: .arxArchive,
				name: name,
				categories: counts.map(\.0),
				preservesOrganization: true,
				applicationIdentifier: applicationIdentifier(for: id)
			)
			let snapshot = Self.snapshot(id: id, counts: counts)
			return .init(source: source) {
				guard executionOutcome != .noBrowsers else { throw MigrationFailure.unknownSource }

				return snapshot
			}
		}

		return [
			browser(
				"search",
				"Search",
				favorites: 5,
				bookmarks: 12,
				tabs: 4,
				history: 0
			),
			browser(
				"yab",
				"Yab",
				favorites: 8,
				bookmarks: 15,
				tabs: 5,
				history: 21
			),
			browser(
				"safari",
				"Safari",
				favorites: 4,
				bookmarks: 32,
				tabs: 8,
				history: 50
			),
			browser(
				"arc",
				"Arc",
				favorites: 7,
				bookmarks: 24,
				tabs: 6,
				history: 18
			),
			browser(
				"chrome",
				"Google Chrome",
				favorites: 6,
				bookmarks: 28,
				tabs: 9,
				history: 45
			),
			browser(
				"helium",
				"Helium",
				favorites: 3,
				bookmarks: 10,
				tabs: 5,
				history: 12
			),
			browser(
				"ardia",
				"Ardia",
				favorites: 4,
				bookmarks: 16,
				tabs: 3,
				history: 20
			),
			browser(
				"cra",
				"Cra",
				favorites: 6,
				bookmarks: 21,
				tabs: 4,
				history: 16
			),
			browser(
				"dia",
				"Dia",
				favorites: 5,
				bookmarks: 18,
				tabs: 7,
				history: 30
			),
		]
	}

	private static func applicationIdentifier(for id: String) -> String? {
		switch id {
		case "search": "com.officecommun.search"
		case "safari": "com.apple.Safari"
		case "arc": "company.thebrowser.Browser"
		case "chrome": ChromiumBrowser.chrome.applicationIdentifier
		case "helium": ChromiumBrowser.helium.applicationIdentifier
		case "dia": ChromiumBrowser.dia.applicationIdentifier
		default: nil
		}
	}

	private static func snapshot(
		id: String,
		counts: [(MigrationCategory, Int)]
	) -> MigrationSnapshot {
		let personal = MigrationSourceSpace(
			id: "\(id).today",
			name: String.localized(.appUI.chat.recentsToday),
			profile: .init(id: "\(id).personal", name: String.localized(.appUI.profile.createPlaceholder))
		)
		let work = MigrationSourceSpace(
			id: "\(id).design",
			name: String.localized(.appUI.onboarding.tour.sample.page.label),
			profile: .init(id: "\(id).work", name: String.localized(.appUI.settings.example.profileName))
		)
		var records: [MigrationRecord] = []
		for (category, count) in counts {
			for index in 0..<count {
				let space = index.isMultiple(of: 2) ? personal : work
				let itemID: String = "\(category.rawValue)-\(index)"
				records.append(.init(
					sourceItemID: itemID,
					category: category,
					title: "\(space.name) \((index + 1).formatted())",
					url: "https://\(id).example/\(itemID)",
					space: category == .bookmarks || category == .openTabs ? space : nil,
					profile: space.profile,
					lastVisited: category == .history ? Date(timeIntervalSince1970: 1_725_000_000 - Double(index)) : nil
				))
			}
		}
		return .init(id: id, records: records)
	}
}
