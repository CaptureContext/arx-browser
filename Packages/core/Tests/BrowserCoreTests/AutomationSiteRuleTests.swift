import BrowserCore
import CustomDump
import Foundation
import Testing

/// The person's Always and Never for a press on a site (DEV-1466): kept by profile, site and the
/// button's first word; a payment takes Never only (DEV-1560).
internal struct AutomationSiteRuleTests {
	private let work: Profile.ID = .init(rawValue: UUID())
	private let personal: Profile.ID = .init(rawValue: UUID())

	@Test
	internal func aRuleIsKeptByTheSitesHostAndTheButtonsFirstWord() throws {
		let key = try #require(AutomationSiteRule.key(of: .init(kind: .send, label: "Send now", host: "WWW.Mail.Example.com")))
		expectNoDifference(key.site, "mail.example.com")
		expectNoDifference(key.press, "send")
		expectNoDifference(AutomationSiteRule.press("  Delete… forever"), "delete")
	}

	@Test
	internal func aPressWithNoLabelAndAScriptHaveNoRuleAndAPaymentTakesOnlyNever() throws {
		#expect(AutomationSiteRule.key(of: .init(kind: .submit, host: "example.com")) == nil)
		#expect(AutomationSiteRule.key(of: .init(kind: .send, label: "Send")) == nil)

		// DEV-1560: Never on This Site for payments too; Always for a payment is never kept.
		let pay = AutomationConsequence(kind: .pay, label: "Pay", host: "shop.com")
		var preferences = AutomationPreferences()
		preferences.remember(.always, for: pay, in: work)
		expectNoDifference(preferences.siteRules, [])
		preferences.remember(.never, for: pay, in: work)
		expectNoDifference(preferences.siteRule(for: pay, in: work)?.decision, .never)
		#expect(preferences.siteRules.allSatisfy { $0.isValid })
		var always = try #require(preferences.siteRules.first)
		always.decision = .always
		#expect(!always.isValid)
	}

	@Test
	internal func aRuleHoldsInItsProfileAndAnAnswerAgainReplacesIt() {
		var preferences = AutomationPreferences()
		let send = AutomationConsequence(kind: .send, label: "Send", host: "example.com")
		preferences.remember(.always, for: send, in: work)
		preferences.remember(.never, for: .init(kind: .send, label: "Send now", host: "www.example.com"), in: work)

		expectNoDifference(preferences.siteRules.count, 1)
		expectNoDifference(preferences.siteRule(for: send, in: work)?.decision, .never)
		expectNoDifference(preferences.siteRule(for: send, in: personal), nil)
		expectNoDifference(preferences.siteRule(for: .init(kind: .post, label: "Post", host: "example.com"), in: work), nil)
	}

	@Test
	internal func aRuleThisVersionCannotReadOrAPaymentsIsDroppedAndRecoveryClearsThem() throws {
		var preferences = AutomationPreferences(isEnabled: true)
		preferences.remember(.always, for: .init(kind: .send, label: "Send", host: "example.com"), in: work)
		var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences)) as? [String: Any])
		var rules = try #require(json["siteRules"] as? [[String: Any]])
		let profile = work.rawValue.uuidString
		rules.append(["profileID": profile, "site": "shop.com", "press": "pay", "kind": "pay", "decision": "always"])
		rules.append(["profileID": profile, "site": "shop.com", "press": "buy", "kind": "submit", "decision": "sometimes"])
		rules.append(["profileID": profile, "site": "a.com/x y", "press": "send", "kind": "send", "decision": "always"])
		json["siteRules"] = rules
		let decoded = try JSONDecoder().decode(AutomationPreferences.self, from: JSONSerialization.data(withJSONObject: json))
		expectNoDifference(decoded.siteRules, preferences.siteRules)
		#expect((try? decoded.validate()) != nil)

		expectNoDifference(decoded.revokingGrants().siteRules, [])
	}

	@Test
	internal func aNeverRefusalSaysWhoseRuleItIs() {
		let denial = AutomationDenial(source: .siteRule, site: "https://mail.example.com", press: "send")
		#expect(denial.says.contains("never allows “Send” on mail.example.com"))
		#expect(!denial.isAllowable)
	}
}
