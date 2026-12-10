@testable import AppFeature
import AppKit
import AppUI
import BrowserEngineClient
import CoreGraphics
import Foundation
import SwiftUI
import Testing

/// The autofill list draws every kind as the passkey row: a symbol, the title and a second line
/// naming its type and where it comes from, as Chromium writes "Passkey • Apple Passwords".
@MainActor
@Suite
internal struct AutofillSuggestionRowTests {
	private static let arx: String = .localized(.appUI.autofill.arxSource)

	@Test
	internal func aSavedPasswordSaysItsAPasswordFromArxOrItsSite() {
		let row = AutofillRowContent(.init(id: 1, kind: .password, title: "kim@example.com"))
		#expect(row.symbol == "key.fill")
		#expect(row.title == "kim@example.com")
		#expect(row.subtitle == String.localized(.appUI.autofill.rowPassword(Self.arx)))

		let blank = AutofillRowContent(.init(id: 1, kind: .password, title: "kim", subtitle: "  "))
		#expect(blank.subtitle == String.localized(.appUI.autofill.rowPassword(Self.arx)))

		let site = AutofillRowContent(.init(id: 1, kind: .password, title: "kim", subtitle: "accounts.example.com"))
		#expect(site.subtitle == String.localized(.appUI.autofill.rowPassword("accounts.example.com")))
	}

	@Test
	internal func addressesAndCardsNameTheirTypeBeforeTheEnginesLine() {
		let address = AutofillRowContent(.init(id: 3, kind: .address, title: "Kim Lee", subtitle: "1 Main St"))
		#expect(address.subtitle == String.localized(.appUI.autofill.rowAddress("1 Main St")))
		let card = AutofillRowContent(.init(id: 4, kind: .card, title: "Visa ••••1111"))
		#expect(card.subtitle == String.localized(.appUI.autofill.rowCard(Self.arx)))
	}

	@Test
	internal func passkeyAndApplePasswordsRowsKeepTheirOwnLine() {
		let passkey = AutofillRowContent(.init(id: 2, kind: .passkey, title: "kim", subtitle: "Passkey • Apple Passwords"))
		#expect(passkey.symbol == "person.badge.key.fill")
		#expect(passkey.subtitle == "Passkey • Apple Passwords")
		let apple = AutofillRowContent(.init(
			id: 1,
			kind: .applePassword,
			title: "kim",
			subtitle: String.localized(.appUI.autofill.rowApplePasswords)
		))
		#expect(apple.subtitle == String.localized(.appUI.autofill.rowApplePasswords))
	}

	@Test
	internal func everyRowButManageHasASecondLine() {
		#expect(AutofillRowContent(.init(id: 1, kind: .text, title: "a")).subtitle == String.localized(.appUI.autofill.rowTypedBefore))
		#expect(AutofillRowContent(.init(id: 1, kind: .listed, title: "a")).subtitle == String.localized(.appUI.autofill.rowFromThisPage))
		#expect(AutofillRowContent(.init(id: 1, kind: .undo, title: "Undo")).subtitle == String.localized(.appUI.autofill.rowUndo))
		#expect(AutofillRowContent(.init(id: 1, kind: .manage(.passwords), title: "Manage…")).subtitle == nil)
	}

	@Test
	internal func theListIsAsTallAsItsRowsAndItsInset() {
		let password: BrowserAutofillItem = .init(id: 1, kind: .password, title: "kim")
		let text: BrowserAutofillItem = .init(id: 2, kind: .text, title: "kim")
		let manage: BrowserAutofillItem = .init(id: 3, kind: .manage(.passwords), title: "Manage…")
		let row = AutofillSuggestionRow.height(.init(password))
		#expect(AutofillSuggestionRow.height(.init(text)) == row)
		#expect(AutofillSuggestionRow.height(.init(manage)) < row)

		let one = AutofillSuggestionList.size(items: [password], fieldWidth: 100)
		let two = AutofillSuggestionList.size(items: [password, text], fieldWidth: 100)
		#expect(two.height - one.height == row)
		#expect(one.width == 240)

		let managed = AutofillSuggestionList.size(items: [password, manage], fieldWidth: 600)
		#expect(managed.height > one.height + AutofillSuggestionRow.height(.init(manage)))
		#expect(managed.width == 420)
	}

