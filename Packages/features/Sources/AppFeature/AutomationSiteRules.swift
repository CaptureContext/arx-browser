import BrowserCore
import Foundation

/// The person's Always and Never answers for consequential presses (DEV-1466), as the approval
/// flow and the approval card read them.
extension AppFeature.State {
	/// What the rules say about an operation's presses: the refusal of the first one the person
	/// never allows, and whether Always covers every one of them.
	internal func automationSiteRules(
		for presses: [AutomationConsequence],
		of operation: AutomationOperation
	) -> (never: AutomationDenial?, coversAll: Bool) {
		guard
			!presses.isEmpty,
			!automationPreferences.siteRules.isEmpty,
			let profileID = automationPageProfile(of: operation)
		else { return (nil, false) }

		let rules = presses.map { automationPreferences.siteRule(for: $0, in: profileID) }
		if let never = rules.compactMap(\.self).first(where: { $0.decision == .never }) {
			let denial = AutomationDenial(
				source: .siteRule,
				profileID: profileID,
				site: automationSite(of: operation),
				press: never.press
			)
			return (denial, false)
		}
		return (nil, rules.allSatisfy { $0?.decision == .always })
	}

	/// The one profile an operation's pages are in, or nil when they're in several or none.
	internal func automationPageProfile(of operation: AutomationOperation) -> Profile.ID? {
		let profiles = Set(automationPages(of: operation).compactMap { automationTab($0)?.profileID })
		return profiles.count == 1 ? profiles.first : nil
	}

	/// The press a waiting approval card may keep an answer for, and its profile: one press that
	/// isn't a payment, with a label and a site, on pages of one profile. Batches ask as a whole.
	internal func automationSiteRuleKey(
		of pending: AutomationState.Pending
	) -> (consequence: AutomationConsequence, profileID: Profile.ID)? {
		guard
			!pending.request.operation.isBatch,
			let consequence = pending.consequence,
			AutomationSiteRule.key(of: consequence) != nil,
			let profileID = automationPageProfile(of: pending.request.operation)
		else { return nil }
		return (consequence, profileID)
	}
}
