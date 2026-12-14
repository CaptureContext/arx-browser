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
				String.localized(.appUI.darkPages.setting),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.darkPages))
					+ [
						String.localized(.appUI.darkPages.withTheme),
						String.localized(.appUI.darkPages.always),
					],
				in: .appearance,
				destination: .row(.appearance, .darkPages)
			),
			.init(
				String.localized(.appUI.websiteAppearance.setting),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.websiteAppearance))
					+ WebsiteAppearance.allCases.map(\.title),
				in: .appearance,
				destination: .row(.appearance, .websiteAppearance)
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

	/// Dark pages (DEV-1020), while their feature flag is on and the engine has them.
	private var darkPagesSection: some View {
		SettingsSection(
			String.localized(.appUI.darkPages.setting),
			footer: String.localized(.appUI.darkPages.explanation)
		) {
			SettingsRow(String.localized(.appUI.darkPages.setting)) {
				Picker(
					String.localized(.appUI.darkPages.setting),
					selection: Binding(
						get: { store.general.darkPages },
						set: { store.send(.ui(.darkPages($0))) }
					)
				) {
					Text(localized: .appUI.darkPages.off).tag(DarkPagesMode.off)
					Text(localized: .appUI.darkPages.withTheme).tag(DarkPagesMode.withTheme)
					Text(localized: .appUI.darkPages.always).tag(DarkPagesMode.always)
				}
				.pickerStyle(.menu)
				.labelsHidden()
				.fixedSize()
			}
		}
	}

	/// How sites look by default (DEV-1505 round 7), while transparent pages are on: in place of
	/// Dark pages, whose mode it sets. Dark and Dark with the theme need dark pages.
	private var websiteAppearanceSection: some View {
		SettingsSection(
			String.localized(.appUI.websiteAppearance.setting),
			footer: String.localized(.appUI.websiteAppearance.explanation)
		) {
			SettingsRow(String.localized(.appUI.websiteAppearance.setting)) {
				Picker(
					String.localized(.appUI.websiteAppearance.setting),
					selection: Binding(
						get: {
							WebsiteAppearance(
								darkPages: store.darkPagesAvailable ? store.general.darkPages : .off,
								transparentByDefault: store.general.transparentPagesByDefault
							)
						},
						set: { store.send(.ui(.websiteAppearance($0))) }
					)
				) {
					ForEach(WebsiteAppearance.allCases.filter { store.darkPagesAvailable || !$0.darkens }, id: \.self) {
						Text($0.title).tag($0)
					}
				}
				.pickerStyle(.menu)
				.labelsHidden()
				.fixedSize()
			}
		}
	}

	/// Transparent pages (DEV-1505 round 3), while their feature flag is on: the blur behind faint
	/// bars and floating boxes, which costs the GPU and battery.
	private var transparentPagesSection: some View {
		SettingsSection(
			String.localized(.appUI.transparentPages.section),
			footer: String.localized(.appUI.transparentPages.blurExplanation)
		) {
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
			if store.transparentPagesAvailable {
				websiteAppearanceSection
					.settingsAnchor(.websiteAppearance)
			} else if store.darkPagesAvailable {
				darkPagesSection
					.settingsAnchor(.darkPages)
			}
			if store.transparentPagesAvailable {
				transparentPagesSection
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

extension WebsiteAppearance {
	/// Its name in Settings: the site menu's page looks, and Dark with the theme.
	internal var title: String {
		switch self {
		case .light: String.localized(.appUI.pageLook.light)
		case .darkWithTheme: String.localized(.appUI.websiteAppearance.darkWithTheme)
		case .dark: String.localized(.appUI.pageLook.dark)
		case .transparent: String.localized(.appUI.pageLook.transparent)
		}
	}
}
