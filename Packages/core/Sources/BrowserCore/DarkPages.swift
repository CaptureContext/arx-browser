import Foundation

/// Dark pages' mode as Arx 0.5.0 has it (DEV-1020): when sites without a dark look of their own
/// are darkened. Since DEV-1562 Settings chooses a ``SitePageLook`` instead, and this is what
/// that look is to a Mac still on 0.5.0, which reads and writes only this
/// (``PageLookPreference``).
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

/// How a page is toned once its look is settled for Arx's appearance (DEV-1562).
public enum PageTone: String, Sendable {
	/// As the site draws itself, in whichever of its themes Arx's appearance asks for.
	case original

	/// The site's dark theme where it has one. A site that already draws dark is left alone, and
	/// any other is darkened.
	case dark

	/// The site's light theme where it has one. A site that already draws light is left alone, and
	/// any other is lightened.
	case light
}

/// How a site is toned (DEV-1562; Max, 19 Dec 2026: "Default, Original, Dark, Light, System").
/// The site menu's Page look chooses one for a site, where no look is Default: the site follows
/// Settings › Appearance & Sound › Website appearance, which chooses one of the same looks for
/// every other site.
///
/// Whether the window shows through a site's backgrounds is a setting of its own,
/// ``SitePageTransparency`` (Max, 19 Dec: "original/dark/light/system is a separate setting from
/// transparent mode semantically"), so every look can be transparent or opaque.
///
/// Until DEV-1562 the looks were Dark, Light and Transparent, and Light meant what Original
/// means now: the site as it draws itself. That look was never stored under its name (a site
/// had it by being one of its profile's dark pages off sites, which is still how Original is
/// kept), so `light` is free to mean the mirror of Dark.
public enum SitePageLook: String, CaseIterable, Codable, Sendable {
	/// As the site draws itself, never darkened or lightened.
	case original

	/// Dark whatever Arx's appearance (``PageTone/dark``).
	case dark

	/// Light whatever Arx's appearance (``PageTone/light``).
	case light

	/// Dark while Arx's windows are dark and Light while they are light, following the theme as
	/// it changes: Arx's own theme, which is macOS's while Settings' theme is System.
	case system

	/// The tone it gives a page while Arx's windows are dark or light.
	public func tone(appearanceIsDark: Bool) -> PageTone {
		switch self {
		case .original: .original
		case .dark: .dark
		case .light: .light
		case .system: appearanceIsDark ? .dark : .light
		}
	}

	/// The tone this Arx gives a page for the look. Without dark pages every look is Original.
	/// Light is Original on an engine that can't ask for a light theme or lighten, which is also
	/// what System was in light windows before DEV-1562.
	public func tone(
		appearanceIsDark: Bool,
		availability: PageLookAvailability
	) -> PageTone {
		guard availability.darkPages else { return .original }

		let tone = tone(appearanceIsDark: appearanceIsDark)
		return tone == .light && !availability.lightPages ? .original : tone
	}

	/// Whether the look can be chosen with what this Arx can do.
	public func isOffered(_ availability: PageLookAvailability) -> Bool {
		switch self {
		case .original: true
		case .dark, .system: availability.darkPages
		case .light: availability.darkPages && availability.lightPages
		}
	}

	/// The looks that can be chosen, in the order the menus list them.
	public static func offered(_ availability: PageLookAvailability) -> [Self] {
		allCases.filter { $0.isOffered(availability) }
	}

	/// The look a site gets while this one can't be shown: Original. The choice itself is kept,
	/// so it comes back with what it needs.
	public func available(_ availability: PageLookAvailability) -> Self {
		isOffered(availability) ? self : .original
	}

	/// What the look is to Arx 0.5.0, which has only Dark pages' mode: Off for the looks that
	/// never darken, With the theme for System, Always for Dark.
	public var darkPagesMode: DarkPagesMode {
		switch self {
		case .original, .light: .off
		case .system: .withTheme
		case .dark: .always
		}
	}

	/// The look an older choice was, from Dark pages' mode.
	public init(darkPages: DarkPagesMode) {
		switch darkPages {
		case .off: self = .original
		case .withTheme: self = .system
		case .always: self = .dark
		}
	}
}

