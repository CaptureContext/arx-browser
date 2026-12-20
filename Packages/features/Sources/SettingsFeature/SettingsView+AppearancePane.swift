import AppUI
import AppUpdaterClient
import BrowserCore
import DefaultBrowserClient
import SwiftUI
import _ComposableArchitecture

extension SettingsView {
	internal static var appearanceSearchIndex: [SettingsSearchEntry] {
		[
			.init(
				String.localized(.appUI.appearance.theme),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.theme)),
				in: .appearance,
				destination: .row(.appearance, .theme)
			),
			.init(
				String.localized(.appUI.websiteAppearance.setting),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.websiteAppearance))
					+ SitePageLook.allCases.map(\.title),
				in: .appearance,
				destination: .row(.appearance, .websiteAppearance)
			),
			.init(
				String.localized(.appUI.transparentPages.byDefault),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.transparentWebsites)),
				in: .appearance,
				trail: [String.localized(.appUI.transparentPages.section)],
				destination: .row(.appearance, .transparentWebsites)
			),
			.init(
				String.localized(.appUI.transparentPages.blur),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.transparentPageBlur)),
				in: .appearance,
				trail: [String.localized(.appUI.transparentPages.section)],
				destination: .row(.appearance, .transparentPageBlur)
			),
			.init(
				String.localized(.appUI.appearance.windowBackground),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.windowBackground)),
				in: .appearance,
				destination: .row(.appearance, .windowBackground)
			),
			.init(
				String.localized(.appUI.appearance.windowMaterial),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.windowMaterial)),
				in: .appearance,
				destination: .row(.appearance, .windowMaterial)
			),
			.init(
				String.localized(.appUI.appearance.matchSite),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.matchSite)),
				in: .appearance,
				trail: [String.localized(.appUI.appearance.windowBackground)],
				destination: .row(.appearance, .matchSite)
			),
			.init(
				String.localized(.appUI.settings.sidebarPosition),
				keywords: [
					String.localized(.appUI.settings.section.sidebar),
					String.localized(.appUI.settings.sidebarLeft),
					String.localized(.appUI.settings.sidebarRight),
				],
				in: .appearance,
				trail: [String.localized(.appUI.settings.section.sidebar)],
				destination: .row(.appearance, .sidebarPosition)
			),
			.init(
				String.localized(.appUI.settings.spaceTransition),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.spaceTransition))
					+ SpaceTransitionStyle.allCases.map(\.title),
				in: .appearance,
				trail: [String.localized(.appUI.settings.section.sidebar)],
				destination: .row(.appearance, .spaceTransition)
			),
			.init(
				String.localized(.appUI.settings.section.sound),
				keywords: [String.localized(.appUI.settings.sound)],
				in: .appearance,
				destination: .row(.appearance, .sound)
			),
			.init(
				String.localized(.appUI.settings.icon),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.appIcon)),
				in: .appearance,
				destination: .row(.appearance, .appIcon)
			),
		]
	}

}

/// Settings › Appearance & Sound, on the Appearance group's store.
internal struct SettingsAppearancePane: View {
	internal let store: StoreOf<SettingsAppearance>

	/// Website appearance (DEV-1562): the look every site has unless its site menu chooses another,
	/// while dark pages are on. It lists the looks this Arx can show; a chosen look it can't
	/// shows as the one sites get.
	private var websiteAppearanceSection: some View {
		SettingsSection(
			String.localized(.appUI.websiteAppearance.setting),
			footer: websiteAppearanceExplanation
		) {
			SettingsRow(String.localized(.appUI.websiteAppearance.setting)) {
				Picker(
					String.localized(.appUI.websiteAppearance.setting),
					selection: Binding(
						get: { store.pageLook.available(store.pageLooks) },
						set: { store.send(.ui(.pageLook($0))) }
					)
				) {
					ForEach(SitePageLook.offered(store.pageLooks), id: \.self) {
						Text($0.title).tag($0)
					}
				}
				.pickerStyle(.menu)
				.labelsHidden()
				.fixedSize()
			}
		}
	}

