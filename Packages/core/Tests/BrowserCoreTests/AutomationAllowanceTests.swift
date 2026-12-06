import BrowserCore
import CustomDump
import Foundation
import Testing

/// What a person allows from a refusal (DEV-1459): classes on one site in one profile, for five
/// minutes or until removed.
internal struct AutomationAllowanceTests {
	private let client: UUID = UUID()
	private let work: Profile.ID = .init(rawValue: UUID())
	private let personal: Profile.ID = .init(rawValue: UUID())
	private let now: Date = Date(timeIntervalSince1970: 1_000)

	@Test
	internal func aSiteIsItsExactHttpsOrigin() {
		expectNoDifference(AutomationAllowance.origin(of: URL(string: "https://WWW.Tripo3D.ai:443/login?next=1#top")), "https://www.tripo3d.ai")
		// As for agent sign-in sites: https on its own port only.
		expectNoDifference(AutomationAllowance.origin(of: URL(string: "https://example.com:8443/a")), nil)
		expectNoDifference(AutomationAllowance.origin(of: URL(string: "http://example.com/")), nil)
		expectNoDifference(AutomationAllowance.origin(of: URL(string: "file:///Users/me/a.html")), nil)
		expectNoDifference(AutomationAllowance.origin(of: URL(string: "about:blank")), nil)
	}

	@Test
	internal func anAllowanceHoldsOnlyForItsClientProfileSiteAndTime() {
		var preferences = AutomationPreferences()
		preferences.allow(
			.init(clientID: client, profileID: work, origin: "https://www.tripo3d.ai", capabilities: [.interact], expiresAt: now.addingTimeInterval(300)),
			now: now
		)
		let site = "https://www.tripo3d.ai"
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: site, at: now), [.interact])
		expectNoDifference(preferences.allowedCapabilities(for: UUID(), in: work, origin: site, at: now), [])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: personal, origin: site, at: now), [])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: "https://example.com", at: now), [])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: nil, at: now), [])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: site, at: now.addingTimeInterval(300)), [])
	}

	@Test
	internal func allowOnceOnACallWithNoPageHoldsInItsProfileOnly() {
		var preferences = AutomationPreferences()
		preferences.allow(
			.init(clientID: client, profileID: work, origin: nil, capabilities: [.browserAdmin], expiresAt: now.addingTimeInterval(300)),
			now: now
		)
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: nil, at: now), [.browserAdmin])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: work, origin: "https://example.com", at: now), [.browserAdmin])
		expectNoDifference(preferences.allowedCapabilities(for: client, in: personal, origin: nil, at: now), [])
	}

	@Test
	internal func allowingAgainFoldsIntoTheSameAllowanceAndDropsEndedOnes() {
		var preferences = AutomationPreferences()
		let site = "https://www.tripo3d.ai"
		preferences.allow(.init(clientID: client, profileID: work, origin: site, capabilities: [.pageContent]), now: now)
		preferences.allow(.init(clientID: client, profileID: work, origin: site, capabilities: [.interact]), now: now)
		preferences.allow(
			.init(clientID: client, profileID: work, origin: "https://example.com", capabilities: [.interact], expiresAt: now),
			now: now
		)
		preferences.allow(.init(clientID: client, profileID: personal, origin: site, capabilities: [.interact]), now: now.addingTimeInterval(1))

		expectNoDifference(preferences.allowances.map(\.capabilities), [[.pageContent, .interact], [.interact]])
		expectNoDifference(preferences.allowances.map(\.profileID), [work, personal])
	}

	@Test
	internal func anAllowanceThisVersionCannotReadIsDroppedAndNeverWidened() throws {
		var preferences = AutomationPreferences(isEnabled: true)
		preferences.allow(.init(clientID: client, profileID: work, origin: "https://www.tripo3d.ai", capabilities: [.interact]), now: now)
		var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences)) as? [String: Any])
		var allowances = try #require(json["allowances"] as? [[String: Any]])

		// A lasting one for a whole profile, and one with a path, never load.
		allowances.append(["clientID": client.uuidString, "profileID": work.rawValue.uuidString, "capabilities": ["interact"]])
		allowances.append(["clientID": client.uuidString, "profileID": work.rawValue.uuidString, "origin": "https://a.com/x", "capabilities": ["interact"]])
		json["allowances"] = allowances
		let decoded = try JSONDecoder().decode(AutomationPreferences.self, from: JSONSerialization.data(withJSONObject: json))
		expectNoDifference(decoded.allowances, preferences.allowances)

		// Security recovery takes them back with every other grant.
		expectNoDifference(decoded.revokingGrants().allowances, [])
	}

	@Test
	internal func aRefusalsMessageNamesWhatRefusedIt() {
		let preset = AutomationDenial(source: .profilePreset, missing: [.interact], preset: .readOnly, profiles: ["Work"])
		#expect(preset.message.contains("Read only preset of the profile “Work”"))
		#expect(preset.message.contains("page interaction"))
		#expect(preset.isAllowable)
		#expect(!AutomationDenial(source: .outOfReach).isAllowable)
		#expect(!AutomationDenial(source: .clientGrant).isAllowable)
	}
}
