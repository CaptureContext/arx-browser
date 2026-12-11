import Foundation

/// What plays a site's protected video (DEV-1519).
public enum ProtectedVideoPlayer: String, Codable, CaseIterable, Hashable, Sendable {
	/// The page moves to a WebKit page, where macOS's FairPlay plays it (DEV-877).
	case webKit

	/// The page stays in Chromium, and Google's Widevine CDM plays it.
	case widevine
}

/// Settings › Advanced › WebKit › Protected Video (DEV-1519): how protected video plays in Arx.
public enum ProtectedVideoMode: String, Codable, CaseIterable, Hashable, Sendable {
	/// WebKit pages, as Arx has always played protected video. The default.
	case webKit

	/// Widevine in the Chromium page.
	case widevine

	/// Ask each time a page's protected video can't play, with "Don't ask again on this website".
	case ask

	public init(from decoder: any Decoder) throws {
		self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .webKit
	}
}

/// How the app treats a page that wants protected video (DEV-1519).
public enum ProtectedVideoDecision: Equatable, Sendable {
	case play(ProtectedVideoPlayer)
	case ask
}

/// One profile's remembered choices: site to player. Sites are hosts without a leading `www.`, and
/// each covers its subdomains, as WebKit pages' sites do.
public struct ProfileProtectedVideoChoices: Codable, Equatable, Sendable {
	public var sites: [String: ProtectedVideoPlayer]

	public init(sites: [String: ProtectedVideoPlayer] = [:]) {
		self.sites = sites
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		let raw = (try? values.decodeIfPresent([String: String].self, forKey: .sites)) ?? [:]
		self.sites = raw.reduce(into: [:]) { sites, entry in
			guard
				let site = WebKitPagePreferences.site(from: entry.key),
				let player = ProtectedVideoPlayer(rawValue: entry.value)
			else { return }
			sites[site] = player
		}
	}

	public var isEmpty: Bool { sites.isEmpty }

	/// The remembered choice for the site covering `url`: the longest matching site, so a choice for
	/// `play.example.com` wins over one for `example.com`.
	public func choice(for url: URL) -> ProtectedVideoPlayer? {
		guard let host = ProtectedVideoPreferences.host(of: url) else { return nil }
		return sites
			.filter { WebKitPagePreferences.covers($0.key, host: host) }
			.max { $0.key.count < $1.key.count }?
			.value
	}

	/// The choices as Settings lists them, by site.
	public var sorted: [(site: String, player: ProtectedVideoPlayer)] {
		sites.sorted { $0.key < $1.key }.map { (site: $0.key, player: $0.value) }
	}
}

/// Protected video's setting and every profile's remembered sites (DEV-1519), kept in the
/// workspace file on this Mac. Profiles are sandboxes: a choice is remembered for the profile it
/// was made in, and a private window uses its opener's choices but remembers nothing.
public struct ProtectedVideoPreferences: Codable, Equatable, Sendable {
	public var mode: ProtectedVideoMode
	public var profiles: [Profile.ID: ProfileProtectedVideoChoices]

	public init(
		mode: ProtectedVideoMode = .webKit,
		profiles: [Profile.ID: ProfileProtectedVideoChoices] = [:]
	) {
		self.mode = mode
		self.profiles = profiles
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.mode = (try? values.decodeIfPresent(ProtectedVideoMode.self, forKey: .mode)) ?? .webKit
		self.profiles = (try? values.decodeIfPresent([Profile.ID: ProfileProtectedVideoChoices].self, forKey: .profiles)) ?? [:]
	}

	public subscript(profile: Profile.ID) -> ProfileProtectedVideoChoices {
		get { profiles[profile] ?? .init() }
		set { profiles[profile] = newValue.isEmpty ? nil : newValue }
	}

	/// The mode in effect: Widevine and Ask each time only while Widevine can be used.
	public func effectiveMode(widevine isUsable: Bool) -> ProtectedVideoMode {
		isUsable ? mode : .webKit
	}

	/// What to do with `url`'s protected video in `profile`: its site's remembered choice, else the
	/// mode. Without Widevine, always WebKit, as before DEV-1519.
	public func decision(
		for url: URL,
		profile: Profile.ID,
		widevine isUsable: Bool
	) -> ProtectedVideoDecision {
		guard isUsable else { return .play(.webKit) }
		if let choice = self[profile].choice(for: url) { return .play(choice) }

		switch mode {
		case .webKit: return .play(.webKit)
		case .widevine: return .play(.widevine)
		case .ask: return .ask
		}
	}

	/// Whether `url`, a page of a site WebKit pages list by default, stays in Chromium for `profile`
	/// instead of moving to WebKit when it opens: a streaming site whose protected video Widevine
	/// plays, or one Arx asks about once it fails. A site the person listed themselves keeps opening
	/// in WebKit unless they chose Widevine for it.
	public func keepsInChromium(
		_ url: URL,
		profile: Profile.ID,
		widevine isUsable: Bool
	) -> Bool {
		guard isUsable else { return false }
		if let choice = self[profile].choice(for: url) { return choice == .widevine }
		guard
			let host = Self.host(of: url),
			WebKitPagePreferences.defaultSites.contains(where: { WebKitPagePreferences.covers($0, host: host) })
		else { return false }

		return mode != .webKit
	}

	/// Remembers `player` for `url`'s site in `profile`. A choice for a parent site stays, and this
	/// one wins on its own site, being the longer match.
	public mutating func remember(
		_ player: ProtectedVideoPlayer,
		for url: URL,
		profile: Profile.ID
	) {
		guard let site = Self.site(of: url) else { return }
		var choices = self[profile]
		choices.sites[site] = player
		self[profile] = choices
	}

	/// Forgets a profile's choice for `site`, as Settings lists it.
	public mutating func forget(
		site: String,
		profile: Profile.ID
	) {
		var choices = self[profile]
		choices.sites[site] = nil
		self[profile] = choices
	}

	/// Whether anything uses Widevine: the mode, or a site remembered for it. The engine downloads
	/// and keeps Google's CDM only then; Ask each time downloads it when the person first picks it.
	public var usesWidevine: Bool {
		mode == .widevine || profiles.values.contains { $0.sites.values.contains(.widevine) }
	}

	/// `url`'s site: its host without a leading `www.`, for an https page or one on this Mac.
	public static func site(of url: URL) -> String? {
		guard let host = host(of: url) else { return nil }
		return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
	}

	internal static func host(of url: URL) -> String? {
		guard WebKitPagePreferences.isSecure(url) else { return nil }
		return WebKitPagePreferences.host(of: url)
	}
}