	/// The footer names only the looks the picker lists.
	private var websiteAppearanceExplanation: String {
		store.pageLooks.lightPages
			? String.localized(.appUI.websiteAppearance.explanationDarkLight)
			: String.localized(.appUI.websiteAppearance.explanationDark)
	}

	/// Transparent pages (DEV-1505, DEV-1562), while their feature flag is on: whether sites are
	/// transparent unless their site menu's Transparency says otherwise, whatever their look.
	private var transparentWebsitesSection: some View {
		SettingsSection(
			String.localized(.appUI.transparentPages.section),
			footer: String.localized(.appUI.transparentPages.byDefaultExplanation)
		) {
			SettingsToggle(
				String.localized(.appUI.transparentPages.byDefault),
				isOn: Binding(
					get: { store.general.transparentPagesByDefault },
					set: { store.send(.ui(.transparentWebsites($0))) }
				)
			)
		}
	}

	/// DEV-1505 round 3: the blur behind transparent pages' faint bars and floating boxes, which
	/// costs the GPU and battery.
	private var transparentPageBlurSection: some View {
		SettingsSection(footer: String.localized(.appUI.transparentPages.blurExplanation)) {
			SettingsToggle(
				String.localized(.appUI.transparentPages.blur),
				isOn: Binding(
					get: { store.general.transparentPageBlur },
					set: { store.send(.ui(.transparentPageBlur($0))) }
				)
			)
		}
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			AppThemePicker(
				selection: store.general.appTheme,
				chromeAppearance: store.chromeAppearance,
				select: { store.send(.ui(.appTheme($0))) }
			)
			.settingsAnchor(.theme)
			if store.darkPagesAvailable {
				websiteAppearanceSection
					.settingsAnchor(.websiteAppearance)
			}
			if store.transparentPagesAvailable {
				transparentWebsitesSection
					.settingsAnchor(.transparentWebsites)
				transparentPageBlurSection
					.settingsAnchor(.transparentPageBlur)
			}
			AppearanceSettingsSection(store: store)
				.settingsAnchor(.windowBackground)
			if TranslucentChrome.isEnabledForThisLaunch {
				WindowMaterialSettingsSection(store: store)
					.settingsAnchor(.windowMaterial)
			}
			SettingsSection(
				String.localized(.appUI.settings.section.sidebar),
				footer: String.localized(.appUI.settings.spaceTransitionExplanation)
			) {
				SettingsRow(String.localized(.appUI.settings.sidebarPosition)) {
					Picker(
						String.localized(.appUI.settings.sidebarPosition),
						selection: Binding(
							get: { store.general.sidebarPosition },
							set: { store.send(.ui(.sidebarPosition($0))) }
						)
					) {
						Text(localized: .appUI.settings.sidebarLeft).tag(SidebarPosition.left)
						Text(localized: .appUI.settings.sidebarRight).tag(SidebarPosition.right)
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.fixedSize()
				}
				.settingsAnchor(.sidebarPosition)
				SettingsRow(String.localized(.appUI.settings.spaceTransition)) {
					Picker(
						String.localized(.appUI.settings.spaceTransition),
						selection: Binding(
							get: { store.general.spaceTransition },
							set: { store.send(.ui(.spaceTransition($0))) }
						)
					) {
						ForEach(SpaceTransitionStyle.allCases, id: \.self) { style in
							Text(style.title).tag(style)
						}
					}
					.pickerStyle(.menu)
					.labelsHidden()
					.fixedSize()
				}
				.settingsAnchor(.spaceTransition)
			}
			SettingsSection(
				String.localized(.appUI.settings.section.sound),
				footer: String.localized(.appUI.settings.soundsExplanation)
			) {
				SettingsToggle(
					String.localized(.appUI.settings.sound),
					isOn: Binding(
						get: { store.general.soundsEnabled },
						set: { store.send(.ui(.soundsEnabled($0))) }
					)
				)
			}
			.settingsAnchor(.sound)
			ApplicationIconSection(
				selection: store.general.appIcon,
				select: { store.send(.ui(.appIcon($0))) }
			)
				.settingsAnchor(.appIcon)
		}
	}
}
