@testable import AppFeature
import AppUI
import BrowserEngineClient
import CoreGraphics
import Testing

/// The autofill list draws every kind as the passkey row: a symbol, the title and a second line
/// naming where the suggestion comes from.
@MainActor
@Suite
internal struct AutofillSuggestionRowTests {
	@Test
	internal func aSavedPasswordNamesWhereItsSaved() {
		let row = AutofillRowContent(.init(id: 1, kind: .password, title: "kim@example.com"))
		#expect(row.symbol == "key.fill")
		#expect(row.title == "kim@example.com")
		#expect(row.subtitle == String.localized(.appUI.autofill.savedInArx))

		let blank = AutofillRowContent(.init(id: 1, kind: .password, title: "kim", subtitle: "  "))
		#expect(blank.subtitle == String.localized(.appUI.autofill.savedInArx))
	}

	@Test
	internal func aSecondLineFromTheEngineStays() {
		let password = AutofillRowContent(.init(id: 1, kind: .password, title: "kim", subtitle: "accounts.example.com"))
		#expect(password.subtitle == "accounts.example.com")
		let passkey = AutofillRowContent(.init(id: 2, kind: .passkey, title: "kim", subtitle: "iCloud Keychain"))
		#expect(passkey == .init(symbol: "person.badge.key.fill", title: "kim", subtitle: "iCloud Keychain"))
		let address = AutofillRowContent(.init(id: 3, kind: .address, title: "Kim Lee", subtitle: "1 Main St"))
		#expect(address.subtitle == "1 Main St")
	}

	@Test
	internal func rowsWithNoSourceStayOnOneLine() {
		for kind: BrowserAutofillItem.Kind in [.text, .undo, .manage(.passwords), .passkey, .card] {
			#expect(AutofillRowContent(.init(id: 1, kind: kind, title: "a")).subtitle == nil)
		}
	}

	@Test
	internal func theListIsAsTallAsItsRowsAndItsInset() {
		let password: BrowserAutofillItem = .init(id: 1, kind: .password, title: "kim")
		let text: BrowserAutofillItem = .init(id: 2, kind: .text, title: "kim")
		let manage: BrowserAutofillItem = .init(id: 3, kind: .manage(.passwords), title: "Manage…")
		let detailed = AutofillSuggestionRow.height(.init(password))
		let plain = AutofillSuggestionRow.height(.init(text))
		#expect(detailed > plain)

		let one = AutofillSuggestionList.size(items: [password], fieldWidth: 100)
		let two = AutofillSuggestionList.size(items: [password, text], fieldWidth: 100)
		#expect(two.height - one.height == plain)
		#expect(one.width == 240)

		let managed = AutofillSuggestionList.size(items: [password, manage], fieldWidth: 600)
		#expect(managed.height > one.height + plain)
		#expect(managed.width == 420)
	}
}

extension AutofillRowContent {
	fileprivate init(symbol: String, title: String, subtitle: String?) {
		self.init(.init(id: 0, kind: .text, title: title))
		self.symbol = symbol
		self.subtitle = subtitle
	}
}