/// Whether the window shows through a site's backgrounds (DEV-1505, DEV-1562), while transparent
/// pages are on. The site menu's Transparency chooses one for a site, where none is Default:
/// the site follows Settings' Transparency. It is independent of the site's ``SitePageLook``.
/// A choice is kept while transparent pages are off, and does nothing then.
public enum SitePageTransparency: String, CaseIterable, Codable, Sendable {
	/// Faint backgrounds, so the window shows through the page.
	case on

	/// The site's backgrounds as it draws them.
	case off

	public init(_ isOn: Bool) {
		self = isOn ? .on : .off
	}

	public var isOn: Bool { self == .on }

	/// The sites to give a Transparency of Off, once, when an Arx with transparent pages on first
	/// runs a build that has Transparency. Before DEV-1562 a site left as it draws itself (the
	/// Light look then, Original now) was also kept opaque; a look no longer says that. Each
	/// profile's dark pages off sites that have no Transparency of their own.
	public static func sitesOpaqueBeforeTransparency(
		profiles: some Sequence<Profile>,
		stored: [Profile.ID: [String: Self]]
	) -> [Profile.ID: [String]] {
		var sites: [Profile.ID: [String]] = [:]
		for profile in profiles {
			let missing = (profile.darkPagesOffSites ?? []).filter { stored[profile.id]?[$0] == nil }
			if !missing.isEmpty { sites[profile.id] = missing }
		}
		return sites
	}
}

/// What this Arx can do for a page look and Transparency (DEV-1562): the looks that need more
/// are left out of the menus, and a site that has one gets ``SitePageLook/available(_:)``;
/// Transparency shows only with transparent pages.
public struct PageLookAvailability: Equatable, Sendable {
	/// `ARX_DARK_PAGES` is on and the engine can darken pages (DEV-1020).
	public var darkPages: Bool

	/// The engine can also ask a page for its light theme and lighten one that has none.
	public var lightPages: Bool

	/// `ARX_TRANSPARENT_PAGES` is on (DEV-1505).
	public var transparentPages: Bool

	public init(
		darkPages: Bool = false,
		lightPages: Bool = false,
		transparentPages: Bool = false
	) {
		self.darkPages = darkPages
		self.lightPages = lightPages
		self.transparentPages = transparentPages
	}

	public static let all: Self = .init(darkPages: true, lightPages: true, transparentPages: true)
}

/// Settings' page look, the default for every site (DEV-1562), with the older field it is read
/// from and kept in step with. `BrowserPreferences` stores the three separately:
///
/// - ``darkPages`` syncs, and is all Arx 0.5.0 reads and writes. Choosing a look sets it to the
///   look's ``SitePageLook/darkPagesMode``, so a Mac on 0.5.0 darkens as nearly as it can.
/// - ``look`` syncs too, in the same record. A Mac on 0.5.0 that changes any Appearance setting
///   writes that record back without it.
/// - ``lookOnThisMac`` stays on this Mac, so the look survives that.
///
/// Reading, the newest value that still agrees with ``darkPages`` wins: ``look``, then
/// ``lookOnThisMac``, then the mode alone. A look that disagrees with the mode was written
/// before a 0.5.0 Mac changed the mode, so the mode decides.
///
/// Whether sites are transparent by default isn't part of it:
/// `BrowserPreferences.transparentPagesByDefault` is the same field, on this Mac, that the
/// builds before DEV-1562 kept.
public struct PageLookPreference: Equatable, Sendable {
	public var darkPages: DarkPagesMode
	public var look: SitePageLook?
	public var lookOnThisMac: SitePageLook?

	public init(
		darkPages: DarkPagesMode = .off,
		look: SitePageLook? = nil,
		lookOnThisMac: SitePageLook? = nil
	) {
		self.darkPages = darkPages
		self.look = look
		self.lookOnThisMac = lookOnThisMac
	}

