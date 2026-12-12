import AppUI
import BrowserCore
import MigrationAssistant
import SwiftUI
import _ComposableArchitecture

/// Only counts survive the import step. The final review never retains source URLs,
/// cookies, credentials, or the migration plan.
internal struct OnboardingReceipt: Equatable, Sendable {
	internal let browser: String
	internal let rows: [Row]

	internal struct Row: Equatable, Sendable {
		internal let category: MigrationCategory
		internal let count: Int

		internal init(
			category: MigrationCategory,
			count: Int
		) {
			self.category = category
			self.count = count
		}
	}

	internal init?(_ page: OnboardingImport.State) {
		guard
			let report = page.report, let plan = page.plan,
			report.planID == plan.id,
			let source = page.sources.first(where: { $0.id == plan.sourceID }),
			report.importedCount > 0
		else { return nil }

		self.browser = source.name
		self.rows = report.categories.compactMap { result in
			guard !result.imported.isEmpty else { return nil }
			return .init(category: result.category, count: result.imported.count)
		}
	}

	internal var title: String {
		let count = rows.reduce(0) { $0 + $1.count }
		return String.localized(.appUI.onboarding.ready.imported(
			browser, String.localized(.appUI.onboarding.makeItYours.selectedCount(count))
		))
	}
}

extension OnboardingView {
	internal var readyPage: some View {
		let receipt: OnboardingReceipt? = store.receipt
		let workspace: BrowserOrganization = organization()
		let message = receipt?.title
		?? (store.iCloudResolution?.adoptedWorkspace == true
		? String.localized(.appUI.onboarding.iCloud.adopted)
		: String.localized(.appUI.onboarding.ready.detail))
		return OnboardingReadyPage(message: message) {
			OnboardingCompletionActions(
				receipt: receipt,
				workspace: workspace,
				engine: selectedEngine,
				theme: preferences.appTheme,
				route: selectedRoute,
				number: preferences.memberNumber.number,
				synced: store.iCloudResolution?.finishesStep == true,
				madeDefault: store.completedSteps.contains(.defaultBrowser),
				rename: preferences.renameSpace
			)
		}
	}
}

private struct OnboardingCompletionActions: View {
	internal let receipt: OnboardingReceipt?
	internal let workspace: BrowserOrganization
	internal let engine: SearchEngine
	internal let theme: AppTheme
	internal let route: OnboardingRoute?
	internal let number: MemberNumber?
	internal let synced: Bool
	internal let madeDefault: Bool
	internal let rename: (Space, String) -> Void

	@SwiftUI.State
	private var review: Bool = false

	@SwiftUI.State
	private var details: Bool = false

	@SwiftUI.State
	private var edit: Bool = false

	internal var body: some View {
		if let receipt {
			Button(String.localized(.appUI.onboarding.ready.review)) { review = true }
				.popover(isPresented: $review) {
					VStack(alignment: .leading, spacing: 13) {
						Text(receipt.title).font(.headline)
						Divider()
						ForEach(receipt.rows, id: \.category) { row in
							LabeledContent(
								OnboardingImportSummary.Category(row.category).title,
								value: row.count.formatted()
							)
						}
					}
					.frame(width: 290)
					.padding(20)
				}
				.onChange(of: review) { _, open in feedback(open) }
		}

		if !workspace.spaces.isEmpty {
			Button(String.localized(.appUI.onboarding.ready.editSpaces)) { edit = true }
				.sheet(isPresented: $edit) {
					OnboardingSpaceNames(workspace: workspace, rename: rename)
				}
				.onChange(of: edit) { _, open in feedback(open) }
		}

		Button(String.localized(.appUI.onboarding.ready.details)) { details = true }
			.popover(isPresented: $details) {
				VStack(alignment: .leading, spacing: 13) {
					Text(localized: .appUI.onboarding.ready.details).font(.headline)
					if madeDefault { Label(String.localized(.appUI.onboarding.defaultBrowser.isDefault), systemImage: "globe") }
					if synced { Label(String.localized(.appUI.onboarding.iCloud.synced), systemImage: "icloud") }
					if let receipt { Label(receipt.title, systemImage: "tray.and.arrow.down") }
					Label(engine.title, systemImage: "magnifyingglass")
					Label(themeName, systemImage: "circle.lefthalf.filled")
					if let route { Label(route.title, systemImage: route.icon) }
					if let number { Label(number.claimedText, systemImage: "person.crop.rectangle") }
				}
				.frame(width: 250, alignment: .leading)
				.padding(20)
			}
			.onChange(of: details) { _, open in feedback(open) }
	}

	private var themeName: String {
		switch theme {
		case .system: String.localized(.appUI.appearance.themeSystem)
		case .light: String.localized(.appUI.appearance.themeLight)
		case .dark: String.localized(.appUI.appearance.themeDark)
		}
	}

	private func feedback(_ open: Bool) {
		OnboardingSounds.shared.play(open ? .pop : .skip)
	}
}

private struct OnboardingSpaceNames: View {
	internal let workspace: BrowserOrganization
	internal let rename: (Space, String) -> Void

	@Environment(\.dismiss)
	private var dismiss

	@SwiftUI.State
	private var names: [Space.ID: String] = [:]

	internal var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			Text(localized: .appUI.onboarding.ready.editSpaces).font(.title2.weight(.semibold))
			ScrollView {
				VStack(spacing: 12) {
					ForEach(workspace.spaces) { space in
						LabeledContent(workspace.profiles[id: space.profileID]?.name ?? space.name) {
							TextField(space.name, text: Binding(
								get: { names[space.id] ?? space.name },
								set: { names[space.id] = $0 }
							))
							.frame(maxWidth: 250)
						}
					}
				}
				.padding(5)
			}
			.scrollBounceBehavior(.basedOnSize)
			.frame(height: min(CGFloat(workspace.spaces.count) * 40 + 10, 300))
			HStack {
				Spacer()
				Button(String.localized(.appUI.common.cancel)) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button(String.localized(.appUI.common.done)) {
					for space in workspace.spaces {
						if let name = names[space.id]?.trimmingCharacters(in: .whitespacesAndNewlines), name != space.name {
							rename(space, name)
						}
					}
					dismiss()
				}
				.disabled(names.values.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
				.keyboardShortcut(.defaultAction)
			}
		}
		.frame(width: 430)
		.padding(25)
	}
}
