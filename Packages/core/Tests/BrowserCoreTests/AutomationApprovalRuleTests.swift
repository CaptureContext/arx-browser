import BrowserCore
import CustomDump
import Foundation
import Testing

/// The person's rules from approval cards' other options (DEV-1474), one kind of action each (DEV-1560).
@Suite
internal struct AutomationApprovalRuleTests {
	private let client: UUID = id(1)
	private let personal: Profile.ID = .init(rawValue: id(2))
	private let work: Profile.ID = .init(rawValue: id(3))
	private let space: Space.ID = .init(rawValue: id(4))
	private let start: Date = Date(timeIntervalSince1970: 1_000)

	@Test
	internal func aRuleCoversItsTierAndBelowInItsScopeForItsClientOnly() {
		let rule = AutomationApprovalRule(id: id(10), clientID: client, scope: .space(personal, space), tier: .mutate, createdAt: start)
		let here = AutomationApprovalContext(profileID: personal, spaceID: space, origin: "https://example.com")

		#expect(rule.covers(clientID: client, tier: .mutate, in: here, at: start))
		#expect(!rule.covers(clientID: client, tier: .destructive, in: here, at: start))
		#expect(!rule.covers(clientID: client, tier: .consequential, in: here, at: start))
		#expect(!rule.covers(clientID: id(99), tier: .mutate, in: here, at: start))
		let otherSpace = AutomationApprovalContext(profileID: personal, spaceID: Space.ID(rawValue: id(5)))
		#expect(!rule.covers(clientID: client, tier: .mutate, in: otherSpace, at: start))
		#expect(!rule.covers(clientID: client, tier: .mutate, in: .init(profileID: work, spaceID: space), at: start))
	}

	@Test
	internal func aTimedRuleEndsAndAReplacementKeepsOnePerScope() {
		var preferences = AutomationPreferences()
		let timed = AutomationApprovalRule(
			id: id(10),
			clientID: client,
			scope: .profile(personal),
			tier: .mutate,
			expiresAt: start.addingTimeInterval(900),
			createdAt: start
		)
		preferences.addApprovalRule(timed, now: start)
		let context = AutomationApprovalContext(profileID: personal)
		#expect(preferences.approvalRule(covering: client, tier: .mutate, in: context, at: start.addingTimeInterval(899)) != nil)
		#expect(preferences.approvalRule(covering: client, tier: .mutate, in: context, at: start.addingTimeInterval(900)) == nil)

		var longer = timed
		longer.id = id(11)
		longer.tier = .destructive
		longer.expiresAt = start.addingTimeInterval(3600)
		preferences.addApprovalRule(longer, now: start)
		expectNoDifference(preferences.approvalRules, [longer])
	}

	@Test
	internal func rulesAreSavedAndOnesThisVersionCantKeepAreDropped() throws {
		let site = AutomationApprovalRule(id: id(10), clientID: client, scope: .site(personal, origin: "https://example.com"), tier: .mutate, createdAt: start)
		let everywhere = AutomationApprovalRule(id: id(11), clientID: client, scope: .everywhere, tier: .destructive, createdAt: start)
		var tooLong = everywhere
		tooLong.id = id(12)
		tooLong.expiresAt = start.addingTimeInterval(7 * 86_400)
		let preferences = AutomationPreferences(approvalRules: [site, everywhere, tooLong])

		let decoded = try JSONDecoder().decode(AutomationPreferences.self, from: JSONEncoder().encode(preferences))
		expectNoDifference(decoded.approvalRules, [site, everywhere])
		#expect((try? preferences.validate()) == nil)
		#expect((try? decoded.validate()) != nil)
		expectNoDifference(preferences.revokingGrants().approvalRules, [])
	}

	@Test
	internal func eachOperationTakesRulesForItsOwnKindOfAction() {
		let target = AutomationClickRequest(operationID: id(20), targetID: id(21), expectedRevision: "r", snapshotID: "s", reference: "e")
		let click = AutomationOperation.click(.init(operationID: id(24), targetID: id(25), expectedRevision: "r", snapshotID: "s", reference: "e"))
		let upload = AutomationOperation.form(.init(target: target, kind: .upload, value: "", values: ["/tmp/a"]))
		let script = AutomationOperation.script(.init(operationID: id(22), targetID: id(23), expectedRevision: "r", script: "1"))

		expectNoDifference(click.approvalActions(presses: []), [.changes])
		expectNoDifference(upload.approvalActions(presses: []), [.upload])
		expectNoDifference(script.approvalActions(presses: []), [.script])
		expectNoDifference(AutomationOperation.inventory(cursor: nil, limit: 10).approvalActions(presses: []), nil)

		// A press stands for the click it is; a script that sends needs both.
		expectNoDifference(click.approvalActions(presses: [.send]), [.send])
		expectNoDifference(click.approvalActions(presses: [.pay, .send]), [.pay, .send])
		expectNoDifference(script.approvalActions(presses: [.submit]), [.script, .submit])

		// An extension install keeps its review, and a password sign-in its own setting.
		let install = AutomationOperation.settings(.init(.change(.init(
			operationID: id(26),
			expectedRevision: String(repeating: "a", count: 64),
			edit: .installExtension(profileID: id(27), extensionID: "abcdefghijklmnopabcdefghijklmnop")
		))))
		expectNoDifference(install.approvalActions(presses: []), nil)
		#expect(!install.acceptsApprovalRule)
	}

