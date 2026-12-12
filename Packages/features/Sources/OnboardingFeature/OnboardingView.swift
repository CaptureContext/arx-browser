import AppKit
import AppUI
import BrowserCore
import DefaultBrowserClient
import ExtensionsFeature
import MigrationAssistant
import MigrationAssistantFeature
import OutsideAgentsFeature
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

/// The onboarding window's content: the visible page over a footer with Back,
/// progress, Skip and Continue.
///
/// Entrance and page transitions are view-local animations keyed on store values
/// that change once per page, so no animation frames go through the store.
public struct OnboardingView: View {
	/// The transparent title bar's height, which holds the traffic lights.
	internal static let titleBarHeight: CGFloat = 28

	public let store: StoreOf<OnboardingFeature>

	internal let settings: StoreOf<SettingsFeature>
	internal let organization: () -> BrowserOrganization

	@SwiftUI.State
	internal var welcomeReady: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var hasAppeared: Bool

	/// How strongly the footer's soft edge shows, from the visible page's scrolling content.
	@SwiftUI.State
	private var footerEdge: CGFloat

	public init(
		store: StoreOf<OnboardingFeature>,
		settings: StoreOf<SettingsFeature>,
		organization: @escaping () -> BrowserOrganization
	) {
		self.store = store
		self.settings = settings
		self.organization = organization
		self._welcomeReady = .init(initialValue: store.step != .welcome)
		self._hasAppeared = .init(initialValue: false)
		self._footerEdge = .init(initialValue: 0)
	}

	public static var size: CGSize {
		let available: CGSize = NSScreen.main?.visibleFrame.size ?? .init(width: 1200, height: 800)
		let width: CGFloat = min(1200, max(760, available.width - 64))
		let height: CGFloat = min(800, max(540, available.height - 48))
		return .init(width: min(width, height * 1.55), height: min(height, width * 0.75))
	}

