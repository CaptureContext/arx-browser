import CustomDump
import Foundation
import Testing
@testable import BrowserCore

/// Agent permission presets (DEV-1421).
internal struct AutomationPresetTests {
	private static let reading: Set<AutomationCapability> = [.read, .screenshots, .pageContent]
	private static let acting: Set<AutomationCapability> = reading.union([.interact, .organize, .downloads, .signIn])
	private static let everything: Set<AutomationCapability> = acting.union([.history, .browserAdmin, .files, .saveFiles, .recording])
	private static let developer: Set<AutomationCapability> = [.devtools, .networkDetails, .script]

	@Test
	internal func eachPresetHasItsClassesAndPolicy() {
		expectNoDifference(AutomationPreset.allCases, [.readOnly, .askFirst, .standard, .extensive, .full])
		expectNoDifference(AutomationPreset.default, .standard)

		let expected: [AutomationPreset: (Set<AutomationCapability>, AutomationApprovalPolicy)] = [
			.readOnly: (Self.reading, .alwaysAsk),
			.askFirst: (Self.acting, .alwaysAsk),
			.standard: (Self.acting, .destructiveOnly),
			.extensive: (Self.everything, .destructiveOnly),
			.full: (Self.everything, .never),
		]
		for preset in AutomationPreset.allCases {
			expectNoDifference(preset.capabilities(developerMode: false), expected[preset]?.0, "\(preset)")
			expectNoDifference(preset.approvalPolicy, expected[preset]?.1, "\(preset)")
			expectNoDifference(
				preset.grant(developerMode: false),
				.init(capabilities: preset.capabilities(developerMode: false), approvalPolicy: preset.approvalPolicy)
			)
		}
	}

	@Test
	internal func theDeveloperClassesComeOnlyWithDeveloperModeAndOnlyInExtensiveAndFull() {
		expectNoDifference(AutomationPreset.developerCapabilities, Self.developer)
		for preset in [AutomationPreset.readOnly, .askFirst, .standard] {
			expectNoDifference(
				preset.capabilities(developerMode: true),
				preset.capabilities(developerMode: false),
				"\(preset)"
			)
		}
		for preset in [AutomationPreset.extensive, .full] {
			expectNoDifference(preset.capabilities(developerMode: true), Self.everything.union(Self.developer), "\(preset)")
			#expect(preset.capabilities(developerMode: false).isDisjoint(with: Self.developer), "\(preset)")
		}
	}

