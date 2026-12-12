import AppKit
import BrowserCore
import Foundation
import MigrationAssistant
import MigrationAssistantFeature
import SettingsFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature
@testable import OnboardingFeature

/// Exercises keyboard and pointer dispatch on one real store. No live browser,
/// provider sign-in or system default change is needed.
@MainActor
@Suite(.dependencies)
internal struct OnboardingWindowTests {
	fileprivate static var fixture: BrowserOrganization {
		let first = Profile.ID(rawValue: UUID(1))
		let second = Profile.ID(rawValue: UUID(2))
		return .init(
			profiles: [.init(id: first, name: "Personal"), .init(id: second, name: "Work")],
			spaces: [
				.init(
					id: .init(rawValue: UUID(3)),
					profileID: first,
					name: "Home"
				),
				.init(
					id: .init(rawValue: UUID(4)),
					profileID: second,
					name: "Studio"
				),
			],
			tabs: []
		)
	}

	@Test
	internal func choosingAProviderEditsOnlyTheProfileThatWillOpen() throws {
		let workspace: BrowserOrganization = Self.fixture
		var state: AppFeature.State = .launching(
			main: .init(organization: workspace, spaceID: workspace.spaces[0].id),
			preferences: .init()
		)
		state.onboarding = .init(
			completedSteps: [.welcome, .migration],
			destination: .init(profileID: workspace.profiles[0].id, spaceID: workspace.spaces[0].id)
		)
		state.onboarding?.importedSpaceID = workspace.spaces[1].id

		let store = Store(initialState: state, reducer: AppFeature.init)
		let scoped: StoreOf<OnboardingFeature>? = store.scope(state: \.onboarding, action: \.onboarding)
		let page = try #require(scoped)
		let view = OnboardingView(
			store: page,
			settings: store.scope(state: \.settings, action: \.settings),
			organization: { store.main.sidebar.organization }
		)

		#expect(view.selectedEngine == .google)
		#expect(try view.handleKey(key(126)))
		#expect(view.selectedEngine == SearchEngine.allCases.last)
		#expect(try view.handleKey(key(125)))
		#expect(view.selectedEngine == .google)
		#expect(try view.handleKey(key(125)))
		#expect(store.main.sidebar.organization.profiles[1].searchEngine == .duckDuckGo)
		#expect(store.main.sidebar.organization.profiles[0].searchEngine == nil)

		#expect(try view.handleKey(key(36)))
		#expect(page.step == .appearance)
		#expect(try view.handleKey(key(124)))
		#expect(store.settings.general.appTheme == .light)
		#expect(try view.handleKey(key(51)))
		#expect(page.step == .search)
		#expect(try view.handleKey(key(51)))
		#expect(page.step == .search)
		#expect(try view.handleKey(key(36, modifiers: .command)))
		#expect(page.step == .appearance)
	}

	@Test
	internal func routingAndCardUseTheSameSettingsAsTheBrowser() throws {
		let settings = Store(initialState: SettingsFeature.State(), reducer: SettingsFeature.init)
		let store = Store(
			initialState: OnboardingFeature.State(mode: .step(.defaultBrowser)),
			reducer: OnboardingFeature.init
		)
		let view = OnboardingView(store: store, settings: settings) { Self.fixture }

		#expect(settings.routingPreferences.fallback == RoutingPreferences.defaultFallback)
		#expect(view.selectedRoute == .ask)
		#expect(try view.handleKey(key(125)))
		#expect(settings.routingPreferences.fallback == .init(scope: .currentSpace, mode: .littleArx))
		#expect(try view.handleKey(key(125)))
		#expect(settings.routingPreferences.fallback == .init(scope: .currentSpace, mode: .mainBrowser))
		#expect(try view.handleKey(key(125)))
		#expect(settings.routingPreferences.fallback == RoutingPreferences.defaultFallback)

		settings.send(.links(.ui(.routing(.fallbackChanged(nil)))))
		#expect(view.selectedRoute == .ask)
		view.selectRoute(.ask)
		#expect(settings.routingPreferences.fallback == nil)

		view.selectCard(.titanium)
		#expect(settings.general.identityCardStyle == .titanium)
		#expect(settings.arx.memberNumber.status == .notClaimed)
	}

