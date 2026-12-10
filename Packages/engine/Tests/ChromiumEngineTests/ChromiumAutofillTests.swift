import CoreGraphics
import Foundation
import Testing

@testable import ChromiumEngine

@MainActor
@Suite
internal struct ChromiumAutofillTests {
	@Test
	internal func shownSuggestionsDecodeWithoutValues() throws {
		let body = Data("""
		{"state":"shown","product":"password","x":12,"y":40.5,"width":200,"height":24,"rtl":false,"selected":3,
		 "items":[{"index":0,"kind":"password","title":"arx-fixture-user","subtitle":"127.0.0.1"},
		          {"index":3,"kind":"managePasswords","title":"Manage passwords…"}]}
		""".utf8)

		let event = try #require(ChromiumAutofill.event(page: 7, session: 9, body: body))
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.page == 7)
		#expect(suggestions.session == 9)
		#expect(suggestions.product == .password)
		#expect(suggestions.field == CGRect(x: 12, y: 40.5, width: 200, height: 24))
		#expect(suggestions.selected == 3)
		#expect(suggestions.items.map(\.kind) == [.password, .managePasswords])
		#expect(suggestions.items[0].subtitle == "127.0.0.1")
		#expect(suggestions.items[1].subtitle == nil)
	}

	@Test
	internal func passkeySuggestionsDecode() throws {
		// DEV-558: a conditional request lists passkeys beside the saved passwords.
		let body = Data("""
		{"state":"shown","product":"password","x":0,"y":0,"width":200,"height":24,"selected":-1,
		 "items":[{"index":0,"kind":"passkey","title":"arx-fixture-user","subtitle":"Passkey"},
		          {"index":1,"kind":"password","title":"arx-fixture-user"}]}
		""".utf8)

		let event = try #require(ChromiumAutofill.event(page: 1, session: 2, body: body))
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.items.map(\.kind) == [.passkey, .password])
		#expect(suggestions.items[0].subtitle == "Passkey")
	}

	@Test
	internal func aWithheldAnotherDeviceDecodes() throws {
		// DEV-1487: the engine says when the request had no security key or phone flow.
		func decode(_ extra: String) throws -> ChromiumAutofillSuggestions? {
			let body = Data("""
			{"state":"shown","product":"password","x":0,"y":0,"width":200,"height":24,"selected":-1\(extra),
			 "items":[{"index":0,"kind":"passkey","title":"kim"},{"index":1,"kind":"managePasswords","title":"Manage Passwords"}]}
			""".utf8)
			guard case let .shown(suggestions) = try #require(ChromiumAutofill.event(page: 1, session: 2, body: body)) else { return nil }
			return suggestions
		}
		#expect(try decode(#","withheld":"anotherDevice""#)?.anotherDeviceWithheld == true)
		#expect(try decode("")?.anotherDeviceWithheld == false)
		#expect(try decode("")?.items.map(\.kind) == [.passkey, .managePasswords])
	}

	@Test
	internal func aPasskeysStoreDecodes() throws {
		// DEV-1487: the engine names where a passkey is kept, from Chromium's record of it.
		let body = Data("""
		{"state":"shown","product":"password","x":0,"y":0,"width":200,"height":24,"selected":-1,
		 "items":[{"index":0,"kind":"passkey","title":"kim","subtitle":"Apple Passwords","store":"applePasswords"},
		          {"index":1,"kind":"passkey","title":"kim","store":"profile"},
		          {"index":2,"kind":"passkey","title":"kim","store":"somethingNew"},
		          {"index":3,"kind":"passkey","title":"kim"}]}
		""".utf8)

		let event = try #require(ChromiumAutofill.event(page: 1, session: 2, body: body))
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.items.map(\.store) == ["applePasswords", "profile", "somethingNew", nil])
	}

	@Test
	internal func sourceAndBackRowsDecode() throws {
		// DEV-1487: a list grouped by source sends its sources and the row back with indices past
		// any native one.
		let body = Data("""
		{"state":"shown","product":"password","x":0,"y":0,"width":200,"height":24,"selected":65536,"grouped":true,
		 "items":[{"index":65536,"kind":"source","title":"","source":"applePasswords","count":2},
		          {"index":65791,"kind":"back","title":"","source":"saved","count":1},
		          {"index":3,"kind":"managePasswords","title":"Manage passwords…"}]}
		""".utf8)

		let event = try #require(ChromiumAutofill.event(page: 1, session: 2, body: body))
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.items.map(\.kind) == [.source, .back, .managePasswords])
		#expect(suggestions.isGrouped)
		#expect(suggestions.items[0].source == .applePasswords)
		#expect(suggestions.items[0].count == 2)
		#expect(suggestions.items[1].source == .saved)
		#expect(suggestions.items[2].source == nil)
		#expect(suggestions.selected == 65_536)
	}

	@Test
	internal func aSelectionOutsideTheItemsIsNone() throws {
		let body = Data("""
		{"state":"shown","product":"card","x":0,"y":0,"width":1,"height":1,"selected":5,
		 "items":[{"index":0,"kind":"card","title":"Visa ••••1111"}]}
		""".utf8)

		let event = try #require(ChromiumAutofill.event(page: 1, session: 1, body: body))
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.selected == nil)
	}

	@Test
	internal func hiddenCarriesTheSettingsListToOpen() {
		let hidden = ChromiumAutofill.event(page: 2, session: 4, body: Data(#"{"state":"hidden","open":"addresses"}"#.utf8))
		#expect(hidden == .hidden(page: 2, session: 4, open: .addresses))
		let plain = ChromiumAutofill.event(page: 2, session: 4, body: Data(#"{"state":"hidden"}"#.utf8))
		#expect(plain == .hidden(page: 2, session: 4, open: nil))
	}

	@Test
	internal func hiddenNamesWhyForDiagnostics() {
		let hidden = ChromiumAutofill.event(page: 2, session: 4, body: Data(#"{"state":"hidden","reason":"noSuggestions"}"#.utf8))
		#expect(hidden == .hidden(page: 2, session: 4, open: nil, reason: "noSuggestions"))
		let odd = ChromiumAutofill.event(page: 2, session: 4, body: Data(#"{"state":"hidden","reason":"no such\nthing"}"#.utf8))
		#expect(odd == .hidden(page: 2, session: 4, open: nil, reason: nil))
	}

	@Test
	internal func malformedOrEmptySuggestionsAreDropped() {
		let empty = Data(#"{"state":"shown","x":0,"y":0,"width":1,"height":1,"items":[]}"#.utf8)
		#expect(ChromiumAutofill.event(page: 1, session: 1, body: empty) == nil)
		let unbounded = Data(#"{"state":"shown","x":0,"y":0,"width":-1,"height":1,"items":[{"index":0,"kind":"text","title":"a"}]}"#.utf8)
		#expect(ChromiumAutofill.event(page: 1, session: 1, body: unbounded) == nil)
		#expect(ChromiumAutofill.event(page: 1, session: 1, body: Data(#"{"state":"later"}"#.utf8)) == nil)
		withKnownIssue("A malformed reply from the bridge is reported") {
			#expect(ChromiumAutofill.event(page: 1, session: 1, body: Data("not json".utf8)) == nil)
		}
	}

	@Test
	internal func olderEnginesHaveNoAutofill() {
		let runtime = ChromiumRuntime(api: .init())
		#expect(!runtime.supportsAutofill)
		#expect(!runtime.autofill.isAvailable)
	}
}

@MainActor
@Suite
internal struct ChromiumAutofillDataTests {
	@Test
	internal func listingDecodesAddressesAndMaskedCards() throws {
		let body = Data("""
		{"addresses":[{"id":"a1","name":"Arx Fixture","organization":"","street":"1 Loop Rd","city":"Cupertino",
		  "state":"CA","zip":"95014","country":"US","phone":"","email":"fixture@arx.test"}],
		 "cards":[{"id":"c1","name":"Arx Fixture","network":"visa","lastFour":"1111","month":4,"year":2031,"nickname":""}]}
		""".utf8)

		let listing = try ChromiumAutofillData.listing(body)
		#expect(listing.addresses.map(\.id) == ["a1"])
		#expect(listing.addresses[0].country == "US")
		#expect(listing.cards == [.init(id: "c1", name: "Arx Fixture", network: "visa", lastFour: "1111", month: 4, year: 2031, nickname: "")])
	}

	@Test
	internal func malformedListingsAreUnavailable() {
		withKnownIssue("A malformed reply from the bridge is reported") {
			#expect(throws: ChromiumAutofillDataFailure.unavailable) {
				try ChromiumAutofillData.listing(Data(#"{"addresses":"no"}"#.utf8))
			}
		}
	}

	@Test
	internal func olderEnginesHaveNoAutofillData() async {
		let runtime = ChromiumRuntime(api: .init())
		#expect(!runtime.supportsAutofillData)
		await #expect(throws: ChromiumAutofillDataFailure.unavailable) {
			_ = try await runtime.autofillListing(profile: nil)
		}
	}
}
