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
	internal func malformedAsksAreDropped() {
		for body in [
			#"{"type":"ask","field":"username"}"#,
			#"{"type":"ask","site":"","field":"username"}"#,
			#"{"type":"ask","site":"example.com","field":"newPassword"}"#,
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
