import Foundation

/// Why Arx refused a call with `denied` or `deniedByProfile` (DEV-1459): what refused it, so the
/// agent can tell the person, and the person can allow it where they are.
///
/// It travels with the reply to helpers that read it, and is bounded like any reply: a few
/// short names, never a URL path, a query or a page's text.
public struct AutomationDenial: Codable, Equatable, Hashable, Sendable {
	/// What refused the call.
	public enum Source: String, Codable, CaseIterable, Sendable {
		/// The client's own access in Settings › MCP › Clients doesn't include `missing`.
		case clientGrant

		/// The client's access does, and the permission preset of `profiles` doesn't.
		case profilePreset

		/// The client wasn't given the profile, space or tab the call acts in.
		case outOfReach

		/// The client's access changed while the call was waiting or running.
		case grantChanged

		/// Another rule in Arx, such as a page that holds a password that didn't sign in.
		case rule

		/// The person's Never for this press on this site (DEV-1466); `press` names it.
		case siteRule
	}

	public static let maximumProfiles: Int = 4
	public static let maximumNameBytes: Int = 80

	public var source: Source

	/// The access classes the call needs and doesn't have, in their order. Empty for a refusal
	/// no class would change.
	public var missing: [AutomationCapability]

	/// The preset in force where it was refused: the refusing profile's for `profilePreset`, and
	/// the one a client that follows the presets holds for `clientGrant`. Nil for a grant set by hand.
	public var preset: AutomationPreset?

	/// The names of the profiles whose preset refused it, at most `maximumProfiles`.
	public var profiles: [String]

	/// The profile the call acts in, when it is one, for allowing it there.
	public var profileID: Profile.ID?

	/// The origin of the page the call acts on, such as `https://www.tripo3d.ai`, when it is one
	/// page on an https site. Allowing on a site needs it.
	public var site: String?

	/// The pressed button's first word, for a `siteRule` refusal.
	public var press: String?

	public init(
		source: Source,
		missing: [AutomationCapability] = [],
		preset: AutomationPreset? = nil,
		profiles: [String] = [],
		profileID: Profile.ID? = nil,
		site: String? = nil,
		press: String? = nil
	) {
		self.source = source
		self.missing = Array(Set(missing)).sorted()
		self.preset = preset
		self.profiles = profiles
		self.profileID = profileID
		self.site = site
		self.press = press
	}