	/// The look Settings shows as chosen.
	public var chosen: SitePageLook {
		if let look, look.darkPagesMode == darkPages { return look }
		if let lookOnThisMac, lookOnThisMac.darkPagesMode == darkPages { return lookOnThisMac }

		return .init(darkPages: darkPages)
	}

	/// Chooses `look`, and sets Dark pages' mode to what it is to an older Arx.
	public mutating func choose(_ look: SitePageLook) {
		self.look = look
		lookOnThisMac = look
		darkPages = look.darkPagesMode
	}

	/// A preference with `look` chosen.
	public static func look(_ look: SitePageLook) -> Self {
		var preference: Self = .init()
		preference.choose(look)
		return preference
	}
}

extension BrowserPreferences {
	/// Settings' page look with the older field it is read from (DEV-1562).
	public var pageLookPreference: PageLookPreference {
		get {
			.init(
				darkPages: darkPages,
				look: pageLook,
				lookOnThisMac: pageLookOnThisMac
			)
		}
		set {
			darkPages = newValue.darkPages
			pageLook = newValue.look
			pageLookOnThisMac = newValue.lookOnThisMac
		}
	}
}

/// What the engines tone (DEV-1020, DEV-1562): the tone and transparency every site gets by
/// default, and each profile's sites that get another. Private profiles take their parent's
/// sites. A site in more than one list is Original first.
public struct DarkPagesConfiguration: Equatable, Sendable {
	/// Sites are dark by default (``PageTone/dark``).
	public var isActive: Bool

	/// Sites are light by default (``PageTone/light``).
	public var lightensByDefault: Bool

	/// The sites left as they draw themselves: a page look of Original.
	public var offSites: [Profile.ID: [String]]

	/// The sites that are dark whatever the default.
	public var onSites: [Profile.ID: [String]]

	/// The sites that are light whatever the default.
	public var lightSites: [Profile.ID: [String]]

	/// The sites whose Transparency is Off: transparent pages show them opaque.
	public var opaqueSites: [Profile.ID: [String]]

	/// Whether transparent pages show every other site transparent (DEV-1505 round 7): Settings'
	/// Transparency. Off, they show only ``transparentSites`` transparent.
	public var transparentByDefault: Bool

	/// The sites whose Transparency is On, listed while ``transparentByDefault`` is off.
	public var transparentSites: [Profile.ID: [String]]

	/// Whether Arx's windows are dark, so a page nothing tones still gets a dark color scheme.
	/// An engine without page tones can leave an already dark page alone only then.
	public var appearanceIsDark: Bool

	public init(
		isActive: Bool,
		lightensByDefault: Bool = false,
		offSites: [Profile.ID: [String]] = [:],
		onSites: [Profile.ID: [String]] = [:],
		lightSites: [Profile.ID: [String]] = [:],
		opaqueSites: [Profile.ID: [String]] = [:],
		transparentByDefault: Bool = true,
		transparentSites: [Profile.ID: [String]] = [:],
		appearanceIsDark: Bool = false
	) {
		self.isActive = isActive
		self.lightensByDefault = lightensByDefault
		self.offSites = offSites
		self.onSites = onSites
		self.lightSites = lightSites
		self.opaqueSites = opaqueSites
		self.transparentByDefault = transparentByDefault
		self.transparentSites = transparentSites
		self.appearanceIsDark = appearanceIsDark
	}

	/// Off, as it is while the feature flag is off or the engine can't darken pages.
	public static let off: Self = .init(isActive: false)

