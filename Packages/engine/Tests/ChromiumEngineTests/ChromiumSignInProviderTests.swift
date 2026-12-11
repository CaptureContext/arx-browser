import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1487: what `ArxEngineSetSignInProvider`'s handler hears, and the rows it answers with.
@Suite
internal struct ChromiumSignInProviderTests {
	@Test
	internal func anAskDecodesTheSiteFieldAndWhatWasTyped() {
		let username = Data(#"{"type":"ask","site":"idmsa.apple.com","field":"username","typed":"ad"}"#.utf8)
		#expect(ChromiumSignInEvent.decode(username, request: 7) == .ask(request: 7, site: "idmsa.apple.com", field: .username, typed: "ad"))

		// A password field's value never comes, whatever the body says.
		let password = Data(#"{"type":"ask","site":"example.com","field":"password","typed":"secret"}"#.utf8)
		#expect(ChromiumSignInEvent.decode(password, request: 8) == .ask(request: 8, site: "example.com", field: .password, typed: nil))
	}

	/// DEV-1496, DEV-1494: the kinds the engine names once the provider asks about them, never with
	/// what the field holds.
	@Test
	internal func newPasswordAndCodeAsksDecodeWithoutWhatTheFieldHolds() {
		let newPassword = Data(#"{"type":"ask","site":"example.com","field":"newPassword","maxLength":32,"typed":"x"}"#.utf8)
		#expect(ChromiumSignInEvent.decode(newPassword, request: 2) == .ask(request: 2, site: "example.com", field: .newPassword(maxLength: 32), typed: nil))
		let noLimit = Data(#"{"type":"ask","site":"example.com","field":"newPassword"}"#.utf8)
		#expect(ChromiumSignInEvent.decode(noLimit, request: 2) == .ask(request: 2, site: "example.com", field: .newPassword(maxLength: nil), typed: nil))
		let code = Data(#"{"type":"ask","site":"example.com","field":"oneTimeCode","typed":"12"}"#.utf8)
		#expect(ChromiumSignInEvent.decode(code, request: 3) == .ask(request: 3, site: "example.com", field: .oneTimeCode, typed: nil))
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"ask","site":"example.com","field":"creditCard"}"#.utf8), request: 3) == nil)
	}

	@Test
	internal func aFocusedPasswordFieldDecodesItsSite() {
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"focused","site":"accounts.google.com"}"#.utf8), request: 4) == .focused(request: 4, site: "accounts.google.com"))
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"focused"}"#.utf8), request: 4) == nil)
	}

	@Test
	internal func aPickDecodesItsRow() {
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"picked","row":3}"#.utf8), request: 9) == .picked(request: 9, row: 3))
	}

	@Test
	internal func theKeyDecodesItsFieldOrGoes() {
		let shown = Data(#"{"type":"key","state":"shown","x":10,"y":20,"width":300,"height":48,"rtl":false}"#.utf8)
		#expect(ChromiumSignInEvent.decode(shown, request: 5) == .key(request: 5, field: CGRect(x: 10, y: 20, width: 300, height: 48), isRightToLeft: false))
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"hidden"}"#.utf8), request: 5) == .key(request: 5, field: nil, isRightToLeft: false))
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"hidden","reason":"focusChanged"}"#.utf8), request: 5) == .key(request: 5, field: nil, isRightToLeft: false, reason: "focusChanged"))
		// Why a click opened nothing: the engine's name only, never other text.
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"click","reason":"notCurrent"}"#.utf8), request: 5) == .keyClicked(request: 5, reason: "notCurrent"))
		// DEV-1487: how a refresh after pairing went.
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"refresh","reason":"waitsForFocus"}"#.utf8), request: 5) == .refreshed(request: 5, reason: "waitsForFocus"))
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"refresh","reason":"example.com"}"#.utf8), request: 5) == nil)
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"click","reason":"https://example.com"}"#.utf8), request: 5) == nil)
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"hidden","reason":"kim@example.com"}"#.utf8), request: 5) == .key(request: 5, field: nil, isRightToLeft: false))
		// No size, or no state: dropped.
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key","state":"shown","x":1,"y":2,"width":0,"height":4}"#.utf8), request: 5) == nil)
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"key"}"#.utf8), request: 5) == nil)
	}

	@Test
	internal func malformedAsksAreDropped() {
		for body in [
			#"{"type":"ask","field":"username"}"#,
			#"{"type":"ask","site":"","field":"username"}"#,
			#"{"type":"ask","site":"example.com","field":"address"}"#,
			#"{"type":"picked"}"#,
			#"{"type":"gone"}"#,
			#"not json"#,
		] {
			#expect(ChromiumSignInEvent.decode(Data(body.utf8), request: 1) == nil)
		}
		#expect(ChromiumSignInEvent.decode(Data(#"{"type":"picked","row":1}"#.utf8), request: 0) == nil)
	}

	@Test
	internal func rowsEncodeAsTheEngineReadsThem() throws {
		let rows = [ChromiumSignInRow(id: 0, title: "Pair", first: true), ChromiumSignInRow(id: 2, title: "ada@example.com", subtitle: "Apple Passwords")]
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		let json = String(decoding: try encoder.encode(rows), as: UTF8.self)
		#expect(json == #"[{"first":true,"id":0,"title":"Pair"},{"id":2,"subtitle":"Apple Passwords","title":"ada@example.com"}]"#)
	}
}