	/// A later version's source, preset or class reads as the plainest this version knows, never
	/// as a failed reply.
	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		let missing = (try? values.decodeIfPresent([LossyCapability].self, forKey: .missing)) ?? []
		self.init(
			source: (try? values.decode(Source.self, forKey: .source)) ?? .rule,
			missing: missing.compactMap(\.value),
			preset: try? values.decodeIfPresent(AutomationPreset.self, forKey: .preset),
			profiles: (try? values.decodeIfPresent([String].self, forKey: .profiles)) ?? [],
			profileID: try? values.decodeIfPresent(Profile.ID.self, forKey: .profileID),
			site: try? values.decodeIfPresent(String.self, forKey: .site),
			press: try? values.decodeIfPresent(String.self, forKey: .press)
		)
	}

	private enum CodingKeys: String, CodingKey {
		case source, missing, preset, profiles, profileID, site, press
	}

	private struct LossyCapability: Decodable {
		fileprivate var value: AutomationCapability?

		fileprivate init(from decoder: any Decoder) throws {
			self.value = try? AutomationCapability(from: decoder)
		}
	}

	/// The same, with what doesn't fit its bounds left out: a long or unprintable profile name, more
	/// than `maximumProfiles` of them, and a site that isn't an exact origin.
	public var bounded: Self {
		var denial = self
		denial.profiles = Array(
			profiles
				.filter { name in
					!name.isEmpty
					&& name.utf8.count <= Self.maximumNameBytes
					&& !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
				}
				.prefix(Self.maximumProfiles)
		)
		if let site, AutomationSignInRequest.canonicalOrigin(site) != site { denial.site = nil }
		if let press, AutomationSiteRule.press(press) != press { denial.press = nil }
		return denial
	}

	/// Whether an allowance from the person can lift it: a refusal for missing access classes.
	public var isAllowable: Bool {
		(source == .clientGrant || source == .profilePreset) && !missing.isEmpty
	}

	/// One or two sentences for the agent, in English like every MCP text: what refused the call
	/// and what the person can do about it.
	public var message: String { says + " " + fix }

	/// What refused the call, naming who: the client's own access, a profile's preset, its reach,
	/// or a rule (DEV-1465).
	public var says: String {
		let classes = missing.map(\.agentDescription).joined(separator: ", ")
		switch source {
		case .clientGrant:
			let preset = preset.map { " (the \($0.agentName) preset)" } ?? ""
			return "Your own access in Arx\(preset) doesn't include \(classes), so nothing was done."

		case .profilePreset:
			let named = profiles.isEmpty ? "this profile" : "the profile " + profiles.map { "“\($0)”" }.joined(separator: ", ")
			let preset = preset.map { "The \($0.agentName) preset of " + named } ?? "The permission preset of " + named
			return "\(preset) doesn't include \(classes), so nothing was done. Your own access does, so another "
			+ "profile may allow it."

		case .outOfReach:
			return "You weren't given the profile, space or tab this acts in, so nothing was done."

		case .grantChanged:
			return "Your access changed while this call ran, so it was stopped."

		case .rule:
			return "A rule in Arx refused it, not your access classes; nothing was done."

		case .siteRule:
			let press = press.map { "“\($0.capitalized)”" } ?? "this press"
			let site = site.flatMap { URL(string: $0)?.host() }.map { " on " + $0 } ?? " on this site"
			return "The user never allows \(press)\(site) in Arx, so nothing was pressed."
		}
	}

	/// The one next step.
	public var fix: String {
		switch source {
		case .clientGrant, .profilePreset:
			"Arx shows the person this refusal with Allow once and Allow on this site; tell them, and call again "
			+ "once they allow it there or change it in Arx Settings."

		case .outOfReach:
			"Use browser_inventory to see what you can reach; the person can add it under Settings › MCP › Clients."

		case .grantChanged:
			"Read browser_inventory again before retrying."

		case .rule:
			"Don't retry the same call; tell the person what you tried."

		case .siteRule:
			"Don't press it another way; say so in your answer. The user can remove the rule in Arx Settings › MCP."
		}
	}
}

extension AutomationCapability {
	/// How the agent-facing texts name the class.
	public var agentDescription: String {
		switch self {
		case .read: "reading the browser (read)"
		case .screenshots: "screenshots (screenshots)"
		case .recording: "page recordings (recording)"
		case .pageContent: "page content (pageContent)"
		case .interact: "page interaction: clicks, typing and scrolling (interact)"
		case .organize: "organizing tabs and folders (organize)"
		case .browserAdmin: "profiles, spaces and settings (browserAdmin)"
		case .history: "browsing history (history)"
		case .downloads: "downloads (downloads)"
		case .files: "file uploads (files)"
		case .saveFiles: "saving files (saveFiles)"
		case .devtools: "console and network logs (devtools)"
		case .networkDetails: "request details (networkDetails)"
		case .script: "scripts (script)"
		case .signIn: "sign-in handoffs (signIn)"
		}
	}
}

extension AutomationPreset {
	/// The preset's name as Settings shows it in English, for agent-facing texts.
	public var agentName: String {
		switch self {
		case .readOnly: "Read only"
		case .askFirst: "Ask first"
		case .standard: "Standard"
		case .extensive: "Extensive"
		case .full: "Full"
		}
	}
}

/// What the person allowed a client from a refusal (DEV-1459): access classes on one site in one
/// profile, for a few minutes ("Allow once") or until they remove it ("Allow on this site"). It
/// lifts the client's own access and the profile's preset for calls on that site only.
public struct AutomationAllowance: Codable, Equatable, Hashable, Sendable {
	/// How long Allow once lasts: long enough for the agent to read the page again and retry.
	public static let onceDuration: TimeInterval = 5 * 60

	public static let maximumCount: Int = 256