	/// The configuration for Settings' look and Transparency, Arx's windows' appearance and the
	/// organization's profiles, with each profile's sites that chose their own (DEV-1562):
	///
	/// - Original is the profile's dark pages off sites, as Arx 0.5.0 and the Dark Page command
	///   set them. Such a site is Original whatever else lists it.
	/// - Every other look is in `siteLooks`, by site. Its tone for the appearance puts the site
	///   with the dark ones or the light ones.
	/// - `siteTransparency` lists the sites whose Transparency is On or Off, whatever their look.
	/// - Every other site gets `look` and `transparentByDefault`.
	///
	/// Each look is first made one this Arx can show (``SitePageLook/available(_:)``).
	public init(
		look: SitePageLook,
		transparentByDefault: Bool = false,
		appearanceIsDark: Bool,
		profiles: some Sequence<Profile>,
		siteLooks: [Profile.ID: [String: SitePageLook]] = [:],
		siteTransparency: [Profile.ID: [String: SitePageTransparency]] = [:],
		availability: PageLookAvailability = .all
	) {
		let tone = look.tone(appearanceIsDark: appearanceIsDark, availability: availability)
		var offSites: [Profile.ID: [String]] = [:]
		var onSites: [Profile.ID: [String]] = [:]
		var lightSites: [Profile.ID: [String]] = [:]
		var opaqueSites: [Profile.ID: [String]] = [:]
		var transparentSites: [Profile.ID: [String]] = [:]
		var seen: Set<Profile.ID> = []
		for profile in profiles where seen.insert(profile.id).inserted {
			var off = profile.darkPagesOffSites ?? []
			let isOriginal = { (site: String) in off.contains { $0 == site || site.hasSuffix("." + $0) } }
			var on: [String] = []
			var light: [String] = []
			for (site, stored) in (siteLooks[profile.id] ?? [:]).sorted(by: { $0.key < $1.key }) where !isOriginal(site) {
				switch stored.tone(appearanceIsDark: appearanceIsDark, availability: availability) {
				case .original: off.append(site)
				case .dark: on.append(site)
				case .light: light.append(site)
				}
			}
			let transparency = (siteTransparency[profile.id] ?? [:]).sorted { $0.key < $1.key }
			let opaque = transparency.filter { !$0.value.isOn }.map(\.key)
			let transparent = transparency.filter(\.value.isOn).map(\.key)
			if !off.isEmpty { offSites[profile.id] = off }
			if !on.isEmpty { onSites[profile.id] = on }
			if !light.isEmpty { lightSites[profile.id] = light }
			if !opaque.isEmpty { opaqueSites[profile.id] = opaque }
			if !transparentByDefault, !transparent.isEmpty { transparentSites[profile.id] = transparent }
		}
		self.init(
			isActive: tone == .dark,
			lightensByDefault: tone == .light,
			offSites: offSites,
			onSites: onSites,
			lightSites: lightSites,
			opaqueSites: opaqueSites,
			transparentByDefault: transparentByDefault,
			transparentSites: transparentSites,
			appearanceIsDark: appearanceIsDark
		)
	}

	/// The sites `profile`'s pages leave as they draw themselves.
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

	/// The sites `profile`'s pages are dark on whatever the default.
	public func onSites(for profile: Profile.ID) -> [String] {
		onSites[profile] ?? []
	}

	/// The sites `profile`'s pages are light on whatever the default.
	public func lightSites(for profile: Profile.ID) -> [String] {
		lightSites[profile] ?? []
	}

	/// Whether any page of `profile` can be dark.
	public func darkensAny(in profile: Profile.ID) -> Bool {
		isActive || !onSites(for: profile).isEmpty
	}

	/// Whether any page of `profile` can be dark or light.
	public func tonesAny(in profile: Profile.ID) -> Bool {
		darkensAny(in: profile) || lightensByDefault || !lightSites(for: profile).isEmpty
	}

	/// The tone of a page at `url` in `profile`: Original for anything but an http(s) site and
	/// for a site left as it draws itself, then the site's own tone, then the default.
	public func tone(
		of url: URL,
		in profile: Profile.ID
	) -> PageTone {
		guard KeptLoadedSite.site(of: url) != nil else { return .original }
		let lists = { (sites: [String]) in sites.contains { KeptLoadedSite.matches(url, site: $0) } }
		if lists(offSites(for: profile)) { return .original }
		if lists(onSites(for: profile)) { return .dark }
		if lists(lightSites(for: profile)) { return .light }

		return isActive ? .dark : lightensByDefault ? .light : .original
	}

	/// Whether a page at `url` in `profile` is dark.
	public func darkens(
		_ url: URL,
		in profile: Profile.ID
	) -> Bool {
		tone(of: url, in: profile) == .dark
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