	/// DEV-1487, a list grouped by source: a source row names the source, says how many rows it opens
	/// to and shows a chevron; the row back is a thin header naming the source it leaves.
	@Test
	internal func sourceRowsNameTheirSourceAndOpen() {
		let source = AutofillRowContent(.init(id: 65_536, kind: .source(.applePasswords, count: 3), title: ""))
		#expect(source.title == String.localized(.appUI.autofill.sourceApplePasswords))
		#expect(source.subtitle == String.localized(.appUI.autofill.sourceCount(3)))
		// Max: a key with a shield for Apple Passwords, its source and its accounts alike.
		#expect(source.symbol == "key.shield.fill")
		#expect(source.opens)

		let saved = AutofillRowContent(.init(id: 65_538, kind: .source(.saved, count: 1), title: ""))
		#expect(saved.title == String.localized(.appUI.autofill.sourceSaved))
		#expect(saved.symbol == "key.fill")

		let back = AutofillRowContent(.init(id: 65_791, kind: .back(.passkeys), title: ""))
		#expect(back.title == String.localized(.appUI.autofill.sourcePasskeys))
		#expect(back.subtitle == nil)
		#expect(back.symbol == "chevron.left")
		#expect(back.isHeader)
		// Max's thin header: one 13 pt line, well under a 28 pt row.
		#expect(AutofillSuggestionRow.height(back) < AutofillSuggestionRow.height(AutofillRowContent(.init(id: 9, kind: .undo, title: "Undo"))))
		#expect(!back.opens)

		let account = AutofillRowContent(.init(id: 0, kind: .password, title: "kim"))
		#expect(!account.opens)
		#expect(!account.isHeader)
	}

	/// Max's icons (DEV-1487): Arx's saved passwords and their source take Chromium's mark, since
	/// key.fill is Arx's key; Apple Passwords accounts a shield key; the row to pair the Passwords
	/// app's icon.
	@Test
	internal func eachSourceHasItsOwnIcon() {
		let saved = AutofillRowContent(.init(id: 1, kind: .password, title: "kim"))
		#expect(saved.picture == .chromium)
		let savedSource = AutofillRowContent(.init(id: 65_538, kind: .source(.saved, count: 2), title: ""), grouped: true)
		#expect(savedSource.picture == .chromium)
		#if APPLE_PASSWORDS_EXPERIMENT
		let account = AutofillRowContent(.init(id: 2, kind: .applePassword, title: "kim@example.com", subtitle: "Apple Passwords"))
		#expect(account.symbol == "key.shield.fill")
		#expect(account.picture == nil)
		let pair = AutofillRowContent(.init(id: 3, kind: .applePassword, title: String.localized(.appUI.autofill.applePasswordsPair)))
		#expect(pair.picture == .passwordsApp)
		#endif
	}

	/// Inside a source its name is pinned over the rows, which scroll under it (Max, DEV-1487); a
	/// list without one scrolls all its rows.
	@Test
	internal func aSourcesNameIsPinnedOverItsRows() {
		let back: BrowserAutofillItem = .init(id: 65_791, kind: .back(.passkeys), title: "")
		let passkey: BrowserAutofillItem = .init(id: 1, kind: .passkey, title: "kim")
		let open: BrowserAutofillItem = .init(id: 65_790, kind: .openPasswords, title: "")
		let inside = AutofillSuggestionList.entries([back, passkey, open])
		#expect(AutofillSuggestionList.header(inside, grouped: true) == back)
		let top = AutofillSuggestionList.entries([passkey, open])
		#expect(AutofillSuggestionList.header(top, grouped: true) == nil)
	}

	/// The pinned header's top corners are the list's, so its material never pokes out of them; its
	/// bottom edge is straight (Max, DEV-1487).
	@Test
	internal func thePinnedHeaderFollowsTheListsTopCorners() {
		let shape = AutofillSuggestionList.headerShape
		#expect(shape.cornerRadii.topLeading == AutofillSuggestionList.cornerRadius)
		#expect(shape.cornerRadii.topTrailing == AutofillSuggestionList.cornerRadius)
		#expect(shape.cornerRadii.bottomLeading == 0)
		#expect(shape.cornerRadii.bottomTrailing == 0)
		#expect(shape.style == .continuous)
	}

