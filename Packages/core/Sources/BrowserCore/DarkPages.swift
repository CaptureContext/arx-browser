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

/// How a site looks (DEV-1562; Max, 19 Dec 2026: "Default, Original, Dark, Light, System,
/// Transparent, Transparent Dark, Transparent Light"). The site menu's Page look chooses one for a
/// site, where no look is Default: the site follows Settings › Appearance & Sound › Website
/// appearance, which chooses one of the same looks for every other site.
///
/// Until DEV-1562 the looks were Dark, Light and Transparent, and Light meant what Original
/// means now: the site as it draws itself. That look was never stored under its name (a site
/// had it by being one of its profile's dark pages off sites, which is still how Original is
/// kept), so `light` is free to mean the mirror of Dark.
public enum SitePageLook: String, CaseIterable, Codable, Sendable {
	/// As the site draws itself, never darkened or lightened, its backgrounds opaque.
	case original

	/// Dark whatever Arx's appearance (``PageTone/dark``), its backgrounds opaque.
	case dark

	/// Light whatever Arx's appearance (``PageTone/light``), its backgrounds opaque.
	case light

	/// Dark while Arx's windows are dark and Light while they are light, following the theme as
	/// it changes: Arx's own theme, which is macOS's while Settings' theme is System.
	case system

	/// Transparent backgrounds, toned as ``system``, so the text reads on the window behind.
	case transparent

	/// Transparent backgrounds, toned as ``dark``.
	case transparentDark

	/// Transparent backgrounds, toned as ``light``.
	case transparentLight

	/// Whether the window shows through the site's backgrounds.
	public var isTransparent: Bool {
		switch self {
		case .original, .dark, .light, .system: false
		case .transparent, .transparentDark, .transparentLight: true
		}
	}

	/// The look with the same tone and opaque backgrounds: what a transparent look is while
	/// transparent pages are off.
	public var opaque: Self {
		switch self {
		case .original, .dark, .light, .system: self
		case .transparent: .system
		case .transparentDark: .dark
		case .transparentLight: .light
		}
	}

	/// The tone it gives a page while Arx's windows are dark or light.
	public func tone(appearanceIsDark: Bool) -> PageTone {
		switch self {
		case .original: .original
		case .dark, .transparentDark: .dark
		case .light, .transparentLight: .light
		case .system, .transparent: appearanceIsDark ? .dark : .light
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

		let tone = available(availability).tone(appearanceIsDark: appearanceIsDark)
		return tone == .light && !availability.lightPages ? .original : tone
	}

	/// Whether it ever lightens a site, which needs an engine that can.
	private var isLight: Bool { self == .light || self == .transparentLight }

	/// Whether the look can be chosen with what this Arx can do.
	public func isOffered(_ availability: PageLookAvailability) -> Bool {
		if isTransparent, !availability.transparentPages { return false }
		if self != .original, self != .transparent, !availability.darkPages { return false }
		if isLight, !availability.lightPages { return false }

		return true
	}

	/// The looks that can be chosen, in the order the menus list them.
	public static func offered(_ availability: PageLookAvailability) -> [Self] {
		allCases.filter { $0.isOffered(availability) }
	}

	/// The look a site gets while this one can't be shown. The choice itself is kept, so it comes
	/// back with what it needs:
	///
	/// - a transparent look is its ``opaque`` one while transparent pages are off;
	/// - a toned look is Original, or plain Transparent, without dark pages;
	/// - Light is Original, and Transparent Light is Transparent, on an engine that can't lighten.
	public func available(_ availability: PageLookAvailability) -> Self {
		var look = self
		if look.isTransparent, !availability.transparentPages { look = look.opaque }
		if !availability.darkPages || (look.isLight && !availability.lightPages) {
			look = look.isTransparent ? .transparent : .original
		}
		return look
	}

	/// What the look is to Arx 0.5.0, which has only Dark pages' mode: Off for the looks that
	/// never darken, With the theme for the ones that follow it, Always for the dark ones.
	public var darkPagesMode: DarkPagesMode {
		switch self {
		case .original, .light, .transparentLight: .off
		case .system, .transparent: .withTheme
		case .dark, .transparentDark: .always
		}
	}

	/// The look an older choice was: Dark pages' mode, and whether sites were transparent by
	/// default (the builds between 0.5.0 and 0.6.0 had that, with transparent pages on). A
	/// transparent default darkened with the theme, or always; with Dark pages off it's
	/// Transparent, the name Settings showed for it.
	public init(
		darkPages: DarkPagesMode,
		transparentByDefault: Bool
	) {
		switch (darkPages, transparentByDefault) {
		case (.off, false): self = .original
		case (.withTheme, false): self = .system
		case (.always, false): self = .dark
		case (.off, true), (.withTheme, true): self = .transparent
		case (.always, true): self = .transparentDark
		}
	}
}

/// What this Arx can do for a page look (DEV-1562): the looks that need more are left out of the
/// menus, and a site that has one gets ``SitePageLook/available(_:)``.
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

/// Settings' page look, the default for every site (DEV-1562), with the older fields it is read
/// from and kept in step with. `BrowserPreferences` stores the four separately:
///
/// - ``darkPages`` syncs, and is all Arx 0.5.0 reads and writes. Choosing a look sets it to the
///   look's ``SitePageLook/darkPagesMode``, so a Mac on 0.5.0 darkens as nearly as it can.
/// - ``look`` syncs too, in the same record. A Mac on 0.5.0 that changes any Appearance setting
///   writes that record back without it.
/// - ``lookOnThisMac`` stays on this Mac, so the look survives that.
/// - ``transparentByDefault`` stays on this Mac: the builds between 0.5.0 and 0.6.0 kept the
///   default's transparency there.
///
/// Reading, the newest value that still agrees with ``darkPages`` wins: ``look``, then
/// ``lookOnThisMac``, then the older fields alone. A look that disagrees with the mode was
/// written before a 0.5.0 Mac changed the mode, so the mode decides.
public struct PageLookPreference: Equatable, Sendable {
	public var darkPages: DarkPagesMode
	public var transparentByDefault: Bool
	public var look: SitePageLook?
	public var lookOnThisMac: SitePageLook?