	@Test
	internal func plainReturnDoesNotStartSyncOrSkipAnExercise() throws {
		for step in [OnboardingStep.iCloud, .tour, .member] {
			var initial = OnboardingFeature.State(mode: .step(step))
			if step == .iCloud { initial.page = .iCloud(.init(phase: .ready)) }
			let store = Store(initialState: initial, reducer: OnboardingFeature.init)
			let settings = Store(initialState: SettingsFeature.State(), reducer: SettingsFeature.init)
			let view = OnboardingView(store: store, settings: settings) { Self.fixture }
			#expect(try view.handleKey(key(36)))
			#expect(store.state == initial)
		}
	}

	@Test
	internal func returnFinishesAnAlreadyClaimedCard() throws {
		var initial = OnboardingFeature.State()
		initial.index = try #require(initial.steps.firstIndex(of: .member))
		initial.page = .member
		let store = Store(initialState: initial, reducer: OnboardingFeature.init)
		var preferences = SettingsFeature.State()
		preferences.arx.memberNumber.status = .claimed(.init(
			index: 42,
			registeredOn: "2026-11-18",
			provider: .apple
		))
		let settings = Store(initialState: preferences, reducer: SettingsFeature.init)
		let view = OnboardingView(store: store, settings: settings) { Self.fixture }

		#expect(view.footer.acceptsReturn)
		#expect(try view.handleKey(key(36)))
		#expect(store.step == .ready)
		#expect(view.footer.acceptsReturn)
	}

	@Test
	internal func iCloudChoicesRequireExplicitConfirmationAndAllowBackingOut() throws {
		var initial = OnboardingFeature.State(mode: .step(.iCloud))
		initial.page = .iCloud(.init(
			phase: .ready,
			selection: .init(available: [.organization, .history], enabled: [.organization])
		))
		let store = Store(initialState: initial, reducer: OnboardingFeature.init)
		let settings = Store(initialState: SettingsFeature.State(), reducer: SettingsFeature.init)
		let view = OnboardingView(store: store, settings: settings) { Self.fixture }

		#expect(!view.footer.acceptsReturn)
		#expect(try view.handleKey(key(36)))
		#expect(store.state == initial)
		#expect(try view.handleKey(key(36, modifiers: .command)))
		#expect(store.page.iCloud?.phase == .choosing)
		#expect(view.footer.back != nil)
		#expect(try view.handleKey(key(36)))
		#expect(store.page.iCloud?.phase == .choosing)
		#expect(try view.handleKey(key(51)))
		#expect(store.state == initial)
	}

	private func key(
		_ code: UInt16,
		modifiers: NSEvent.ModifierFlags = []
	) throws -> NSEvent {
		try #require(NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "",
			charactersIgnoringModifiers: "",
			isARepeat: false,
			keyCode: code
		))
	}
}