	/// Auto (DEV-1487, frame 7 of Max's prototype): results, a line, the other sources to open, then
	/// below the list's last line the passkey from another device, Manage Passwords and Open
	/// Passwords, each a single line in a full row.
	@Test
	internal func autoDividesItsResultsFromTheSourcesAndActions() {
		let items: [BrowserAutofillItem] = [
			.init(id: 0, kind: .passkey, title: "kim"),
			.init(id: 1, kind: .applePassword, title: "kim"),
			.init(id: 65_538, kind: .source(.saved, count: 2), title: ""),
			.init(id: 65_539, kind: .source(.typed, count: 2), title: ""),
			.init(id: 5, kind: .passkeyFromAnotherDevice, title: ""),
			.init(id: 6, kind: .manage(.passwords), title: "Manage passwords…"),
			.init(id: 65_790, kind: .openPasswords, title: ""),
		]
		#expect(AutofillSuggestionList.isGrouped(items))
		let entries = AutofillSuggestionList.entries(items)
		#expect(entries.map(\.id) == [0, 1, 65_538, 65_539])
		#expect(entries.indices.filter { AutofillSuggestionList.dividesBefore($0, in: entries) } == [2])
		#expect(items.filter(\.isAction).map(\.id) == [5, 6, 65_790])

		// "Always ask" opens on sources alone: no line above the first.
		let sources = AutofillSuggestionList.entries(Array(items[2...]))
		#expect(sources.indices.filter { AutofillSuggestionList.dividesBefore($0, in: sources) } == [])

		let another = AutofillRowContent(items[4], grouped: true)
		#expect(another.title == String.localized(.appUI.autofill.passkeyFromAnotherDevice))
		#expect(another.subtitle == nil)
		#expect(another.symbol == "macbook.and.iphone")
		#expect(another.isTall)

		let manage = AutofillRowContent(items[5], grouped: true)
		#expect(manage.title == String.localized(.appUI.autofill.managePasswords))
		#expect(manage.picture == .chromium)
		#expect(manage.isTall)

		let open = AutofillRowContent(items[6], grouped: true)
		#expect(open.title == String.localized(.appUI.autofill.openPasswords))
		#expect(open.picture == .passwordsApp)
		#expect(AutofillSuggestionRow.height(open) == AutofillSuggestionRow.height(AutofillRowContent(.init(id: 0, kind: .passkey, title: "kim", subtitle: "Passkey"))))
	}

	/// The engine says a list is grouped (DEV-1487): with its Open Passwords row turned off, the rows
	/// alone don't always show it. The log names the key's list and whether it asks which source
	/// first (Max: the key ignored "Always ask" where an extension owns the field).
	@Test
	internal func theEnginesGroupingHoldsWithoutOpenPasswords() {
		let passkeysInline: [BrowserAutofillItem] = [
			.init(id: 0, kind: .passkey, title: "kim", store: .applePasswords),
			.init(id: 6, kind: .manage(.passwords), title: "Manage passwords…"),
		]
		#expect(!AutofillSuggestionList.isGrouped(passkeysInline))
		#expect(AutofillSuggestionList.isGrouped(passkeysInline, engine: true))
		#expect(
			AutofillSuggestionList.size(items: passkeysInline, fieldWidth: 300, grouped: true)
				!= AutofillSuggestionList.size(items: passkeysInline, fieldWidth: 300)
		)
		// Source rows say so on their own.
		#expect(AutofillSuggestionList.isGrouped([.init(id: 65_538, kind: .source(.saved, count: 2), title: "")]))

