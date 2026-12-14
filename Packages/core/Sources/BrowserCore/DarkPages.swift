import Foundation

/// When dark pages darken sites that have no dark look of their own (DEV-1020). Blink darkens
/// the page; a site whose `color-scheme` includes dark uses its own dark theme instead. A site
/// with only `prefers-color-scheme` rules gets its theme, with Blink's darkening over it
/// (DEV-1077).
public enum DarkPagesMode: String, CaseIterable, Codable, Sendable {
	case off

	/// While Arx's windows are dark: its theme, or the system's when it follows the system.
	case withTheme
	case always

	/// Whether pages are darkened while Arx's windows are dark or light.
	public func isActive(appearanceIsDark: Bool) -> Bool {
		switch self {
		case .off: false
		case .withTheme: appearanceIsDark
		case .always: true
		}
	}
}

/// What the engine darkens (DEV-1020): whether dark pages are on, and each profile's sites they
/// stay off on. Since round 3 of transparent pages (DEV-1505, the site menu's Page look) also the
/// sites kept dark whatever the mode, and the sites transparent pages keep opaque. Private
/// profiles take their parent's sites. An off site wins over an on one.
public struct DarkPagesConfiguration: Equatable, Sendable {
	public var isActive: Bool
	public var offSites: [Profile.ID: [String]]
	public var onSites: [Profile.ID: [String]]

	/// The sites whose page look is Dark or Light: transparent pages show them opaque.
	public var opaqueSites: [Profile.ID: [String]]

	/// Whether transparent pages show every other site transparent (DEV-1505 round 7): Settings'
	/// Website appearance is Transparent. Off, they show only ``transparentSites`` transparent.
	public var transparentByDefault: Bool

	/// The sites whose page look is Transparent, which are while ``transparentByDefault`` is off.
	public var transparentSites: [Profile.ID: [String]]

	public init(
		isActive: Bool,
		offSites: [Profile.ID: [String]] = [:],
		onSites: [Profile.ID: [String]] = [:],
		opaqueSites: [Profile.ID: [String]] = [:],
		transparentByDefault: Bool = true,
		transparentSites: [Profile.ID: [String]] = [:]
	) {
		self.isActive = isActive
		self.offSites = offSites
		self.onSites = onSites
		self.opaqueSites = opaqueSites
		self.transparentByDefault = transparentByDefault
		self.transparentSites = transparentSites
	}

	/// Off, as it is while the feature flag is off or the engine can't darken pages.
	public static let off: Self = .init(isActive: false)

	/// The configuration for `mode`, Arx's windows' appearance and the organization's profiles,
	/// with each profile's page looks (DEV-1505 round 3):
	///
	/// - Light: the profile's dark pages off sites, never darkened and kept opaque;
	/// - Dark (`darkSites`): darkened whatever the mode, kept opaque;
	/// - Transparent (`transparentSites`): darkened while Arx's windows are dark and never while
	///   they're light, so text reads on the glass;
	/// - Automatic: everything else, as the mode says.
	///
	/// A Light site is Light whatever else lists it, as the Dark Page command and other Macs set
	/// it. The off sites come whether or not the mode darkens anything now. With
	/// `transparentByDefault` off (Website appearance isn't Transparent, round 7), only the
	/// Transparent sites are.
	public init(
		mode: DarkPagesMode,
		appearanceIsDark: Bool,
		profiles: some Sequence<Profile>,
		darkSites: [Profile.ID: [String]] = [:],
		transparentSites: [Profile.ID: [String]] = [:],
		transparentByDefault: Bool = true
	) {
		var offSites: [Profile.ID: [String]] = [:]
		var onSites: [Profile.ID: [String]] = [:]
		var opaqueSites: [Profile.ID: [String]] = [:]
		var transparentOnes: [Profile.ID: [String]] = [:]
		var seen: Set<Profile.ID> = []
		for profile in profiles where seen.insert(profile.id).inserted {
			let light = profile.darkPagesOffSites ?? []
			let isLight = { (site: String) in light.contains { $0 == site || site.hasSuffix("." + $0) } }
			let dark = (darkSites[profile.id] ?? []).filter { !isLight($0) }
			let transparent = (transparentSites[profile.id] ?? []).filter { !isLight($0) }
			let off = light + (appearanceIsDark ? [] : transparent)
			let on = dark + (appearanceIsDark ? transparent : [])
			if !off.isEmpty { offSites[profile.id] = off }
			if !on.isEmpty { onSites[profile.id] = on }
			if !(light + dark).isEmpty { opaqueSites[profile.id] = light + dark }
			if !transparentByDefault, !transparent.isEmpty { transparentOnes[profile.id] = transparent }
		}
		self.init(
			isActive: mode.isActive(appearanceIsDark: appearanceIsDark),
			offSites: offSites,
			onSites: onSites,
			opaqueSites: opaqueSites,
			transparentByDefault: transparentByDefault,
			transparentSites: transparentOnes
		)
	}

