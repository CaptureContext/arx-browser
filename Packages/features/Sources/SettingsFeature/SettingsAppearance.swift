import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// Settings › Appearance & Sound (DEV-734): the theme, Website appearance (DEV-1020, DEV-1562), the app-wide window
/// background, the sidebar's side (DEV-913), sound feedback (DEV-1256) and the app icon.
@Reducer
public struct SettingsAppearance {
	@ObservableState
	public struct State: Equatable {
		/// DEV-1020: the `ARX_DARK_PAGES` feature flag is on and the engine can darken pages.
		public var darkPagesAvailable: Bool

		/// DEV-1562: the engine can also ask a page for its light theme and lighten one that has
		/// none, so Website appearance offers the Light looks.
		public var lightPagesAvailable: Bool

		/// DEV-1505: `ARX_TRANSPARENT_PAGES` is on, so Website appearance offers the transparent
		/// looks, and Appearance the blur behind faint page elements.
		public var transparentPagesAvailable: Bool

		/// The `ARX_MATCH_SITE_BACKGROUND` feature flag is on (DEV-1101). Without it Appearance shows
		/// no Match site, here or in a profile's settings (DEV-1170).
		public var matchSiteAvailable: Bool

		/// The app-wide chrome tint and grain that profiles and spaces build on. A shared key:
		/// AppFeature saves its edits.
		@Shared
		public var chromeAppearance: ChromeAppearance

		/// The theme, dark pages, the sidebar's side, sounds and the app icon.
		@Shared
		public var general: GeneralPreferences

		/// What see-through windows draw behind their color, for light and for dark (25 Nov 2026).
		@Shared
		public var windowMaterials: WindowMaterials

		public init(
			darkPagesAvailable: Bool = false,
			lightPagesAvailable: Bool = false,
			transparentPagesAvailable: Bool = FeatureFlag.transparentPages.isOn(),
			matchSiteAvailable: Bool = false
		) {
			self.darkPagesAvailable = darkPagesAvailable
			self.lightPagesAvailable = lightPagesAvailable
			self.transparentPagesAvailable = transparentPagesAvailable
			self.matchSiteAvailable = matchSiteAvailable
			self._chromeAppearance = Shared(.chromeAppearance)
			self._general = Shared(.general)
			self._windowMaterials = Shared(.windowMaterials)
		}

		/// What this Arx can do for a page look (DEV-1562).
		public var pageLooks: PageLookAvailability {
			.init(
				darkPages: darkPagesAvailable,
				lightPages: darkPagesAvailable && lightPagesAvailable,
				transparentPages: transparentPagesAvailable
			)
		}

