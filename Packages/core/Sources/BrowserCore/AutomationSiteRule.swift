import Foundation

/// The person's lasting answer to one consequential press on one site, in one profile (DEV-1466):
/// Always lets every agent make it there without asking, Never refuses it with words. Kept by the
/// site's host and the pressed button's first word ("Send now" counts as Send). Made only from
/// the approval card, never ahead of time. Since DEV-1560 the card offers Never for every press,
/// payments too, and a client's own Always comes from its choices (`AutomationApprovalRule`);
/// Always rules kept from before still hold.
public struct AutomationSiteRule: Codable, Equatable, Hashable, Sendable {
	public enum Decision: String, Codable, Hashable, Sendable {
		case always
		case never
	}

	public var profileID: Profile.ID

	/// The site's host, lowercased and without a leading `www.`.
	public var site: String

	/// The pressed button's first word, lowercased: what the rule is about.
	public var press: String

	/// What the press does, as Arx read it when the person answered; shown in Settings.
	public var kind: AutomationConsequence.Kind

	public var decision: Decision

	public init(
		profileID: Profile.ID,
		site: String,
		press: String,
		kind: AutomationConsequence.Kind,
		decision: Decision
	) {
		self.profileID = profileID
		self.site = site
		self.press = press
		self.kind = kind
		self.decision = decision
	}

	/// At most this many rules in all; the oldest go first.
	public static let maximumCount: Int = 256

	/// The rule key of a consequential press: its site and first word. Nil for a press no rule may
	/// cover: one with no label or no site, or a script's.
	public static func key(of consequence: AutomationConsequence) -> (site: String, press: String)? {
		guard
			let site = consequence.host.flatMap(Self.site),
			let press = consequence.label.flatMap(Self.press)
		else { return nil }
		return (site, press)
	}

	/// A host as rules keep it, or nil when it isn't one.
	public static func site(_ host: String) -> String? {
		var site = host.lowercased()
		if site.hasPrefix("www.") { site.removeFirst(4) }
		guard
			!site.isEmpty,
			site.utf8.count <= 253,
			site.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) && $0 != "/" })
		else { return nil }
		return site
	}

	/// A label's first word, as rules keep it, or nil when it has none.
	public static func press(_ label: String) -> String? {
		let word = label
			.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
			.first
			.map { $0.lowercased() }
		guard let word, !word.isEmpty, word.utf8.count <= 40 else { return nil }
		return word
	}

	/// Whether the rule is one this version keeps: a site and a press as `key` makes them, and
	/// never an Always for a payment, which the card never made.
	public var isValid: Bool {
		(kind != .pay || decision == .never) && Self.site(site) == site && Self.press(press) == press
	}
}

extension AutomationPreferences {
	/// The person's rule for a press in a profile, if any.
	public func siteRule(
		for consequence: AutomationConsequence,
		in profileID: Profile.ID
	) -> AutomationSiteRule? {
		guard let key = AutomationSiteRule.key(of: consequence) else { return nil }
		return siteRules.first { $0.profileID == profileID && $0.site == key.site && $0.press == key.press }
	}

	/// Keeps the person's answer for a press, replacing an earlier one for the same profile, site
	/// and press. A press no rule may cover is left alone.
	public mutating func remember(
		_ decision: AutomationSiteRule.Decision,
		for consequence: AutomationConsequence,
		in profileID: Profile.ID
	) {
		guard
			let key = AutomationSiteRule.key(of: consequence),
			consequence.kind != .pay || decision == .never
		else { return }
		siteRules.removeAll { $0.profileID == profileID && $0.site == key.site && $0.press == key.press }
		siteRules.append(.init(profileID: profileID, site: key.site, press: key.press, kind: consequence.kind, decision: decision))
		if siteRules.count > AutomationSiteRule.maximumCount {
			siteRules.removeFirst(siteRules.count - AutomationSiteRule.maximumCount)
		}
	}
}
