import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import CoreGraphics
import Foundation
import Testing

@testable import ChromiumBrowserEngine

@MainActor
internal struct ChromiumAutofillEventTests {
	@Test
	internal func passkeySuggestionsReachTheApp() throws {
		// DEV-558: a passkey for the page's conditional request is listed, not dropped.
		let tab = Tab.ID(rawValue: UUID())
		let native = ChromiumAutofillSuggestions(
			page: 1,
			session: 2,
			product: .password,
			field: CGRect(x: 0, y: 0, width: 200, height: 24),
			isRightToLeft: false,
			selected: nil,
			items: [
				.init(index: 0, kind: .passkey, title: "arx-fixture-user", subtitle: "Passkey"),
				.init(index: 1, kind: .password, title: "arx-fixture-user"),
			]
		)

		let event = ChromiumBrowserEngine.autofillEvent(.shown(native), tab: tab)
		guard case let .shown(suggestions) = event else {
			Issue.record("expected shown")
			return
		}
		#expect(suggestions.tabID == tab)
		#expect(suggestions.items.map(\.kind) == [.passkey, .password])
		#expect(suggestions.items.map(\.id) == [0, 1])
	}
}