/// Offscreen snapshots of the composed pages with effects disabled.
@MainActor
@Suite(.renderTurn, .dependencies, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct OnboardingWindowSnapshots {
	private var profileReview: OnboardingImport.State {
		let workspace: BrowserOrganization = OnboardingWindowTests.fixture
		let destination: MigrationDestination = .init(
			profileID: workspace.profiles[0].id,
			spaceID: workspace.spaces[0].id,
			defaultRoute: .newProfile,
			excludedProfileIDs: ["work"]
		)
		let source: MigrationSource = .init(
			id: .search,
			kind: .externalBrowser,
			name: "Search",
			categories: [.bookmarks],
			preservesOrganization: true
		)
		let review: MigrationAssistantFeature.State = .init(
			destination: destination,
			mappings: [
				.init(id: "personal", sourceName: "Personal"),
				.init(
					id: "work",
					sourceName: "Work",
					isIncluded: false
				),
			],
			mapsToNewProfiles: true,
			phase: .previewing,
			sources: [source],
			selectedSourceID: source.id,
			selectedCategories: [.bookmarks],
			preview: .init(
				sourceID: source.id,
				snapshotID: "sample",
				destination: destination,
				categories: [
					.init(
						category: .bookmarks,
						items: [
							.init(
								key: .init(
									sourceID: source.id,
									category: .bookmarks,
									sourceItemID: "sample"
								),
								title: "Studio Eight",
								url: URL(string: "https://studio.example/open")
							),
						]
					),
				],
				profiles: [
					.init(id: "personal", name: "Personal"),
					.init(id: "work", name: "Work"),
				]
			)
		)
		return .init(
			phase: .choosing,
			sources: [source],
			selectedSourceID: source.id,
			migration: review
		)
	}

	@Test
	internal func choicesAndHandOff() throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let steps: [OnboardingStep] = [
			.migration, .search, .appearance, .connectAgent, .outsideAgents, .defaultBrowser, .member, .ready,
		]
		let draft = OnboardingICloud.Selection(
			available: [.organization, .preferences, .history, .archive],
			enabled: [.organization, .preferences]
		)
		let examples: [(step: OnboardingStep, key: String, cloud: OnboardingICloud.State?)] = steps.map {
			($0, $0.rawValue, nil)
		}
		+ [
			(.member, "claimed", nil),
			(.iCloud, "cloud", .init(phase: .ready, selection: draft)),
			(.iCloud, "cloudChoices", .init(phase: .choosing, selection: draft)),
			(.iCloud, "cloudProgress", .init(phase: .syncing(.preferences), selection: draft)),
			(.iCloud, "cloudSlow", .init(
				phase: .syncing(.organization),
				selection: draft,
				isSlow: true
			)),
			(.iCloud, "cloudRestored", .init(phase: .finished(.adopted(lastUsedSpaceID: nil)))),
		]
		for (step, key, cloud) in examples {
			for (dark, wide) in [(false, false), (true, false), (false, true), (true, true)] {
				let size: CGSize = wide ? .init(width: 1200, height: 800) : .init(width: 760, height: 540)
				var initial = OnboardingFeature.State(offersICloud: true)
				if step == .connectAgent {
					initial.steps = OnboardingFlow.steps(includesConnectAgent: true)
				}
				initial.index = try #require(initial.steps.firstIndex(of: step))
				initial.page = OnboardingFeature.State(mode: .step(step)).page
				if let cloud { initial.page = .iCloud(cloud) }
				if step == .migration {
					initial.page = .migration(profileReview)
				}
				if step == .connectAgent {
					initial.page = .connectAgent(.init(
						providers: [.claude, .openAI],
						accounts: [
							.claude: .init(provider: .claude, status: .runtimeMissing),
							.openAI: .init(provider: .openAI, status: .signedIn(.init(id: "demo", plan: "plus"))),
						]
					))
				}
				if step == .outsideAgents {
					initial.page = .outsideAgents(.init(tool: .init(installation: .notInstalled), apps: []))
				}
				if step == .defaultBrowser {
					initial.page = .defaultBrowser(.init(status: .otherBrowser("Safari")))
				}
				let store = Store(initialState: initial) {
					EmptyReducer<OnboardingFeature.State, OnboardingFeature.Action>()
				}
				var preferences = SettingsFeature.State()
				if step == .member {
					preferences.arx.memberNumber = .init(providers: [.apple], isLoaded: true)
					if key == "claimed" {
						preferences.arx.memberNumber.status = .claimed(.init(
							index: 42,
							registeredOn: "2026-11-18",
							provider: .apple
						))
					}
				}
				let settings = Store(initialState: preferences) {
					EmptyReducer<SettingsFeature.State, SettingsFeature.Action>()
				}
				let workspace = OnboardingWindowTests.fixture
				let view = OnboardingView(store: store, settings: settings) { workspace }
					.frame(width: size.width, height: size.height)
				let host = NSHostingView(rootView: view)
				let window = NSWindow(
					contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
					styleMask: [.borderless],
					backing: .buffered,
					defer: false
				)
				window.isReleasedWhenClosed = false
				window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
				window.contentView = host
				defer { window.close() }

				for _ in 0..<8 {
					host.layoutSubtreeIfNeeded()
					RunLoop.main.run(until: .now.addingTimeInterval(0.05))
				}
				let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
				host.cacheDisplay(in: host.bounds, to: bitmap)
				let data = try #require(bitmap.representation(using: .png, properties: [:]))
				let variant: String = wide ? "wide" : "compact"
				let name: String = "essentials-\(key)-\(variant)-\(dark ? "dark" : "light").png"
				try data.write(to: directory.appending(path: name))
			}
		}
	}
}