	/// The sites `profile`'s pages stay light on.
	public func offSites(for profile: Profile.ID) -> [String] {
		offSites[profile] ?? []
	}

	/// The sites `profile`'s pages show opaque while transparent pages are on.
	public func opaqueSites(for profile: Profile.ID) -> [String] {
		opaqueSites[profile] ?? []
	}

	/// The sites `profile`'s pages show transparent while other sites are opaque (round 7).
	public func transparentSites(for profile: Profile.ID) -> [String] {
		transparentSites[profile] ?? []
	}

	/// The sites `profile`'s pages are dark on whatever the mode.
	public func onSites(for profile: Profile.ID) -> [String] {
		onSites[profile] ?? []
	}

	/// Whether any page of `profile` can be dark.
	public func darkensAny(in profile: Profile.ID) -> Bool {
		isActive || !onSites(for: profile).isEmpty
	}

	/// Whether a page at `url` in `profile` is darkened: an http(s) site that isn't turned off,
	/// while dark pages are on or the site is kept dark.
	public func darkens(
		_ url: URL,
		in profile: Profile.ID
	) -> Bool {
		guard KeptLoadedSite.site(of: url) != nil else { return false }
		if offSites(for: profile).contains(where: { KeptLoadedSite.matches(url, site: $0) }) { return false }
		if onSites(for: profile).contains(where: { KeptLoadedSite.matches(url, site: $0) }) { return true }

		return isActive
	}
}

/// The `ARX_DARK_PAGES` feature flag (DEV-1020), read through `FeatureFlag`: on by default
/// (DEV-1143), and `0`, `false`, `no` or `off` turns it off.
public enum DarkPagesFeatureFlag {
	public static let name: String = FeatureFlag.darkPages.name

	public static func isEnabled(
		environment: [String: String] = ProcessInfo.processInfo.environment,
		defaults: UserDefaults = .standard
	) -> Bool {
		FeatureFlag.darkPages.isOn(environment: environment, defaults: defaults)
	}
}

/// A site's page look (DEV-1505 round 3; Max, 14 Dec 2026: "we could support dark page, light
/// page, transparent background, and dynamic"), chosen in the site menu. No look is Automatic:
/// the site follows Settings' Dark pages and transparent pages.
public enum SitePageLook: String, CaseIterable, Codable, Sendable {
	/// Darkened whatever Arx's appearance and Dark pages' mode, with its backgrounds opaque.
	case dark

	/// As the site draws itself, never darkened, its backgrounds opaque: dark pages' off site.
	case light

	/// Transparent backgrounds, dark while Arx's windows are dark and as the site draws itself
	/// while they're light, so its text reads on the window behind.
	case transparent
}

/// How sites look by default while transparent pages are on (DEV-1505 round 7; Max, 15 Dec 2026:
/// "Flag enabled - there is a setting in Appearance that changes default appearance for
/// websites"). Settings › Appearance & Sound shows it in place of Dark pages, so the two don't
/// overlap: it's Dark pages' mode and ``BrowserPreferences/transparentPagesByDefault`` together.
/// A site's page look in the site menu overrides it. The looks are the site menu's.
public enum WebsiteAppearance: String, CaseIterable, Sendable {
	/// As sites draw themselves, opaque: Dark pages off.
	case light

	/// Opaque, darkened while Arx's windows are dark: Dark pages with the theme.
	case darkWithTheme

	/// Opaque, always darkened: Dark pages always.
	case dark

	/// Transparent backgrounds, darkened while Arx's windows are dark.
	case transparent

	/// The appearance Settings shows for a mode and whether sites are transparent by default.
	public init(
		darkPages: DarkPagesMode,
		transparentByDefault: Bool
	) {
		if transparentByDefault {
			self = .transparent
			return
		}
		switch darkPages {
		case .off: self = .light
		case .withTheme: self = .darkWithTheme
		case .always: self = .dark
		}
	}

	/// The Dark pages mode it sets. Transparent darkens while Arx's windows are dark, as a site
	/// whose page look is Transparent does.
	public var darkPages: DarkPagesMode {
		switch self {
		case .light: .off
		case .darkWithTheme, .transparent: .withTheme
		case .dark: .always
		}
	}

	/// Whether sites are transparent by default.
	public var isTransparent: Bool { self == .transparent }

	/// Whether it darkens sites, which needs dark pages.
	public var darkens: Bool { darkPages != .off }
}