	public init(
		darkPages: DarkPagesMode = .off,
		transparentByDefault: Bool = true,
		look: SitePageLook? = nil,
		lookOnThisMac: SitePageLook? = nil
	) {
		self.darkPages = darkPages
		self.transparentByDefault = transparentByDefault
		self.look = look
		self.lookOnThisMac = lookOnThisMac
	}

	/// The look Settings shows as chosen. `transparentPagesAvailable` matters only to a choice
	/// made before DEV-1562: sites were transparent by default only while transparent pages
	/// were on.
	public func chosen(transparentPagesAvailable: Bool) -> SitePageLook {
		if let look, look.darkPagesMode == darkPages { return look }
		if let lookOnThisMac, lookOnThisMac.darkPagesMode == darkPages { return lookOnThisMac }

		return .init(darkPages: darkPages, transparentByDefault: transparentByDefault && transparentPagesAvailable)
	}

	/// Chooses `look`, and sets the older fields to what it is to an older Arx.
	public mutating func choose(_ look: SitePageLook) {
		self.look = look
		lookOnThisMac = look
		darkPages = look.darkPagesMode
		transparentByDefault = look.isTransparent
	}

	/// A preference with `look` chosen.
	public static func look(_ look: SitePageLook) -> Self {
		var preference: Self = .init()
		preference.choose(look)
		return preference
	}
}

extension BrowserPreferences {
	/// Settings' page look with the older fields it is read from (DEV-1562).
	public var pageLookPreference: PageLookPreference {
		get {
			.init(
				darkPages: darkPages,
				transparentByDefault: transparentPagesByDefault,
				look: pageLook,
				lookOnThisMac: pageLookOnThisMac
			)
		}
		set {
			darkPages = newValue.darkPages
			transparentPagesByDefault = newValue.transparentByDefault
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

	/// The sites whose page look is opaque: transparent pages show them opaque.
	public var opaqueSites: [Profile.ID: [String]]

	/// Whether transparent pages show every other site transparent (DEV-1505 round 7): the
	/// default look is a transparent one. Off, they show only ``transparentSites`` transparent.
	public var transparentByDefault: Bool

	/// The sites whose page look is transparent, listed while ``transparentByDefault`` is off.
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

	/// The configuration for Settings' look, Arx's windows' appearance and the organization's
	/// profiles, with each profile's page looks (DEV-1562):
	///
	/// - Original is the profile's dark pages off sites, as Arx 0.5.0 and the Dark Page command
	///   set them. Such a site is Original whatever else lists it.
	/// - Every other look is in `siteLooks`, by site. Its tone for the appearance puts the site
	///   with the dark ones or the light ones, and its transparency with the opaque or the
	///   transparent ones.
	/// - Every other site gets `look`.
	///
	/// Each look is first made one this Arx can show (``SitePageLook/available(_:)``).
	public init(
		look: SitePageLook,
		appearanceIsDark: Bool,
		profiles: some Sequence<Profile>,
		siteLooks: [Profile.ID: [String: SitePageLook]] = [:],
		availability: PageLookAvailability = .all
	) {
		let look = look.available(availability)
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
			var opaque = off
			var transparent: [String] = []
			for (site, stored) in (siteLooks[profile.id] ?? [:]).sorted(by: { $0.key < $1.key }) where !isOriginal(site) {
				let kept = stored.available(availability)
				switch kept.tone(appearanceIsDark: appearanceIsDark, availability: availability) {
				case .original: off.append(site)
				case .dark: on.append(site)
				case .light: light.append(site)
				}
				if kept.isTransparent {
					transparent.append(site)
				} else {
					opaque.append(site)
				}
			}
			if !off.isEmpty { offSites[profile.id] = off }
			if !on.isEmpty { onSites[profile.id] = on }
			if !light.isEmpty { lightSites[profile.id] = light }
			if !opaque.isEmpty { opaqueSites[profile.id] = opaque }
			if !look.isTransparent, !transparent.isEmpty { transparentSites[profile.id] = transparent }
		}
		self.init(
			isActive: tone == .dark,
			lightensByDefault: tone == .light,
			offSites: offSites,
			onSites: onSites,
			lightSites: lightSites,
			opaqueSites: opaqueSites,
			transparentByDefault: look.isTransparent,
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