		let askFirst: BrowserAutofillSuggestions = .init(
			tabID: .init(rawValue: UUID()),
			session: 1,
			field: .zero,
			isRightToLeft: false,
			selected: nil,
			items: [
				.init(id: 65_536, kind: .source(.applePasswords, count: 8), title: ""),
				.init(id: 65_538, kind: .source(.saved, count: 2), title: ""),
				.init(id: 6, kind: .manage(.passwords), title: "Manage passwords…"),
			],
			staysBelow: true,
			isGrouped: true
		)
		#expect(AutofillDropdown.shape(askFirst) == "key list grouped, sources first, 2 source rows")
		var flat = askFirst
		flat.items = passkeysInline
		flat.isGrouped = false
		flat.staysBelow = false
		#expect(AutofillDropdown.shape(flat) == "field list flat")
	}

	/// Outside a grouped sign-in list, Manage keeps its gear and its short row, titled in Arx's
	/// language: the engine adds the row with a placeholder (DEV-1487). Addresses' and cards' keep
	/// the engine's title.
	@Test
	internal func manageStaysAsItWasElsewhere() {
		let item: BrowserAutofillItem = .init(id: 6, kind: .manage(.passwords), title: "Manage Passwords")
		#expect(!AutofillSuggestionList.isGrouped([item]))
		let manage = AutofillRowContent(item)
		#expect(manage.title == String.localized(.appUI.autofill.managePasswords))
		#expect(AutofillRowContent(.init(id: 7, kind: .manage(.addresses), title: "Manage addresses…")).title == "Manage addresses…")
		#expect(manage.picture == nil)
		#expect(manage.symbol == "gear")
		#expect(!manage.isTall)
	}

	/// Max's rule for the list (DEV-1487): the leading icon is the row's store, a trailing glyph its
	/// type. A passkey's store comes from the engine's record of it, not its kind.
	@Test
	internal func eachRowKindShowsItsStoreAndType() {
		func icons(
			_ kind: BrowserAutofillItem.Kind,
			store: BrowserAutofillItem.PasskeyStore? = nil,
			pairing: Bool = false,
			passkeysFromArx: Bool = false
		) -> [String] {
			let icons = AutofillRowContent.icons(
				for: .init(id: 1, kind: kind, title: "kim", store: store),
				pairing: pairing,
				passkeysFromArx: passkeysFromArx
			)
			return [icons.store.map { "\($0)" } ?? "-", icons.type.map(AutofillTrailingGlyph.symbol(for:)) ?? "-"]
		}
		// Max's bug: a passkey Apple Passwords keeps took Arx's icon.
		// In the list a passkey is the person with a key, as the passkey sheet draws it (Max).
		#expect(icons(.passkey, store: .applePasswords) == ["passwords", "person.badge.key.fill"])
		#expect(icons(.passkey, store: .profile) == ["arx", "person.badge.key.fill"])
		#expect(icons(.passkey, store: .other) == ["-", "person.badge.key.fill"])
		#expect(icons(.passkey) == ["-", "person.badge.key.fill"])
		#expect(icons(.applePassword) == ["passwords", "touchid"])
		#expect(icons(.applePassword, pairing: true) == ["passwords", "-"])
		#expect(icons(.password) == ["arx", "touchid"])
		#expect(icons(.text) == ["arx", "clock.arrow.circlepath"])
		#expect(icons(.openPasswords) == ["passwords", "-"])
		#expect(icons(.manage(.passwordsApp)) == ["passwords", "-"])
		#expect(icons(.manage(.passwords)) == ["arx", "gear"])
		#expect(icons(.passkeyFromAnotherDevice) == ["arx", "laptopcomputer.and.iphone"])
		// Sources: the store alone, their chevron trailing.
		#expect(icons(.source(.applePasswords, count: 24)) == ["passwords", "-"])
		#expect(icons(.source(.saved, count: 2)) == ["arx", "-"])
		#expect(icons(.source(.typed, count: 2)) == ["arx", "-"])
		#expect(icons(.source(.passkeys, count: 8)) == ["passwords", "-"])
		#expect(icons(.source(.passkeys, count: 8), passkeysFromArx: true) == ["arx", "-"])
		#expect(icons(.source(.listed, count: 1)) == ["-", "-"])
		// Not in his set: today's symbols.
		for kind: BrowserAutofillItem.Kind in [.address, .card, .listed, .undo, .manage(.addresses), .manage(.cards)] {
			#expect(icons(kind) == ["-", "-"])
		}
		// The list draws no badges: its stores are the plain icons.
		#expect(SignInIcon.passwords.badge == nil)
		#expect(SignInIcon.arx.badge == nil)
	}

	/// The badged set, as Max's frames name them, for Settings.
	@Test
	internal func theBadgedIconsAreNamedAsMaxsFrames() {
		// His frames' names: the base, then the badge.
		#expect(SignInIcon.passwords.badge == nil)
		#expect(SignInIcon.arx.badge == nil)
		#expect(SignInIcon.passwordsPassword.badge == .password)
		#expect(SignInIcon.passwordsICloud.badge == .iCloud)
		#expect(SignInIcon.passwordsPasskey.badge == .passkey)
		#expect(SignInIcon.passwordsUsed.badge == .used)
		#expect(SignInIcon.arxSettings.badge == .settings)
		#expect(SignInIcon.arxPassword.badge == .password)
		#expect(SignInIcon.arxPasskey.badge == .passkey)
		#expect(SignInIcon.arxUsed.badge == .used)
		#expect(SignInIcon.arxOtherDevice.badge == .otherDevice)
		#expect(SignInIcon.allCases.filter { $0.base == .passwordsApp }.count == 5)
		// "Password" carries the fingerprint, "Passkey" the key.
		#expect(SignInIconBadge.password.symbol == "touchid")
		// Settings' set keeps Max's key for a passkey; only the autofill list draws the person.
		#expect(SignInIconBadge.passkey.symbol == "key.fill")
		#expect(AutofillTrailingGlyph.symbol(for: .passkey) == "person.badge.key.fill")
		for badge in SignInIconBadge.allCases {
			#expect(NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil) != nil, "\(badge.symbol)")
		}
	}

	/// Max (DEV-1487): every trailing glyph, the type set and a source's chevron, sits on one vertical
	/// axis. Each is drawn in its column and the centre of its ink measured: all at the column's
	/// middle, within a pixel at 2x.
	@Test
	internal func trailingGlyphsShareOneAxis() throws {
		let column: CGFloat = AutofillTrailingGlyph.column
		for badge in SignInIconBadge.allCases {
			#expect(AutofillTrailingGlyph.width(of: badge.symbol) <= column, "\(badge.symbol)")
		}
		#expect(AutofillTrailingGlyph.symbols.contains("person.badge.key.fill"))
		for symbol in AutofillTrailingGlyph.symbols {
			#expect(AutofillTrailingGlyph.width(of: symbol) <= column, "\(symbol)")
		}
		let glyphs: [AutofillTrailingGlyph] = AutofillTrailingGlyph.symbols.map { .init($0) } + [.chevron]
		for glyph in glyphs {
			let centre: CGFloat = try #require(Self.inkCentre(of: glyph), "\(glyph.symbol)")
			#expect(abs(centre - column / 2) <= 0.5, "\(glyph.symbol): \(centre) of \(column)")
		}
	}

	/// The horizontal centre of a view's ink, in points, rendered at 2x.
	private static func inkCentre(of glyph: AutofillTrailingGlyph) -> CGFloat? {
		let renderer: ImageRenderer = .init(content: glyph.frame(height: 24).environment(\.colorScheme, .light))
		renderer.scale = 2
		guard let image = renderer.cgImage else { return nil }
		let width: Int = image.width
		let height: Int = image.height
		var pixels: [UInt8] = .init(repeating: 0, count: width * height * 4)
		guard let context = CGContext(
			data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else { return nil }
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		var lowest: Int?
		var highest: Int?
		for x in 0 ..< width {
			for y in 0 ..< height where pixels[(y * width + x) * 4 + 3] > 24 {
				lowest = min(lowest ?? x, x)
				highest = max(highest ?? x, x)
				break
			}
		}
		guard let lowest, let highest else { return nil }
		return CGFloat(lowest + highest + 1) / 2 / 2
	}

	/// Renders a grouped sign-in list in light and dark for review when `ARX_DESIGN_SNAPSHOTS` names a
	/// folder: passkeys (the person with a key), a password, a source to open, and the footer.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
	internal func rendersASignInList() throws {
		let items: [BrowserAutofillItem] = [
			.init(id: 0, kind: .passkey, title: "kim@example.com", subtitle: "Passkey", store: .applePasswords),
			.init(id: 1, kind: .passkey, title: "kim.work", subtitle: "Passkey", store: .profile),
			.init(id: 2, kind: .password, title: "kim@example.com"),
			.init(id: 65_539, kind: .source(.typed, count: 2), title: ""),
			.init(id: 5, kind: .passkeyFromAnotherDevice, title: ""),
			.init(id: 6, kind: .manage(.passwords), title: "Manage Passwords"),
			.init(id: 65_790, kind: .openPasswords, title: ""),
		]
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		for dark in [false, true] {
			let model: AutofillDropdownModel = .init()
			model.items = items
			model.isGrouped = true
			model.selected = 0
			let size = AutofillSuggestionList.size(items: items, fieldWidth: 300)
			let view = AutofillSuggestionList(model: model)
				.frame(width: size.width, height: size.height)
				.background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 12))
				.padding(16)
			let host = NSHostingView(rootView: view)
			host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
			let fitting = host.fittingSize
			host.frame = CGRect(origin: .zero, size: fitting)
			let window = NSWindow(
				contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: fitting),
				styleMask: [.borderless], backing: .buffered, defer: false
			)
			window.isReleasedWhenClosed = false
			window.appearance = host.appearance
			window.contentView = host
			for _ in 0 ..< 8 {
				host.layoutSubtreeIfNeeded()
				RunLoop.main.run(until: .now.addingTimeInterval(0.05))
			}
			let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: representation)
			let data = try #require(representation.representation(using: .png, properties: [:]))
			try data.write(to: directory.appending(path: "autofill-list-\(dark ? "dark" : "light").png"))
			window.close()
		}
	}
}