	public var clientID: UUID
	public var profileID: Profile.ID

	/// An exact origin, as `AutomationSignInRequest.canonicalOrigin` writes it, or nil for an Allow
	/// once on a call that acts on no page, which then holds for the whole profile.
	public var origin: String?
	public var capabilities: [AutomationCapability]

	/// When Allow once ends; nil for Allow on this site.
	public var expiresAt: Date?

	public init(
		clientID: UUID,
		profileID: Profile.ID,
		origin: String?,
		capabilities: [AutomationCapability],
		expiresAt: Date? = nil
	) {
		self.clientID = clientID
		self.profileID = profileID
		self.origin = origin
		self.capabilities = Array(Set(capabilities)).sorted()
		self.expiresAt = expiresAt
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		let origin = try values.decodeIfPresent(String.self, forKey: .origin)
		let expiresAt = try values.decodeIfPresent(Date.self, forKey: .expiresAt)

		// A lasting allowance is always for one site: never the whole profile.
		guard
			origin.map({ AutomationSignInRequest.canonicalOrigin($0) == $0 }) ?? (expiresAt != nil)
		else { throw AutomationFailure.invalidRequest }

		self.init(
			clientID: try values.decode(UUID.self, forKey: .clientID),
			profileID: try values.decode(Profile.ID.self, forKey: .profileID),
			origin: origin,
			// A class this version doesn't know is left out, never read as another.
			capabilities: try values.decode([String].self, forKey: .capabilities).compactMap(AutomationCapability.init(rawValue:)),
			expiresAt: expiresAt
		)
	}

	private enum CodingKeys: String, CodingKey {
		case clientID, profileID, origin, capabilities, expiresAt
	}

	public func isCurrent(at date: Date) -> Bool {
		expiresAt.map { date < $0 } ?? true
	}

	/// The exact origin of a page's address, or nil for one that isn't an https site (or a local
	/// http one), such as a file, an extension page or an empty tab.
	public static func origin(of url: URL?) -> String? {
		guard
			let url,
			var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
		else { return nil }

		parts.user = nil
		parts.password = nil
		parts.path = ""
		parts.query = nil
		parts.fragment = nil
		parts.scheme = parts.scheme?.lowercased()
		parts.host = parts.host?.lowercased()
		if parts.scheme == "https", parts.port == 443 { parts.port = nil }
		guard let value = parts.string else { return nil }
		return AutomationSignInRequest.canonicalOrigin(value)
	}
}

extension AutomationPreferences {
	/// The classes the client's current allowances add for a call in `profileID` on `origin` (nil
	/// for a call that acts on no page).
	public func allowedCapabilities(
		for clientID: UUID,
		in profileID: Profile.ID,
		origin: String?,
		at date: Date
	) -> Set<AutomationCapability> {
		allowances
			.filter { allowance in
				allowance.clientID == clientID
				&& allowance.profileID == profileID
				&& allowance.isCurrent(at: date)
				&& (allowance.origin == nil || allowance.origin == origin)
			}
			.reduce(into: []) { $0.formUnion($1.capabilities) }
	}

	/// Adds an allowance, folding it into one for the same client, profile, site and kind, and
	/// dropping the ones that ended. Past `AutomationAllowance.maximumCount`, the oldest go.
	public mutating func allow(
		_ allowance: AutomationAllowance,
		now: Date
	) {
		allowances.removeAll { !$0.isCurrent(at: now) }
		if let index = allowances.firstIndex(where: { existing in
			existing.clientID == allowance.clientID
			&& existing.profileID == allowance.profileID
			&& existing.origin == allowance.origin
			&& (existing.expiresAt == nil) == (allowance.expiresAt == nil)
		}) {
			var merged = allowances.remove(at: index)
			merged.capabilities = Array(Set(merged.capabilities).union(allowance.capabilities)).sorted()
			merged.expiresAt = allowance.expiresAt
			allowances.append(merged)
		} else {
			allowances.append(allowance)
		}
		if allowances.count > AutomationAllowance.maximumCount {
			allowances.removeFirst(allowances.count - AutomationAllowance.maximumCount)
		}
	}
}
