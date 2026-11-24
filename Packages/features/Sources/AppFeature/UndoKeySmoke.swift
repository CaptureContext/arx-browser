#if DEBUG
import AppKit
import BrowserCore
import ChromiumBrowserEngine
import Foundation
import _ComposableArchitecture

/// The app smoke's overnight `undo-key` phase (the ⌘Z ticket, DEV-1341), run only when the runner
/// sets `ARX_UNDO_KEY_SMOKE`: ⌘Z reaches an editor that handles it in script while its text is
/// being edited, and a plain field that leaves the key still undoes natively.
///
/// The fixture, `undo-key.html`, focuses its own element as it loads:
///
/// 1. `?phase=editor`: a contenteditable whose keydown handler takes ⌘Z (preventDefault) and
///    counts it, as an editor that draws its own text does. Typed letters and ⌘Z, posted on the
///    app's queue as the keyboard's are, so the key monitor sees them: the handler counts one
///    undo, the text stays, the page sees no native undo (`beforeinput` `historyUndo`), and no
///    toast shows.
/// 2. `?phase=field`: a textarea with no handler. The same keys undo the typing natively.
///
/// The page's title reports `<phase>:text=<text>:undo=<handled>:native=<native undos>`.
@MainActor
internal enum UndoKeySmoke {
	internal static let page: String = "undo-key.html"
	private static let marker: String = "ARX_UNDO_KEY_SMOKE"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: ChromiumBrowserEngine,
		window: NSWindow,
		baseURL: URL
	) async throws {
		// 1. The editor that handles ⌘Z in script.
		let editor = try await open("editor", store: store, engine: engine, window: window, baseURL: baseURL)
		defer { close(editor, store: store) }
		try requireTextEditing(in: window)
		print("\(marker) editor focused")

		try await type("abc", tab: editor, phase: "editor", engine: engine, window: window)
		store.send(.siteShortcuts(.ui(.dismissSiteShortcutNotice)))
		try HandCheckSmoke.key("z", code: 6, modifiers: .command, throughApp: true, in: window)
		try await HandCheckSmoke.wait(
			"the editor's handler gets ⌘Z",
			context: { "title=\(OvernightHandCheck.title(editor, engine: engine) ?? "nil")" }
		) {
			OvernightHandCheck.title(editor, engine: engine) == "Arx Undo Key editor:text=abc:undo=1:native=0"
		}

		// Give a native undo, which would follow the key, time to show before saying it didn't run.
		try await Task.sleep(for: .milliseconds(700))
		let after = OvernightHandCheck.title(editor, engine: engine)
		guard after == "Arx Undo Key editor:text=abc:undo=1:native=0" else {
			throw HandCheckSmoke.Failure("⌘Z also undid natively in the editor: \(after ?? "nil")")
		}
		guard store.siteShortcuts.notice == nil else {
			throw HandCheckSmoke.Failure("⌘Z in an editor showed the site shortcut toast")
		}
		print("\(marker) editor handled")

		// 2. A plain field with no handler: ⌘Z undoes the typing natively.
		let field = try await open("field", store: store, engine: engine, window: window, baseURL: baseURL)
		defer { close(field, store: store) }
		try requireTextEditing(in: window)
		try await type("abc", tab: field, phase: "field", engine: engine, window: window)
		try HandCheckSmoke.key("z", code: 6, modifiers: .command, throughApp: true, in: window)
		try await HandCheckSmoke.wait(
			"⌘Z undoes typing in the textarea",
			context: { "title=\(OvernightHandCheck.title(field, engine: engine) ?? "nil")" }
		) {
			guard let title = OvernightHandCheck.title(field, engine: engine) else { return false }
			return title.hasPrefix("Arx Undo Key field:")
			&& !title.contains(":text=abc:")
			&& !title.hasSuffix(":native=0")
			&& title.contains(":undo=0:")
		}
		print("\(marker) field undone natively")

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	/// Opens the fixture's phase in a new tab and gives its page the keyboard; the page focuses its
	/// own element as it loads.
	private static func open(
		_ phase: String,
		store: StoreOf<AppFeature>,
		engine: ChromiumBrowserEngine,
		window: NSWindow,
		baseURL: URL
	) async throws -> BrowserCore.Tab.ID {
		let url = OvernightHandCheck.fixture(page, query: [.init(name: "phase", value: phase)], baseURL: baseURL)
		let tab = try await OvernightHandCheck.openTab(url, title: "Arx Undo Key \(phase):text=:undo=0:native=0", store: store)
		try await OvernightHandCheck.makeKey(window)
		engine.surface.focus(tab)
		try await HandCheckSmoke.wait(
			"the \(phase) page has the keyboard",
			context: { "responder=\(HandCheckSmoke.responder(in: window))" }
		) {
			OvernightHandCheck.pageHasFocus(tab, engine: engine, window: window)
		}
		return tab
	}

	/// The condition the key monitor reads as "text is being edited": the focused page view takes
	/// text input and has an input context.
	private static func requireTextEditing(in window: NSWindow) throws {
		guard
			let responder = window.firstResponder as? NSView,
			responder is NSTextInputClient,
			responder.inputContext != nil
		else {
			throw HandCheckSmoke.Failure("the page isn't editing text: \(HandCheckSmoke.responder(in: window))")
		}
	}

	/// Types `text` one key at a time on the app's queue, as the keyboard does.
	private static func type(
		_ text: String,
		tab: BrowserCore.Tab.ID,
		phase: String,
		engine: ChromiumBrowserEngine,
		window: NSWindow
	) async throws {
		let codes: [Character: UInt16] = ["a": 0, "b": 11, "c": 8]
		for character in text {
			guard let code = codes[character] else { throw HandCheckSmoke.Failure("no key code for \(character)") }
			try HandCheckSmoke.key(String(character), code: code, throughApp: true, in: window)
			try await Task.sleep(for: .milliseconds(60))
		}
		try await HandCheckSmoke.wait(
			"typing reaches the \(phase)",
			context: { "title=\(OvernightHandCheck.title(tab, engine: engine) ?? "nil")" }
		) {
			OvernightHandCheck.title(tab, engine: engine) == "Arx Undo Key \(phase):text=\(text):undo=0:native=0"
		}
	}

	private static func close(
		_ tab: BrowserCore.Tab.ID,
		store: StoreOf<AppFeature>
	) {
		guard store.main.sidebar.organization.tabs[id: tab] != nil else { return }
		store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
	}
}
#endif