	public var body: some View {
		ZStack {
			if reduceMotion {
				page.id(pageID).transition(.opacity)
			} else {
				page.id(pageID).transition(.blurReplace(.downUp))
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.animation(pageAnimation, value: pageID)

		// A page's scrolling content runs under the footer, which sits over Arx's soft edge
		// down to the window's bottom, and takes its own clicks.
		.safeAreaInset(edge: .bottom, spacing: 0) {
			if store.showsFooter && !importing {
				footer
					.opacity(controlsVisible ? 1 : 0)
					.allowsHitTesting(controlsVisible)
					.accessibilityHidden(!controlsVisible)
					.background(alignment: .bottom) {
						OnboardingFooterEdge(reveal: footerEdge)
					}
			}
		}
		.onPreferenceChange(OnboardingFooterEdgeKey.self) { footerEdge = $0 }
		.background { OnboardingBackground(hero: store.step == .welcome) }
		.overlay(alignment: .top) {
			if store.showsFooter && controlsVisible {
				OnboardingTopBar(welcome: store.step == .welcome, status: syncHint)
					.ignoresSafeArea(edges: .top)
					.transition(.opacity)
			}
		}
		.animation(.easeOut(duration: 0.25), value: controlsVisible)
		.background { OnboardingKeyMonitor(handle: handleKey) }
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
		.scaleEffect(hasAppeared || reduceMotion ? 1 : 0.94)
		.opacity(hasAppeared ? 1 : 0)
		.onAppear {
			let animation: Animation = reduceMotion
			? .easeOut(duration: 0.25)
			: .spring(duration: 0.55, bounce: 0.2)
			withAnimation(animation) { hasAppeared = true }
		}
		.onChange(of: pageID) {
			AccessibilityNotification.Announcement(headline).post()
			let cue: OnboardingSounds.Cue = store.direction == .backward ? .skip : .turn
			OnboardingSounds.shared.play(store.step == .ready ? .ready : cue)
		}
	}

	internal var controlsVisible: Bool {
		store.step != .welcome || welcomeReady
	}

	private var syncHint: String? {
		guard store.page.migration?.phase == .choosing else { return nil }

		// A restored workspace already has its own explanation beneath the folders.
		guard store.iCloudResolution == .empty else { return nil }

		return store.didCheckForWorkspace
		? String.localized(.appUI.onboarding.iCloud.emptyHint)
		: String.localized(.appUI.onboarding.iCloud.synced)
	}

	private var importing: Bool {
		guard let migration = store.page.migration else { return false }

		switch migration.phase {
		case .importing, .cancelling: return true
		default: return false
		}
	}

	/// Changes once per page, tour pages included, so each one slides in.
	private var pageID: String {
		"\(store.index)-\(store.page.tour?.index ?? 0)"
	}

	/// The visible page's headline, which VoiceOver announces when it changes.
	private var headline: String {
		store.page.tour?.page?.demo.headline ?? store.step.headline
	}

	internal var progress: (count: Int, current: Int)? {
		store.progress.map { ($0.count, $0.current) }
	}

	@ViewBuilder
	private var page: some View {
		switch store.page {
		case .welcome:
			OnboardingWelcomePage(controlsVisible: $welcomeReady)

		case .search:
			searchPage

		case .appearance:
			themePage

		case .member:
			memberPage

		case .ready:
			OnboardingReadyPage()

		case .iCloud:
			if let page = store.scope(state: \.page.iCloud, action: \.page.iCloud) {
				OnboardingSyncPage(store: page)
					.task { page.send(.ui(.task)) }
			}

		case let .tour(tour):
			if let page = tour.page {
				OnboardingTourPage(demo: page.demo, practice: tour.practice) { action in
					if action.playsFeedback { OnboardingSounds.shared.play(.tick) }
					store.send(.page(.tour(.ui(.practice(page, action)))))
				}
			}

		case .placeholder:
			OnboardingPageLayout(
				title: store.step.headline,
				message: store.step.message
			) {
				OnboardingPlaceholderContent()
			}

		case .migration:
			if let page = store.scope(state: \.page.migration, action: \.page.migration) {
				OnboardingImportPage(store: page)
			}

		case .outsideAgents:
			if let page = store.scope(state: \.page.outsideAgents, action: \.page.outsideAgents) {
				OnboardingChoicePage(step: .outsideAgents) {
					ScrollView {
						OutsideAgentsView(store: page)
							.padding(20)
							.background(.thinMaterial, in: .rect(cornerRadius: 22))
							.overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.08)) }
							.frame(maxWidth: 630)
					}
					.scrollBounceBehavior(.basedOnSize)
					.defaultScrollAnchor(.center, for: .alignment)
					.onboardingFooterEdge()
				}
			}

		case .connectAgent:
			if let page = store.scope(state: \.page.connectAgent, action: \.page.connectAgent) {
				OnboardingPageLayout(
					title: store.step.headline,
					message: store.step.message
				) {
					OnboardingConnectAgentPage(store: page)
				}
			}

		case .defaultBrowser:
			if let page = store.scope(state: \.page.defaultBrowser, action: \.page.defaultBrowser) {
				linkPage(note: page.note)
					.task { page.send(.ui(.task)) }
			}
		}
	}

	internal var footer: OnboardingFooter {
		var controls: OnboardingFooter = actions
		controls.acceptsReturn = store.state.allowsReturn(hasMemberNumber: store.step == .member && hasMemberNumber)
		controls.showsSkipOnLeadingEdge = store.step == .welcome
		return controls
	}

	private var actions: OnboardingFooter {
		if store.step == .member || store.step == .ready || store.step == .search || store.step == .appearance {
			return preferenceFooter
		}

		if let defaultBrowser = store.page.defaultBrowser {
			return defaultBrowserFooter(defaultBrowser)
		}

		if let migration = store.page.migration {
			return migrationFooter(migration)
		}

		if let connectAgent = store.page.connectAgent {
			return connectAgentFooter(connectAgent)
		}

		if let iCloud = store.page.iCloud {
			return iCloudFooter(iCloud)
		}

		let isWelcome: Bool = store.step == .welcome && store.mode == .flow
		let skipTitle: String = if isWelcome {
			String.localized(.appUI.onboarding.skipSetup)
		} else if store.page.tour != nil {
			String.localized(.appUI.onboarding.tour.skip)
		} else {
			String.localized(.appUI.onboarding.skip)
		}

		return OnboardingFooter(
			progress: progress,
			back: store.canGoBack ? { store.send(.ui(.back)) } : nil,
			skipTitle: skipTitle,
			skip: { store.send(.ui(isWelcome ? .skipSetup : .skip)) },
			primaryTitle: isWelcome ? String.localized(.appUI.onboarding.getStarted) : String.localized(.appUI.onboarding.continue)
		) {
			if store.step == .welcome {
				store.send(.page(.welcome(.ui(.getStarted))))
			} else {
				store.send(.ui(.continueSetup))
			}
		}
	}

	/// Not Now and Make Default while Arx isn't the default; Continue once it is.
	private func defaultBrowserFooter(_ page: OnboardingDefaultBrowser.State) -> OnboardingFooter {
		let back: (() -> Void)? = store.canGoBack ? { store.send(.ui(.back)) } : nil

		guard page.canMakeDefault || page.isRequesting else {
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: String.localized(.appUI.onboarding.skip),
				skip: page.status == .isDefault ? nil : { store.send(.ui(.skip)) },
				primaryTitle: String.localized(.appUI.onboarding.continue),
				primary: { store.send(.ui(.continueSetup)) }
			)
		}

		return OnboardingFooter(
			progress: progress,
			back: back,
			skipTitle: String.localized(.appUI.onboarding.defaultBrowser.notNow),
			skip: { store.send(.ui(.skip)) },
			primaryTitle: String.localized(.appUI.onboarding.defaultBrowser.makeDefault),
			primary: { store.send(.page(.defaultBrowser(.ui(.makeDefault)))) },
			isEnabled: !page.isRequesting
		)
	}

	/// Only the final, explicit sync action commits this Mac's selection.
	private func iCloudFooter(_ page: OnboardingICloud.State) -> OnboardingFooter {
		let back: (() -> Void)? = store.canGoBack ? { store.send(.ui(.back)) } : nil
		let sync: String = String.localized(.appUI.onboarding.iCloud.sync)
		let continueWithoutWaiting: String = String.localized(.appUI.onboarding.iCloud.continueWithoutWaiting)

		switch page.phase {
		case .checking, .ready:
			let canChoose: Bool = page.selection != nil
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: String.localized(.appUI.onboarding.iCloud.notNow),
				skip: { store.send(.page(.iCloud(.ui(.notNow)))) },
				primaryTitle: canChoose ? String.localized(.appUI.onboarding.iCloud.choose) : sync,
				primary: { store.send(.page(.iCloud(.ui(canChoose ? .chooseCategories : .sync)))) },
				isPrimaryEnabled: page.phase == .ready
			)

		case .choosing:
			let hasSelection: Bool = page.selection?.enabled.isEmpty == false
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: String.localized(.appUI.onboarding.iCloud.notNow),
				skip: nil,
				primaryTitle: hasSelection ? sync : String.localized(.appUI.onboarding.iCloud.withoutSync),
				primary: { store.send(.page(.iCloud(.ui(hasSelection ? .sync : .notNow)))) }
			)

		case .syncing where page.isSlow:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: continueWithoutWaiting,
				skip: nil,
				primaryTitle: continueWithoutWaiting,
				primary: { store.send(.page(.iCloud(.ui(.continueWithoutWaiting)))) }
			)

		case .syncing:
			// Leaving now would go on without waiting, which is offered once it's slow.
			return OnboardingFooter(
				progress: progress,
				back: nil,
				skipTitle: continueWithoutWaiting,
				skip: nil,
				primaryTitle: nil,
				primary: nil
			)

		case .failed:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: continueWithoutWaiting,
				skip: { store.send(.page(.iCloud(.ui(.continueWithoutWaiting)))) },
				primaryTitle: String.localized(.appUI.onboarding.iCloud.tryAgain),
				primary: { store.send(.page(.iCloud(.ui(.sync)))) }
			)

		case .finished(.adopted) where store.mode == .flow:
			return OnboardingFooter(
				progress: progress,
				back: nil,
				skipTitle: String.localized(.appUI.onboarding.iCloud.setup),
				skip: { store.send(.ui(.continueSetup)) },
				primaryTitle: String.localized(.appUI.onboarding.ready.open),
				primary: { store.send(.ui(.skipSetup)) }
			)

		case .finished:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: String.localized(.appUI.onboarding.skip),
				skip: nil,
				primaryTitle: String.localized(.appUI.onboarding.continue),
				primary: { store.send(.ui(.continueSetup)) }
			)
		}
	}

	/// Later and "Connect <provider>" while a provider is ready and none is connected yet;
	/// Later and Continue otherwise.
	private func connectAgentFooter(_ page: OnboardingConnectAgent.State) -> OnboardingFooter {
		let back: (() -> Void)? = store.canGoBack ? { store.send(.ui(.back)) } : nil
		let later: String = String.localized(.appUI.onboarding.connectAgent.later)

		guard page.connected == nil, let provider = page.suggestedProvider else {
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: later,
				skip: page.connected == nil ? { store.send(.ui(.skip)) } : nil,
				primaryTitle: String.localized(.appUI.onboarding.continue),
				primary: { store.send(.ui(.continueSetup)) }
			)
		}

		return OnboardingFooter(
			progress: progress,
			back: back,
			skipTitle: later,
			skip: { store.send(.ui(.skip)) },
			primaryTitle: String.localized(.appUI.onboarding.connectAgent.connectProvider(provider.title)),
			primary: { store.send(.page(.connectAgent(.ui(.connect(provider))))) }
		)
	}

	/// Start Fresh and "Bring from <browser>" while choosing, Try Again after a partial,
	/// failed or cancelled import, and Continue once it completed or nothing can be imported.
	private func migrationFooter(_ page: OnboardingImport.State) -> OnboardingFooter {
		let back: (() -> Void)? = store.canGoBack ? { store.send(.ui(.back)) } : nil
		let startFresh: String = String.localized(.appUI.onboarding.makeItYours.startFresh)

		switch page.phase {
		case .finished where page.canRetry:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: String.localized(.appUI.onboarding.continue),
				skip: { store.send(.ui(.skip)) },
				primaryTitle: String.localized(.appUI.onboarding.makeItYours.retry),
				primary: { store.send(.page(.migration(.ui(.retry)))) }
			)

		case .finished:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: startFresh,
				skip: page.isCompleted ? nil : { store.send(.ui(.skip)) },
				primaryTitle: String.localized(.appUI.onboarding.continue),
				primary: { store.send(.ui(.continueSetup)) }
			)

		case .choosing where page.selectedSource != nil:
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: startFresh,
				skip: { store.send(.ui(.skip)) },
				primaryTitle: String.localized(.appUI.onboarding.makeItYours.bring(page.selectedSource?.name ?? "")),
				primary: { store.send(.page(.migration(.ui(.bring)))) },
				isPrimaryEnabled: page.canImport
			)

		case .idle, .discovering, .choosing, .importing, .cancelling:
			// Nothing to bring yet, or an import running: Continue only, refused until it ends.
			return OnboardingFooter(
				progress: progress,
				back: back,
				skipTitle: startFresh,
				skip: nil,
				primaryTitle: String.localized(.appUI.onboarding.continue),
				primary: { store.send(.ui(.continueSetup)) },
				isEnabled: page.canClose
			)
		}
	}

	private var pageAnimation: Animation {
		reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.4)
	}
}