	@Test
	internal func eachPresetAllowsWhatTheOneBeforeItDoesAndAsksNoMoreOften() {
		let tiers: [AutomationRiskTier] = [.read, .mutate, .destructive, .consequential]
		for (careful, wide) in zip(AutomationPreset.allCases, AutomationPreset.allCases.dropFirst()) {
			#expect(careful < wide)
			for developerMode in [false, true] {
				#expect(
					careful.capabilities(developerMode: developerMode)
						.isSubset(of: wide.capabilities(developerMode: developerMode)),
					"\(careful) \(wide)"
				)
			}
			for tier in tiers where careful.approvalPolicy.skipsApproval(for: tier) {
				#expect(wide.approvalPolicy.skipsApproval(for: tier), "\(careful) \(wide) \(tier)")
			}
		}
	}

	@Test(arguments: AutomationPreset.allCases)
	internal func noPresetSkipsApprovalForAConsequentialAction(preset: AutomationPreset) {
		#expect(!preset.approvalPolicy.skipsApproval(for: .consequential))

		let client = Self.client(following: false, preset.grant(developerMode: true))
		let press = AutomationOperation.click(Self.target)
		let payment = AutomationConsequence(kind: .pay)
		let skips: Bool = client.skipsApproval(for: press, consequence: payment)
		expectNoDifference(skips, false)

		// The same press without a consequence follows the preset's policy.
		expectNoDifference(client.skipsApproval(for: press), preset >= .standard)
	}

	@Test(arguments: AutomationPreset.allCases)
	internal func everyUploadAsksUnderEveryPreset(preset: AutomationPreset) {
		let upload = AutomationOperation.form(.init(
			target: Self.target,
			kind: .upload,
			value: "",
			values: ["/tmp/arx-fixture.txt"]
		))
		#expect(upload.alwaysAsks)

		// Only Extensive and Full may upload at all.
		let grant = preset.grant(developerMode: true)
		expectNoDifference(upload.requiredCapabilities.isSubset(of: grant.capabilities), preset >= .extensive)
	}

	@Test
	internal func aStoredGrantMatchesItsPresetOrIsCustom() {
		for developerMode in [false, true] {
			for preset in AutomationPreset.allCases {
				let grant = preset.grant(developerMode: developerMode)
				expectNoDifference(
					AutomationPreset.matching(
						capabilities: grant.capabilities,
						approvalPolicy: grant.approvalPolicy,
						developerMode: developerMode
					),
					preset,
					"\(preset) \(developerMode)"
				)
			}
		}

		func match(
			_ capabilities: Set<AutomationCapability>,
			_ policy: AutomationApprovalPolicy,
			developerMode: Bool = false
		) -> AutomationPreset? {
			AutomationPreset.matching(capabilities: capabilities, approvalPolicy: policy, developerMode: developerMode)
		}

		// One class more or less, or a policy no preset pairs with the classes, is Custom.
		expectNoDifference(match(Self.acting.union([.history]), .destructiveOnly), nil)
		expectNoDifference(match(Self.acting.subtracting([.signIn]), .destructiveOnly), nil)
		expectNoDifference(match(Self.acting, .never), nil)
		expectNoDifference(match(Self.everything, .alwaysAsk), nil)
		expectNoDifference(match([], .alwaysAsk), nil)

		// A policy decides nothing for reads, so Read only matches on its classes.
		expectNoDifference(match(Self.reading, .never), .readOnly)

		// A developer class kept from when developer mode was on is not what the preset holds now.
		expectNoDifference(match(Self.everything.union(Self.developer), .never), nil)
		expectNoDifference(match(Self.everything, .never, developerMode: true), nil)
	}

	@Test
	internal func aProfilesOwnPresetReplacesTheOneForAllProfiles() {
		var preferences = AutomationPreferences(preset: .extensive)
		expectNoDifference(preferences.presetOverride(for: Self.work), nil)
		expectNoDifference(preferences.preset(for: Self.work), .extensive)

		preferences.setPresetOverride(.readOnly, for: Self.work)
		expectNoDifference(preferences.preset(for: Self.work), .readOnly)
		expectNoDifference(preferences.preset(for: Self.personal), .extensive)

		preferences.setPresetOverride(.full, for: Self.work)
		expectNoDifference(preferences.profilePresets, [.init(profileID: Self.work, preset: .full)])

		preferences.setPresetOverride(nil, for: Self.work)
		expectNoDifference(preferences.profilePresets, [])
		expectNoDifference(preferences.preset(for: Self.work), .extensive)
	}

	@Test
	internal func aFollowerStoresTheWidestPresetAndGetsEachProfilesOwn() {
		var preferences = AutomationPreferences(preset: .full)
		preferences.setPresetOverride(.readOnly, for: Self.work)
		let space = Space.ID(rawValue: id(20))
		let tab = Tab.ID(rawValue: id(21))

		expectNoDifference(preferences.widestPreset(reaching: []), nil)
		expectNoDifference(preferences.presetGrant(following: [], developerMode: true), .none)
		expectNoDifference(preferences.widestPreset(reaching: [.profile(Self.personal)]), .full)
		expectNoDifference(preferences.widestPreset(reaching: [.space(space, profileID: Self.work)]), .readOnly)

		// Stored: what it may do somewhere. In a profile: that profile's preset, at the same time.
		let both: [AutomationScope] = [.profile(Self.personal), .tab(tab, profileID: Self.work, location: .space(space))]
		expectNoDifference(preferences.widestPreset(reaching: both), .full)
		let follower = Self.client(following: true, AutomationPreset.full.grant(developerMode: false), scopes: both)
		expectNoDifference(
			preferences.grant(of: follower, in: [Self.personal], developerMode: false),
			AutomationPreset.full.grant(developerMode: false)
		)
		expectNoDifference(
			preferences.grant(of: follower, in: [Self.work], developerMode: false),
			AutomationPreset.readOnly.grant(developerMode: false)
		)

		// Something that touches both, and something that names no profile, must fit both.
		let careful = AutomationPreset.readOnly.grant(developerMode: false)
		expectNoDifference(preferences.grant(of: follower, in: [Self.personal, Self.work], developerMode: false), careful)
		expectNoDifference(preferences.grant(of: follower, in: [], developerMode: false), careful)

		// The checks see the same client, holding that grant.
		let seen = preferences.client(follower, in: [Self.work], developerMode: false)
		expectNoDifference(seen.capabilities, Self.reading)
		expectNoDifference(seen.approvalPolicy, .alwaysAsk)
		expectNoDifference(seen.scopes, follower.scopes)
		expectNoDifference(seen.grantRevision, follower.grantRevision)
		expectNoDifference(seen.id, follower.id)
	}

	@Test
	internal func aProfilesOwnPresetCapsAGrantSetByHand() {
		expectNoDifference(AutomationPreset.handMadeGrantCeiling, .profilesOwnPreset)
		var preferences = AutomationPreferences(preset: .readOnly)
		preferences.setPresetOverride(.askFirst, for: Self.work)
		let own = AutomationPresetGrant(capabilities: Self.acting.union([.history, .script]), approvalPolicy: .never)
		let custom = Self.client(following: false, own, scopes: [.profile(Self.personal), .profile(Self.work)])

		// Personal has no preset of its own: the one for all profiles is what followers get, not
		// a ceiling, so a grant made by hand is what the person set.
		expectNoDifference(preferences.handMadeCeiling(for: Self.personal), nil)
		expectNoDifference(preferences.grant(of: custom, in: [Self.personal], developerMode: false), own)

		// Work's own Ask first: the classes both hold, and the more careful policy.
		expectNoDifference(preferences.handMadeCeiling(for: Self.work), .askFirst)
		expectNoDifference(
			preferences.grant(of: custom, in: [Self.work], developerMode: true),
			.init(capabilities: Self.acting, approvalPolicy: .alwaysAsk)
		)

		// What names no profile, or both, fits the careful one.
		expectNoDifference(
			preferences.grant(of: custom, in: [], developerMode: true),
			.init(capabilities: Self.acting, approvalPolicy: .alwaysAsk)
		)

		// A careful grant is never widened by a wide preset.
		preferences.setPresetOverride(.full, for: Self.personal)
		let careful = Self.client(
			following: false,
			.init(capabilities: [.read], approvalPolicy: .alwaysAsk),
			scopes: [.profile(Self.personal)]
		)
		expectNoDifference(
			preferences.grant(of: careful, in: [Self.personal], developerMode: true),
			.init(capabilities: [.read], approvalPolicy: .alwaysAsk)
		)

		// Full's ceiling holds the developer classes whatever developer mode is: while it is off,
		// developer mode's own check refuses them (`developerModeRequired`), not the profile.
		expectNoDifference(preferences.grant(of: custom, in: [Self.personal], developerMode: false), own)
		expectNoDifference(preferences.grant(of: custom, in: [Self.personal], developerMode: true), own)

		// The stored grant stays what was set by hand, and the row names where it is capped.
		expectNoDifference(custom.capabilities, own.capabilities)
		expectNoDifference(
			preferences.cappingProfiles(of: custom, among: [Self.personal, Self.work], developerMode: true),
			[.init(profileID: Self.work, preset: .askFirst)]
		)
		expectNoDifference(
			preferences.cappingProfiles(of: careful, among: [Self.personal, Self.work], developerMode: true),
			[]
		)

		// Without a scope there is no profile to cap it, and nothing it can reach either.
		let unscoped = Self.client(following: false, own)
		expectNoDifference(preferences.grant(of: unscoped, in: [], developerMode: true), own)
	}

	@Test
	internal func theMoreCarefulPolicyWins() {
		let order: [AutomationApprovalPolicy] = [.alwaysAsk, .destructiveOnly, .never]
		for (index, careful) in order.enumerated() {
			for wide in order[index...] {
				expectNoDifference(careful.moreCareful(than: wide), careful)
				expectNoDifference(wide.moreCareful(than: careful), careful)
			}
		}
	}

	@Test(arguments: AutomationApprovalPolicy.allCases, AutomationPreset.allCases)
	internal func noProfileEverSkipsApprovalForAConsequentialAction(
		own: AutomationApprovalPolicy,
		ceiling: AutomationPreset
	) {
		var preferences = AutomationPreferences(preset: .full)
		preferences.setPresetOverride(ceiling, for: Self.work)
		let custom = Self.client(
			following: false,
			.init(capabilities: Set(AutomationCapability.allCases), approvalPolicy: own),
			scopes: [.profile(Self.work)]
		)
		let seen = preferences.client(custom, in: [Self.work], developerMode: true)
		let payment = AutomationConsequence(kind: .pay)
		let skips: Bool = seen.skipsApproval(for: .click(Self.target), consequence: payment)
		expectNoDifference(skips, false)

		// Nor does a ceiling ever make a client ask less often than its own policy.
		for tier in [AutomationRiskTier.mutate, .destructive] where !own.skipsApproval(for: tier) {
			#expect(!seen.approvalPolicy.skipsApproval(for: tier), "\(own) \(ceiling) \(tier)")
		}
	}

	@Test
	internal func toolsAreListedWhenSomeReachedProfileAllowsThem() {
		var preferences = AutomationPreferences(preset: .full)
		preferences.setPresetOverride(.standard, for: Self.personal)
		preferences.setPresetOverride(.readOnly, for: Self.work)
		let own = AutomationPresetGrant(capabilities: Set(AutomationCapability.allCases), approvalPolicy: .never)
		let custom = Self.client(following: false, own, scopes: [.profile(Self.personal), .profile(Self.work)])

		// Standard in one profile is enough to list its tools; nothing lists history or files.
		expectNoDifference(Set(preferences.grantSummary(for: custom).capabilities), Self.acting)
		expectNoDifference(preferences.grantSummary(for: custom).approvalPolicy, .never)

		let workOnly = Self.client(following: false, own, scopes: [.profile(Self.work)])
		expectNoDifference(Set(preferences.grantSummary(for: workOnly).capabilities), Self.reading)

		// A profile with no preset of its own doesn't cap a grant set by hand, so all of it lists.
		preferences.setPresetOverride(nil, for: Self.personal)
		expectNoDifference(Set(preferences.grantSummary(for: custom).capabilities), own.capabilities)
		preferences.setPresetOverride(.standard, for: Self.personal)

		// A follower's stored grant is already the widest.
		let follower = Self.client(
			following: true,
			AutomationPreset.standard.grant(developerMode: false),
			scopes: [.profile(Self.personal), .profile(Self.work)]
		)
		expectNoDifference(Set(preferences.grantSummary(for: follower).capabilities), Self.acting)
	}

	@Test
	internal func allProfilesHoldsEveryProfileAndOnesCreatedLater() {
		let everywhere = AutomationClient(
			id: id(1),
			name: "Trusted",
			credentialDigest: String(repeating: "b", count: 64),
			scopes: [.profile(Self.personal)],
			capabilities: [],
			grantRevision: id(101),
			followsPresets: true,
			reachesAllProfiles: true
		)
		let single = Self.client(2, following: true, .none, scopes: [.profile(Self.personal)])
		let preferences = AutomationPreferences(clients: [everywhere, single], preset: .full)

		let unchanged = preferences.reachingAllProfiles([Self.personal], makeID: { id(90) })
		expectNoDifference(unchanged, preferences)

		// Work is created later: only the client given all profiles reaches it.
		let later = preferences.reachingAllProfiles([Self.personal, Self.work], makeID: { id(90) })
		expectNoDifference(later.clients[0].scopes, [.profile(Self.personal), .profile(Self.work)])
		expectNoDifference(later.clients[0].grantRevision, id(90))
		expectNoDifference(later.clients[1], single)

		// Space and tab scopes a whole profile covers are dropped, so 128 scopes stay 128 at most.
		let space = Space.ID(rawValue: id(20))
		let tabs: [AutomationScope] = (0 ..< 127).map {
			.tab(.init(rawValue: id(1_000 + $0)), profileID: Self.personal, location: .space(space))
		}
		let other: AutomationScope = .space(.init(rawValue: id(21)), profileID: .init(rawValue: id(12)))
		expectNoDifference(
			(tabs + [other]).reachingAllProfiles([Self.personal, Self.work]),
			[other, .profile(Self.personal), .profile(Self.work)]
		)

		// A follower is behind when it stores something other than what the presets give.
		let stale = Self.client(3, following: true, .none, scopes: [.profile(Self.personal)])
		#expect(preferences.needsPresetReconciliation(of: stale, profiles: [Self.personal], developerMode: false))
		#expect(!later.applyingPresets(developerMode: false).needsPresetReconciliation(
			of: later.applyingPresets(developerMode: false).clients[0],
			profiles: [Self.personal, Self.work],
			developerMode: false
		))
		#expect(preferences.needsPresetReconciliation(of: everywhere, profiles: [Self.personal, Self.work], developerMode: false))

		// The flag round-trips, is written only when on, and recovery clears it.
		let data = try? JSONEncoder().encode(everywhere)
		expectNoDifference(data.flatMap { try? JSONDecoder().decode(AutomationClient.self, from: $0) }, everywhere)
		let plain = (try? JSONEncoder().encode(single)).map { String(decoding: $0, as: UTF8.self) } ?? ""
		#expect(!plain.contains("reachesAllProfiles"))
		#expect(!later.revokingGrants(makeID: { id(91) }).clients[0].reachesAllProfiles)
	}

	@Test
	internal func anOperationNamesWhatItActsOnAndWhereItPutsIt() {
		let revision = String(repeating: "a", count: 64)
		let move = AutomationOperation.command(.init(
			operationID: id(1),
			action: .moveTab,
			targetID: id(2),
			expectedRevision: revision,
			destinationID: id(3),
			destinationRevision: revision
		))
		expectNoDifference(move.namedItemIDs, [id(2), id(3)])
		expectNoDifference(AutomationOperation.click(Self.target).namedItemIDs, [id(31)])

		// A new profile is in none of the existing ones, whichever it names: app-wide.
		let create = AutomationOperation.command(.init(
			operationID: id(1),
			action: .createProfile,
			targetID: id(2),
			expectedRevision: revision,
			name: "New"
		))
		expectNoDifference(create.namedItemIDs, [])
		expectNoDifference(AutomationOperation.inventory(cursor: nil, limit: 1).namedItemIDs, [])
		expectNoDifference(AutomationOperation.data(.init(kind: .history)).namedItemIDs, [])
		expectNoDifference(
			AutomationOperation.settings(.init(.read(.extensions, profileID: id(4)))).namedItemIDs,
			[id(4)]
		)
		expectNoDifference(AutomationOperation.settings(.init(.read(.preferences, profileID: nil))).namedItemIDs, [])
	}

	@Test
	internal func applyingPresetsChangesOnlyTheClientsThatFollowThem() {
		let handMade = Self.client(
			1,
			following: false,
			.init(capabilities: [.read, .history], approvalPolicy: .never),
			scopes: [.profile(Self.personal)]
		)
		let following = Self.client(2, following: true, .none, scopes: [.profile(Self.personal)])
		let unscoped = Self.client(3, following: true, .none)
		var preferences = AutomationPreferences(clients: [handMade, following, unscoped], preset: .standard)

		var applied = preferences.applyingPresets(developerMode: false, makeID: { id(90) })
		expectNoDifference(applied.clients[0], handMade)
		expectNoDifference(applied.clients[1].capabilities, Self.acting)
		expectNoDifference(applied.clients[1].approvalPolicy, .destructiveOnly)
		expectNoDifference(applied.clients[1].grantRevision, id(90))

		// Without a scope a client holds nothing, as a new client did before presets.
		expectNoDifference(applied.clients[2], unscoped)

		// Nothing to change the second time: no new revision, so nothing in flight is dropped.
		expectNoDifference(applied.applyingPresets(developerMode: false, makeID: { id(91) }), applied)

		// Widening the preset for all profiles widens only the follower.
		preferences = applied
		preferences.preset = .full
		applied = preferences.applyingPresets(developerMode: false, makeID: { id(92) })
		expectNoDifference(applied.clients[0], handMade)
		expectNoDifference(applied.clients[1].capabilities, Self.everything)
		expectNoDifference(applied.clients[1].approvalPolicy, .never)
	}

	@Test
	internal func developerModeAddsAndRemovesTheDeveloperClassesOfFollowersOnly() {
		let handMade = Self.client(
			1,
			following: false,
			.init(capabilities: Self.everything.union(Self.developer), approvalPolicy: .never),
			scopes: [.profile(Self.personal)]
		)
		let following = Self.client(2, following: true, .none, scopes: [.profile(Self.personal)])
		let standard = Self.client(3, following: true, .none, scopes: [.profile(Self.work)])
		var preferences = AutomationPreferences(clients: [handMade, following, standard], preset: .extensive)
		preferences.setPresetOverride(.standard, for: Self.work)

		let on = preferences.applyingPresets(developerMode: true, makeID: { id(90) })
		expectNoDifference(on.clients[0], handMade)
		expectNoDifference(on.clients[1].capabilities, Self.everything.union(Self.developer))
		expectNoDifference(on.clients[2].capabilities, Self.acting)

		let off = on.applyingPresets(developerMode: false, makeID: { id(91) })
		expectNoDifference(off.clients[0], handMade)
		expectNoDifference(off.clients[1].capabilities, Self.everything)
		expectNoDifference(off.clients[1].grantRevision, id(91))

		// Standard holds no developer class, so its follower keeps its revision.
		expectNoDifference(off.clients[2], on.clients[2])
	}

	@Test
	internal func aClientSavedBeforePresetsHoldsAHandMadeGrant() throws {
		let object: [String: Any] = [
			"id": id(1).uuidString,
			"name": "Agent",
			"credentialDigest": String(repeating: "a", count: 64),
			"scopes": [Any](),
			"capabilities": ["read", "history"],
			"approvalPolicy": "never",
			"grantRevision": id(2).uuidString,
		]
		let data = try JSONSerialization.data(withJSONObject: object)
		let client = try JSONDecoder().decode(AutomationClient.self, from: data)
		#expect(!client.followsPresets)

		// A hand-made grant is written as it was, and a follower round-trips.
		#expect(!String(decoding: try JSONEncoder().encode(client), as: UTF8.self).contains("followsPresets"))
		var follower = client
		follower.followsPresets = true
		expectNoDifference(
			try JSONDecoder().decode(AutomationClient.self, from: JSONEncoder().encode(follower)),
			follower
		)
	}

	@Test
	internal func preferencesSavedBeforePresetsUseStandardAndUnknownPresetsAreNeverWider() throws {
		func decode(_ extra: [String: Any]) throws -> AutomationPreferences {
			var object: [String: Any] = ["isEnabled": true, "clients": [Any]()]
			for (key, value) in extra { object[key] = value }
			return try JSONDecoder().decode(
				AutomationPreferences.self,
				from: JSONSerialization.data(withJSONObject: object)
			)
		}

		let saved = try decode([:])
		expectNoDifference(saved.preset, .standard)
		expectNoDifference(saved.profilePresets, [])

		let later = try decode([
			"preset": "everythingAndMore",
			"profilePresets": [
				["profileID": Self.work.rawValue.uuidString, "preset": "everythingAndMore"],
				["profileID": Self.personal.rawValue.uuidString, "preset": "readOnly"],
			],
		])
		expectNoDifference(later.preset, .standard)
		expectNoDifference(later.profilePresets, [.init(profileID: Self.personal, preset: .readOnly)])

		var preferences = AutomationPreferences(preset: .full)
		preferences.setPresetOverride(.askFirst, for: Self.work)
		expectNoDifference(
			try JSONDecoder().decode(AutomationPreferences.self, from: JSONEncoder().encode(preferences)),
			preferences
		)
		try preferences.validate()
	}

	@Test
	internal func recoveryTakesAClientOffThePresets() {
		let preferences = AutomationPreferences(
			clients: [
				Self.client(
					1,
					following: true,
					AutomationPreset.full.grant(developerMode: true),
					scopes: [.profile(Self.personal)]
				),
			],
			preset: .full
		)
		let revoked = preferences.revokingGrants(makeID: { id(9) })
		#expect(!revoked.clients[0].followsPresets)

		// So applying the presets afterwards gives nothing back.
		expectNoDifference(revoked.applyingPresets(developerMode: true, makeID: { id(10) }), revoked)
	}

	/// Developer mode is its own check: with it off, a developer class that a profile's own
	/// Full allows stays in the client's grant there, so the call answers
	/// `developerModeRequired`, not `deniedByProfile`. A Standard profile still takes it away.
	@Test
	internal func aProfilesCeilingLeavesDeveloperModeToItsOwnCheck() {
		let handMade = Self.client(
			1,
			following: false,
			AutomationPreset.full.grant(developerMode: true),
			scopes: [.profile(Self.personal), .profile(Self.work)]
		)
		var preferences = AutomationPreferences(clients: [handMade], preset: .standard)
		preferences.setPresetOverride(.full, for: Self.personal)
		preferences.setPresetOverride(.standard, for: Self.work)

		let personal = preferences.grant(of: handMade, in: [Self.personal], developerMode: false)
		#expect(personal.capabilities.isSuperset(of: AutomationPreset.developerCapabilities))
		expectNoDifference(preferences.cappingProfiles(of: handMade, among: [Self.personal], developerMode: false), [])

		let work = preferences.grant(of: handMade, in: [Self.work], developerMode: false)
		#expect(work.capabilities.isDisjoint(with: AutomationPreset.developerCapabilities))
		#expect(
			preferences.widestGrant(of: handMade, developerMode: false).capabilities
				.isSuperset(of: AutomationPreset.developerCapabilities)
		)
	}

	/// Preferences an earlier version saved move to per-profile presets without widening anyone:
	/// a follower that would gain in a less careful profile keeps exactly what it held, as its
	/// own access; one that wouldn't keeps following. Fresh preferences never migrate.
	@Test
	internal func updatingFromAnEarlierVersionWidensNoClient() throws {
		// Saved by a version where a follower held the most careful preset it reached.
		var saved = AutomationPreferences(
			clients: [
				Self.client(1, following: true, AutomationPreset.readOnly.grant(developerMode: false), scopes: [.profile(Self.personal), .profile(Self.work)]),
				Self.client(2, following: true, AutomationPreset.full.grant(developerMode: false), scopes: [.profile(Self.personal)]),
				Self.client(3, following: false, AutomationPreset.full.grant(developerMode: false), scopes: [.profile(Self.work)]),
			],
			preset: .full
		)
		saved.setPresetOverride(.readOnly, for: Self.work)
		var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
		object["presetsApplyPerProfile"] = nil
		let decoded = try JSONDecoder().decode(AutomationPreferences.self, from: JSONSerialization.data(withJSONObject: object))
		#expect(!decoded.presetsApplyPerProfile)

		let (migrated, kept) = decoded.migratingToPerProfilePresets(developerMode: false)
		expectNoDifference(kept, [id(1)])
		#expect(migrated.presetsApplyPerProfile)

		// The first keeps Read only everywhere, as its own; the others are as they were.
		#expect(!migrated.clients[0].followsPresets)
		expectNoDifference(migrated.clients[0].capabilities, decoded.clients[0].capabilities)
		expectNoDifference(migrated.clients[0].grantRevision, decoded.clients[0].grantRevision)
		for profile in [Self.personal, Self.work] {
			expectNoDifference(
				migrated.grant(of: migrated.clients[0], in: [profile], developerMode: false),
				AutomationPreset.readOnly.grant(developerMode: false)
			)
		}
		expectNoDifference(Array(migrated.clients[1...]), Array(decoded.clients[1...]))

		// Once only, and never for preferences this version made.
		expectNoDifference(migrated.migratingToPerProfilePresets(developerMode: false).preferences, migrated)
		#expect(AutomationPreferences().presetsApplyPerProfile)
		#expect(try JSONDecoder().decode(AutomationPreferences.self, from: JSONEncoder().encode(migrated)).presetsApplyPerProfile)
	}

	private static let work: Profile.ID = .init(rawValue: id(10))
	private static let personal: Profile.ID = .init(rawValue: id(11))

	private static let target: AutomationClickRequest = .init(
		operationID: id(30),
		targetID: id(31),
		expectedRevision: String(repeating: "a", count: 64),
		snapshotID: "snapshot",
		reference: "opaque"
	)

	private static func client(
		_ number: Int = 1,
		following: Bool,
		_ grant: AutomationPresetGrant,
		scopes: [AutomationScope] = []
	) -> AutomationClient {
		.init(
			id: id(number),
			name: "Agent \(number)",
			credentialDigest: String(repeating: "b", count: 64),
			scopes: scopes,
			capabilities: grant.capabilities,
			approvalPolicy: grant.approvalPolicy,
			grantRevision: id(100 + number),
			followsPresets: following
		)
	}
}

private func id(_ value: Int) -> UUID {
	UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
}