		/// Website appearance as it was chosen (DEV-1562). A look this Arx can't show now stays
		/// chosen: the row shows, and sites get, its ``SitePageLook/available(_:)``.
		public var pageLook: SitePageLook {
			general.pageLook.chosen
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			case soundsEnabled(Bool)

			/// Light, dark, or the system's appearance for every Arx window.
			case appTheme(AppTheme)

			/// DEV-1562: Website appearance, the look of every site whose site menu chooses none.
			/// A look this Arx can't show is ignored.
			case pageLook(SitePageLook)

			/// DEV-1505 round 3.
			case transparentPageBlur(Bool)

			/// DEV-1505 round 7, DEV-1562: Transparent websites, whether sites are transparent
			/// unless their site menu's Transparency says otherwise.
			case transparentWebsites(Bool)
			case appIcon(AppIconStyle)

			/// Settings › Appearance › Sidebar (DEV-913).
			case sidebarPosition(SidebarPosition)

			/// Settings › Appearance › Sidebar › Space transition (DEV-1433).
			case spaceTransition(SpaceTransitionStyle)
			case grainEnabled(Bool)
			case grainIntensity(Double)
			case grainSize(Double)

			/// The app-wide tint and film grain, committed once an edit ends.
			case chromeAppearance(ChromeAppearance)
			case resetAppearance

			/// Light's or dark's window material.
			case windowMaterial(WindowMaterial, isDark: Bool)
			case resetWindowMaterial(isDark: Bool)

			/// How strongly a matched site's color lies over the window material.
			case siteColorOpacity(Double)
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.soundsEnabled) { state, isEnabled in
			state.$general.withLock { $0.soundsEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.pageLook) { state, look in
			guard look.isOffered(state.pageLooks), look != state.pageLook else { return .none }

			state.$general.withLock { $0.pageLook.choose(look) }
			return .none
		}

		Pullback(\.ui.transparentPageBlur) { state, isOn in
			guard state.transparentPagesAvailable else { return .none }

			state.$general.withLock { $0.transparentPageBlur = isOn }
			return .none
		}

		Pullback(\.ui.transparentWebsites) { state, isOn in
			guard state.transparentPagesAvailable else { return .none }

			state.$general.withLock { $0.transparentPagesByDefault = isOn }
			return .none
		}

		Pullback(\.ui.appTheme) { state, theme in
			state.$general.withLock { $0.appTheme = theme }
			return .none
		}

		Pullback(\.ui.appIcon) { state, icon in
			state.$general.withLock { $0.appIcon = icon }
			return .none
		}

		Pullback(\.ui.sidebarPosition) { state, position in
			state.$general.withLock { $0.sidebarPosition = position }
			return .none
		}

		Pullback(\.ui.spaceTransition) { state, style in
			state.$general.withLock { $0.spaceTransition = style }
			return .none
		}

		// The app-wide appearance is a shared key: AppFeature saves its edits.
		Pullback(\.ui.grainEnabled) { state, value in
			state.$chromeAppearance.withLock { $0.grain.isEnabled = value }
			return .none
		}

		Pullback(\.ui.grainIntensity) { state, value in
			guard value.isFinite else { return .none }
			state.$chromeAppearance.withLock { $0.grain.intensity = min(max(value, 0), 1) }
			return .none
		}

		Pullback(\.ui.grainSize) { state, value in
			guard value.isFinite else { return .none }
			state.$chromeAppearance.withLock { $0.grain.size = min(max(value, 1), 3) }
			return .none
		}

		Pullback(\.ui.chromeAppearance) { state, chosen in

			// Clamps and rejects values that aren't numbers, as an override would be.
			var appearance = AppearanceOverride(chosen).applied(to: state.chromeAppearance)

			// Automatic is no accent at all at this level, so the current one isn't kept for it (DEV-1117).
			appearance.accent = chosen.accent?.normalized

			// Nor is one color the current gradient kept: the theme panel's last dot removed is none
			// (DEV-1286).
			appearance.gradient = chosen.gradient?.normalized.flatMap { $0.stops.isEmpty ? nil : $0 }
			guard appearance != state.chromeAppearance else { return .none }

			state.$chromeAppearance.withLock { $0 = appearance }
			return .none
		}

		Pullback(\.ui.windowMaterial) { state, value in
			let (material, isDark) = value
			let normalized = material.normalized(isDark: isDark)
			guard state.windowMaterials[isDark: isDark] != normalized else { return .none }

			state.$windowMaterials.withLock { $0[isDark: isDark] = normalized }
			return .none
		}

		Pullback(\.ui.resetWindowMaterial) { state, isDark in
			state.$windowMaterials.withLock { $0[isDark: isDark] = .default(isDark: isDark) }
			return .none
		}

		Pullback(\.ui.siteColorOpacity) { state, value in
			guard value.isFinite else { return .none }

			let clamped = min(max(value, 0), 1)
			guard state.windowMaterials.siteColorOpacity != clamped else { return .none }

			state.$windowMaterials.withLock { $0.siteColorOpacity = clamped }
			return .none
		}

		Pullback(\.ui.resetAppearance) { state in
			state.$chromeAppearance.withLock { $0 = BrowserPreferences().chromeAppearance }
			return .none
		}
	}
}