private struct OnboardingPlaceholderContent: View {
	internal var body: some View {
		RoundedRectangle(cornerRadius: 12, style: .continuous)
			.strokeBorder(.quaternary, style: .init(lineWidth: 1, dash: [5, 5]))
			.overlay {
				Text(localized: .appUI.onboarding.placeholder)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.padding(24)
			}
			.padding(.bottom, 8)
	}
}

private struct OnboardingImportPage: View {
	internal let store: StoreOf<OnboardingImport>

	internal var body: some View {
		if let migration = store.scope(state: \.migration, action: \.migration) {
			// The header bar sits below the window's traffic lights, and its soft edge runs
			// under them to the top of the window.
			MigrationAssistantView(store: migration, barTopInset: OnboardingView.titleBarHeight)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background(ArxModalMetrics.background)
		} else {
			OnboardingImportSummaryPage(
				summary: store.state.summary,
				selectBrowser: { store.send(.ui(.selectSource(.init(rawValue: $0)))) },
				toggleCategory: { category in
					guard let category = MigrationCategory(category) else { return }

					OnboardingSounds.shared.play(.toggle)
					store.send(.ui(.toggleCategory(category)))
				},
				setKeepsSpaces: {
					OnboardingSounds.shared.play(.toggle)
					store.send(.ui(.setKeepsSpaces($0)))
				},
				customize: { store.send(.ui(.customize)) },
				cancel: { store.send(.ui(.cancel)) },
				allowFullDiskAccess: { store.send(.ui(.allowFullDiskAccess)) },
				setUpPasswords: { store.send(.ui(.setUpPasswords)) },
				skipExtensions: { store.send(.extensionImport(.ui(.skipAll))) }
			)
			.task { store.send(.ui(.task)) }
			.onChange(of: store.selectedSourceID) { old, _ in
				if old != nil { OnboardingSounds.shared.play(.tick) }
			}
			.onChange(of: store.phase) { _, phase in
				switch phase {
				case .importing: OnboardingSounds.shared.play(.transfer)
				case .finished: OnboardingSounds.shared.play(store.isCompleted ? .valid : .issue)
				default: break
				}
			}

			// DEV-845: each store extension from the import gets the usual review.
			.extensionImportReview(store.scope(state: \.extensionImport, action: \.extensionImport))
		}
	}
}

extension OnboardingDefaultBrowser.State {
	/// What the page says under its illustration.
	fileprivate var note: OnboardingDefaultBrowserPage.Note {
		switch status {
		case .isDefault:
			.isDefault

		case let .otherBrowser(name):
			outcome == .declined ? .declined : .otherBrowser(name)

		case .unavailable, nil:
			.none
		}
	}
}
