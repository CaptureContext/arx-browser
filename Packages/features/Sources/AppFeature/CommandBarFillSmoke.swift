#if DEBUG
import AppKit
import BrowserCore
import CommandBarFeature
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `command-bar-fill` phase (the → fill ticket, DEV-1343), run only when
/// the runner sets `ARX_COMMAND_BAR_FILL_SMOKE`: → fills the command bar's field with the
/// highlighted result.
///
/// The phase opens `command-fill.html` ("Arx command fill kumquat") in a tab, so history and the
/// open tabs have it. In a new tab's command bar it types "kumquat" key by key, moves the highlight
/// with ↓ to the result for that page (a history entry or the open tab), and presses → with the
/// caret at the end: the field and the query hold the page's address. Then ← three times and → once:
/// the text stays and the caret moves one place.
@MainActor
internal enum CommandBarFillSmoke {
	internal static let page: String = "command-fill.html"
	private static let title: String = "Arx command fill kumquat"
	private static let marker: String = "ARX_COMMAND_BAR_FILL_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let address = OvernightHandCheck.fixture(page, baseURL: baseURL)
		let tab = try await OvernightHandCheck.openTab(address, title: title, store: store)
		defer {
			if store.main.commandBar.isPresented { store.send(.main(.commandBar(.ui(.dismissed)))) }
			if store.main.sidebar.organization.tabs[id: tab] != nil {
				store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
			}
		}
		try await OvernightHandCheck.makeKey(window)

		// A new tab's command bar, with the keyboard in its field.
		store.send(.main(.ui(.openCommand(.newTab))))
		try await HandCheckSmoke.wait(
			"the command bar's field takes the keyboard",
			context: { "responder=\(HandCheckSmoke.responder(in: window))" }
		) {
			store.main.commandBar.isPresented
			&& HandCheckSmoke.editedField(in: window)?.field.accessibilityIdentifier() == "command-bar-input"
		}
		try await HandCheckSmoke.typeText("kumquat", in: window, interval: .milliseconds(60))
		try await HandCheckSmoke.wait("the query is typed", context: { "query=\(store.main.commandBar.query)" }) {
			store.main.commandBar.query == "kumquat"
		}

		// The page's result: its history entry or its open tab, both filling in its address.
		let expected = address.absoluteString
		try await HandCheckSmoke.wait("a result for the page", seconds: 15, context: { entries(store) }) {
			store.main.commandBar.entries.contains { $0.completion == expected }
		}
		for _ in 0..<12 where store.main.commandBar.selectedEntry?.completion != expected {
			try OvernightHandCheck.arrow(.down, in: window)
			try await Task.sleep(for: .milliseconds(120))
		}
		guard store.main.commandBar.selectedEntry?.completion == expected else {
			throw HandCheckSmoke.Failure("↓ never highlighted the page's result: \(entries(store))")
		}
		let highlighted = store.main.commandBar.selectedEntry?.presentation.id ?? "nil"
		print("\(marker) page result highlighted id=\(highlighted)")
		print("\(marker) page result highlighted")

		// → at the end of the text: the field holds the result's address.
		guard let editor = HandCheckSmoke.editedField(in: window)?.editor else {
			throw HandCheckSmoke.Failure("the command bar's field lost the keyboard")
		}
		guard editor.selectedRange() == NSRange(location: (editor.string as NSString).length, length: 0) else {
			throw HandCheckSmoke.Failure("the caret isn't at the end: \(editor.selectedRange())")
		}
		try OvernightHandCheck.arrow(.right, in: window)
		try await HandCheckSmoke.wait(
			"→ fills the field",
			context: { "query=\(store.main.commandBar.query) field=\(editor.string)" }
		) {
			store.main.commandBar.query == expected && editor.string == expected
		}
		print("\(marker) filled")

		// → in the middle of the text only moves the caret.
		let length = (editor.string as NSString).length
		for _ in 0..<3 { try OvernightHandCheck.arrow(.left, in: window) }
		try await HandCheckSmoke.wait("← moves the caret back", context: { "\(editor.selectedRange())" }) {
			editor.selectedRange() == NSRange(location: length - 3, length: 0)
		}
		try OvernightHandCheck.arrow(.right, in: window)
		try await HandCheckSmoke.wait("→ moves the caret on", context: { "\(editor.selectedRange())" }) {
			editor.selectedRange() == NSRange(location: length - 2, length: 0)
		}
		try await Task.sleep(for: .milliseconds(300))
		guard store.main.commandBar.query == expected, editor.string == expected else {
			throw HandCheckSmoke.Failure("→ mid-text changed the text: \(store.main.commandBar.query)")
		}
		print("\(marker) mid-text caret moved")

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	/// The results as ids and what → would fill in, for a failure's message.
	private static func entries(_ store: StoreOf<AppFeature>) -> String {
		store.main.commandBar.entries
			.map { "\($0.presentation.id)=\($0.completion ?? "nil")" }
			.joined(separator: " ")
	}
}
#endif