	@Test
	internal func aRuleCoversItsOwnActionOnlySoChangesNeverAllowUploads() {
		let here = AutomationApprovalContext(profileID: personal, spaceID: space, origin: "https://example.com")
		let changes = AutomationApprovalRule(id: id(10), clientID: client, scope: .space(personal, space), tier: .destructive, createdAt: start)
		let uploads = AutomationApprovalRule(id: id(11), clientID: client, scope: .space(personal, space), action: .upload, tier: .mutate, createdAt: start)

		#expect(changes.covers(clientID: client, action: .changes, tier: .destructive, in: here, at: start))
		#expect(!changes.covers(clientID: client, action: .upload, tier: .mutate, in: here, at: start))
		#expect(uploads.covers(clientID: client, action: .upload, tier: .mutate, in: here, at: start))
		#expect(!uploads.covers(clientID: client, action: .changes, tier: .mutate, in: here, at: start))
		#expect(!uploads.covers(clientID: id(99), action: .upload, tier: .mutate, in: here, at: start))

		let sends = AutomationApprovalRule(id: id(12), clientID: client, scope: .everywhere, action: .send, tier: .mutate, createdAt: start)
		let preferences = AutomationPreferences(approvalRules: [changes, uploads, sends])
		#expect(preferences.approvalRulesCover([.upload], clientID: client, tier: .mutate, in: here, at: start))
		#expect(preferences.approvalRulesCover([.changes, .send], clientID: client, tier: .mutate, in: here, at: start))
		#expect(!preferences.approvalRulesCover([.pay], clientID: client, tier: .mutate, in: here, at: start))
		#expect(!preferences.approvalRulesCover([.send, .pay], clientID: client, tier: .mutate, in: here, at: start))
		#expect(!preferences.approvalRulesCover([], clientID: client, tier: .mutate, in: here, at: start))
	}

	@Test
	internal func aTabRuleHoldsOnItsSiteAndGoesWithItsTab() {
		let tab = Tab.ID(rawValue: id(30))
		let rule = AutomationApprovalRule(
			id: id(10),
			clientID: client,
			scope: .tab(personal, tab, origin: "https://example.com"),
			action: .upload,
			tier: .mutate,
			createdAt: start
		)
		#expect(rule.isValid)
		#expect(rule.covers(clientID: client, action: .upload, tier: .mutate, in: .init(profileID: personal, tabID: tab, origin: "https://example.com"), at: start))
		#expect(!rule.covers(clientID: client, action: .upload, tier: .mutate, in: .init(profileID: personal, tabID: tab, origin: "https://other.example"), at: start))
		let otherTab = AutomationApprovalContext(profileID: personal, tabID: Tab.ID(rawValue: id(31)), origin: "https://example.com")
		#expect(!rule.covers(clientID: client, action: .upload, tier: .mutate, in: otherTab, at: start))
		#expect(!rule.covers(clientID: client, action: .upload, tier: .mutate, in: .init(profileID: work, tabID: tab, origin: "https://example.com"), at: start))

		var preferences = AutomationPreferences(approvalRules: [rule])
		let next = AutomationApprovalRule(id: id(11), clientID: client, scope: .profile(personal), tier: .mutate, createdAt: start)
		preferences.addApprovalRule(next, openTabs: [tab], now: start)
		expectNoDifference(preferences.approvalRules, [rule, next])
		preferences.addApprovalRule(next, openTabs: [], now: start)
		expectNoDifference(preferences.approvalRules, [next])
	}

	@Test
	internal func rulesFromBeforeKindsReadAsChanges() throws {
		let json = """
		{"id":"\(id(10).uuidString)","clientID":"\(client.uuidString)","scope":{"profile":{"_0":"\(personal.rawValue.uuidString)"}},"tier":"destructive","createdAt":0}
		"""
		let rule = try JSONDecoder().decode(AutomationApprovalRule.self, from: Data(json.utf8))
		expectNoDifference(rule.action, .changes)
		expectNoDifference(rule.tier, .destructive)

		let uploads = AutomationApprovalRule(id: id(11), clientID: client, scope: .everywhere, action: .upload, tier: .mutate, createdAt: start)
		expectNoDifference(try JSONDecoder().decode(AutomationApprovalRule.self, from: JSONEncoder().encode(uploads)), uploads)
	}

	@Test
	internal func anAccessGrantedEventIsVisibleWhateverTheClientReads() {
		let notice = AutomationGrantNotice(sequence: 3, clientID: client, capabilities: [.interact], scope: .everywhere, time: start)
		let events = AutomationEvent.grants([notice], after: 2, firstSequence: 40, time: start)
		expectNoDifference(events.map(\.sequence), [40])
		expectNoDifference(events.first?.grant, notice)
		#expect(notice.agentMessage.contains("page interaction"))
		#expect(notice.agentMessage.contains("fresh operationID"))
	}
}

private func id(_ value: Int) -> UUID {
	UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
}
