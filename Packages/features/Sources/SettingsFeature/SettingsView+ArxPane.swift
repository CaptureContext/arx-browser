import AppUI
import AppUpdaterClient
import BrowserCore
import DefaultBrowserClient
import SwiftUI
import _ComposableArchitecture

extension SettingsView {
	internal static var arxSearchIndex: [SettingsSearchEntry] {
		[
			.init(
				String.localized(.appUI.settingsSearch.identityCard),
				in: .arx,
				destination: .row(.arx, .identityCard)
			),
			.init(
				String.localized(.appUI.settings.identity.member.section),
				in: .arx,
				destination: .row(.arx, .memberNumber)
			),
			.init(
				String.localized(.appUI.settings.defaultBrowser),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.defaultBrowser)),
				in: .arx,
				destination: .row(.arx, .defaultBrowser)
			),
			.init(
				SettingsPage.acknowledgments.title,
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.acknowledgments)),
				in: .arx,
				destination: .page(.acknowledgments)
			),
		]
	}

}

/// Settings › Arx, on the Arx group's store, with the row that opens Acknowledgments last.
internal struct SettingsArxPane<AcknowledgmentsRow: View>: View {
	private let store: StoreOf<SettingsArx>

	/// The workspace the card counts.
	private let organization: BrowserOrganization

	private let acknowledgmentsRow: AcknowledgmentsRow

	internal init(
		store: StoreOf<SettingsArx>,
		organization: BrowserOrganization,
		@ViewBuilder acknowledgmentsRow: () -> AcknowledgmentsRow
	) {
		self.store = store
		self.organization = organization
		self.acknowledgmentsRow = acknowledgmentsRow()
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			HStack(alignment: .top, spacing: 16) {
				SettingsGroupCard {
					ArxIdentityCard(
						style: store.general.identityCardStyle,
						stats: identityCardStats,
						member: store.memberNumber.number,
						memberSince: store.cardMemberSince,
						cycle: { store.send(.ui(.cycleIdentityCardStyle)) },
						share: { store.send(.ui(.shareIdentityCard)) }
					)
					.identityCardSharing(
						isPresented: store.isSharingIdentityCard,
						style: store.general.identityCardStyle,
						stats: identityCardStats,
						member: store.memberNumber.number,
						memberSince: store.cardMemberSince,
						onFinish: { store.send(.ui(.identityCardShareFinished)) }
					)
					.padding(.vertical, 14)
				}
				.fixedSize(horizontal: true, vertical: false)
				.settingsAnchor(.identityCard)

				VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
					defaultBrowserSection
					memberNumberSection
				}
			}

			// Its own section, apart from the card: a thank-you, which points to the license
			// credits in About Arx so the two aren't mistaken for each other.
			SettingsSection(footer: String.localized(.appUI.settings.acknowledgments.licensesNote)) {
				acknowledgmentsRow
			}
			#if DEBUG
			if SettingsPage.showsPendingOptions {
				Text(localized: .appUI.settings.reviewNote)
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.padding(.horizontal, 14)
			}
			#endif
		}
	}

	private var identityCardStats: ArxIdentityCard.Stats {
		.init(
			profiles: organization.profiles.count,
			spaces: organization.spaces.count,
			tabs: organization.tabs.count
		)
	}

	/// The member number beside the card (DEV-701): Get your member number, the privacy policy,
	/// then the number. The saved one comes back when the pane first shows.
	private var memberNumberSection: some View {
		MemberNumberSection(
			status: store.memberNumber.status,
			providers: store.memberNumber.providers,
			claim: { store.send(.memberNumber(.ui(.claim($0)))) }
		)
		.settingsAnchor(.memberNumber)
		.task { store.send(.memberNumber(.ui(.appeared))) }
	}

	/// Whether Arx opens links from other apps, with Make Default when it doesn't.
	private var defaultBrowserSection: some View {
		SettingsSection(footer: String.localized(.appUI.settings.defaultDescription)) {
			SettingsRow(String.localized(.appUI.settings.defaultBrowser), detail: defaultBrowserStatusText) {
				if store.isRequestingDefaultBrowser {
					ProgressView()
						.controlSize(.small)
						.accessibilityLabel(Text(localized: .appUI.settings.makeDefaultBrowser))
				}
				if store.defaultBrowser == .isDefault {
					Image(systemName: "checkmark.circle.fill")
						.foregroundStyle(.green)
						.accessibilityHidden(true)
				} else {
					Button(String.localized(.appUI.settings.makeDefaultBrowser)) {
						store.send(.ui(.makeDefaultBrowser))
					}
					.disabled(!canMakeDefaultBrowser)
				}
			}
			.settingsAnchor(.defaultBrowser)
		}
		.task { store.send(.ui(.checkDefaultBrowser)) }
	}

	private var canMakeDefaultBrowser: Bool {
		guard
			case .otherBrowser = store.defaultBrowser,
			!store.isRequestingDefaultBrowser
		else { return false }

		return true
	}

	private var defaultBrowserStatusText: String? {
		if store.defaultBrowserOutcome == .declined, store.defaultBrowser != .isDefault {
			return String.localized(.appUI.settings.defaultBrowserDeclined)
		}

		switch store.defaultBrowser {
		case .isDefault:
			return String.localized(.appUI.settings.defaultBrowserIsArx)

		case let .otherBrowser(name?):
			return String.localized(.appUI.settings.defaultBrowserCurrent(name))

		case .otherBrowser(nil):
			return String.localized(.appUI.settings.defaultBrowserUnknown)

		case .unavailable:
			return String.localized(.appUI.settings.defaultBrowserUnavailable)

		case nil:
			return nil
		}
	}
}
