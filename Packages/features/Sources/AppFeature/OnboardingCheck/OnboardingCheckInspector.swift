import AppUI
import BrowserCore
import ChatFeature
import OnboardingFeature
import SwiftUI
import WorkspaceSync
import _ComposableArchitecture

/// The top group changes subsequent requests. The bottom group observes the
/// guide and its private preferences, including partially completed choices.
internal struct OnboardingCheckInspector: View {
	private let session: OnboardingCheckSession

	internal init(session: OnboardingCheckSession) {
		self.session = session
	}

	internal var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				VStack(alignment: .leading, spacing: 6) {
					HStack {
						Text(session.guide.step.title)
							.font(.headline)
							.accessibilityLabel(Text(localized: .appUI.onboarding.check.currentStep))
							.accessibilityValue(session.guide.step.title)
						Spacer()
						if let progress = session.guide.progress {
							Text(verbatim: "\(progress.current + 1) / \(progress.count)")
								.monospacedDigit()
								.foregroundStyle(.secondary)
						}
					}
					if let progress = session.guide.progress {
						ProgressView(value: Double(progress.current + 1), total: Double(progress.count))
					}
					Text(localized: .appUI.onboarding.check.subtitle)
						.font(.callout)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				group(String.localized(.appUI.onboarding.check.scenarios), icon: "slider.horizontal.3") {
					scenarios
				}
				group(String.localized(.appUI.onboarding.check.choices), icon: "memorychip") {
					choices
				}
			}
			.padding(14)
		}
		.scrollBounceBehavior(.basedOnSize)
	}

	@ViewBuilder
	private var scenarios: some View {
		@SwiftUI.Bindable
		var responses = session.responses

		let migration = session.guide.page.migration
		let retrying = migration?.migration?.canRetry ?? migration?.canRetry ?? false
		Grid(
			alignment: .leading,
			horizontalSpacing: 10,
			verticalSpacing: 8
		) {
			response(String.localized(.appUI.onboarding.check.iCloud), selection: $responses.cloud) {
				ForEach(OnboardingCheckResponses.Cloud.allCases, id: \.self) { option in
					Text(option.title)
				}
			}
			.disabled(session.guide.page.iCloud?.isSyncing == true)
			response(String.localized(.appUI.onboarding.check.migration), selection: $responses.migration) {
				ForEach(OnboardingCheckMigration.Outcome.allCases, id: \.self) { option in
					Text(option.title)
						.disabled(option == .noBrowsers && retrying)
				}
			}
			.disabled(!retrying && (migration.map { $0.phase != .choosing || $0.migration != nil } ?? false))
			.onChange(of: responses.migration) { old, new in
				if old == .noBrowsers || new == .noBrowsers {
					session.store.send(.ui(.refreshBrowsers))
				}
			}
			response(
				String.localized(.appUI.onboarding.check.defaultBrowser),
				selection: $responses.acceptsDefault
			) {
				Text(localized: .appUI.onboarding.check.accepted).tag(true)
				Text(localized: .appUI.onboarding.check.declined).tag(false)
			}
			response(
				String.localized(.appUI.onboarding.check.signIn),
				selection: $responses.memberSucceeds
			) {
				Text(localized: .appUI.onboarding.check.success).tag(true)
				Text(localized: .appUI.onboarding.check.failure).tag(false)
			}
		}
	}

	@ViewBuilder
	private var choices: some View {
		let settings = session.settings
		let state = session.store
		let migration = session.guide.page.migration
		let cloud = session.guide.page.iCloud
		let categories = cloud?.phase == .choosing ? cloud?.selection?.stages : state.categories
		row(String.localized(.appUI.onboarding.check.iCloud), cloudStatus)
		if let categories, !categories.isEmpty {
			Text(categories.map(\.onboardingTitle).formatted(.list(type: .and)))
				.font(.caption)
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .trailing)
		}
		row(
			String.localized(.appUI.onboarding.check.browser),
			OnboardingCheckMigration.browserName(for: migration) ?? state.importedBrowser
		)
		row(String.localized(.appUI.onboarding.check.migration), importStatus)
		Divider()
		let engine = settings.engine ?? (session.guide.completedSteps.contains(.search) ? .google : nil)
		row(String.localized(.appUI.onboarding.check.engine), engine?.title)
		row(String.localized(.appUI.onboarding.check.appearance), theme)
		row(String.localized(.appUI.onboarding.check.linkHandling), route)
		row(
			String.localized(.appUI.onboarding.check.defaultBrowser),
			session.responses.isDefault.map(toggle)
		)
		Divider()
		row(String.localized(.appUI.onboarding.check.member), member)
		let finish = settings.finish ?? (settings.memberNumber.number == nil ? nil : settings.identityCardStyle)
		row(String.localized(.appUI.onboarding.check.card), finish?.displayName)
	}

	private var cloudStatus: String? {
		switch session.guide.page.iCloud?.phase {
		case .failed(nil): return OnboardingCheckResponses.Cloud.offline.title
		case .failed: return String.localized(.appUI.onboarding.check.failure)
		case .choosing: return String.localized(.appUI.onboarding.check.selected)
		case .syncing: return String.localized(.appUI.onboarding.check.syncing)
		case .checking: return String.localized(.appUI.onboarding.check.waiting)
		default: break
		}
		switch session.guide.iCloudResolution {
		case .empty: return OnboardingCheckResponses.Cloud.empty.title
		case .adopted: return OnboardingCheckResponses.Cloud.restored.title
		case .notNow, .continuedWithoutWaiting: return String.localized(.appUI.onboarding.check.skipped)
		case .unavailable: return OnboardingCheckResponses.Cloud.offline.title
		case nil: return nil
		}
	}

	private var importStatus: String? {
		let page = session.guide.page.migration
		if page?.phase == .importing || page?.migration?.phase == .importing {
			return String.localized(.appUI.onboarding.check.importing)
		}
		let report = page?.migration?.report ?? page?.report
		if report?.outcome == .cancelled { return String.localized(.appUI.onboarding.check.skipped) }
		if page?.problem != nil || report.map({ $0.outcome != .completed }) == true {
			return String.localized(.appUI.onboarding.check.failure)
		}
		guard let count = OnboardingCheckMigration.importedCount(for: page) ?? session.store.importedCount
		else { return nil }

		return String.localized(.appUI.onboarding.check.done) + " · " + count.formatted()
	}

	private var theme: String? {
		switch session.settings.theme {
		case .system: String.localized(.appUI.appearance.themeSystem)
		case .light: String.localized(.appUI.appearance.themeLight)
		case .dark: String.localized(.appUI.appearance.themeDark)
		case nil: session.guide.completedSteps.contains(.appearance) ? String.localized(.appUI.appearance.themeSystem) : nil
		}
	}

	private var route: String? {
		guard let route = session.settings.route else {
			return session.responses.isDefault == true ? String.localized(.appUI.onboarding.route.ask) : nil
		}

		if route.scope == .ask { return String.localized(.appUI.onboarding.route.ask) }

		return route.mode == .littleArx
		? String.localized(.appUI.onboarding.route.little)
		: String.localized(.appUI.onboarding.route.current)
	}

	private var member: String? {
		switch session.settings.memberNumber.status {
		case .notClaimed: nil
		case .signingIn: String.localized(.appUI.onboarding.check.waiting)
		case .failed: String.localized(.appUI.onboarding.check.failure)
		case let .claimed(number): "#\(number.index)"
		}
	}

	private func group(
		_ title: String,
		icon: String,
		@ViewBuilder content: () -> some View
	) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Label(title, systemImage: icon)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.secondary)
			VStack(spacing: 8, content: content)
				.frame(maxWidth: .infinity)
				.padding(12)
				.background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
		}
	}

	private func response<Value: Hashable>(
		_ label: String,
		selection: Binding<Value>,
		@ViewBuilder options: () -> some View
	) -> some View {
		GridRow {
			Text(label)
				.font(.callout)
				.accessibilityHidden(true)
			Picker(
				label,
				selection: selection,
				content: options
			)
				.labelsHidden()
				.pickerStyle(.menu)
				.frame(maxWidth: .infinity, alignment: .trailing)
		}
	}

	private func row(
		_ label: String,
		_ value: String?
	) -> some View {
		HStack {
			Text(label)
			Spacer(minLength: 8)
			Text(value ?? String.localized(.appUI.onboarding.check.unset))
				.foregroundStyle(value == nil ? Color.secondary : Color.primary)
				.multilineTextAlignment(.trailing)
				.contentTransition(.opacity)
		}
		.font(.callout)
		.accessibilityElement(children: .combine)
	}

	private func toggle(_ value: Bool) -> String {
		value ? String.localized(.appUI.onboarding.check.on) : String.localized(.appUI.onboarding.check.off)
	}
}

extension OnboardingCheckResponses.Cloud {
	fileprivate var title: String {
		switch self {
		case .empty: String.localized(.appUI.onboarding.check.cloudEmpty)
		case .restored: String.localized(.appUI.onboarding.check.cloudRestored)
		case .failure: String.localized(.appUI.onboarding.check.failure)
		case .offline: String.localized(.appUI.onboarding.check.cloudOffline)
		case .slow: String.localized(.appUI.onboarding.check.cloudSlow)
		}
	}
}

extension OnboardingCheckMigration.Outcome {
	fileprivate var title: String {
		switch self {
		case .success: String.localized(.appUI.onboarding.check.success)
		case .large: String.localized(.appUI.onboarding.check.large)
		case .failure: String.localized(.appUI.onboarding.check.failure)
		case .noBrowsers: String.localized(.appUI.onboarding.check.noBrowsers)
		}
	}
}
