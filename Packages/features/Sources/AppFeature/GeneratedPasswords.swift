// DEV-1531, DEV-1524: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import Observation
import SwiftUI

/// A strong password Arx filled into a tab with Use Strong Password (DEV-1531). Its descriptions and
/// mirror never show the password, so a log line, dump or crash report can't reveal it.
internal struct GeneratedPassword: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
	CustomReflectable
{
	internal var tabID: BrowserCore.Tab.ID

	/// The host the engine asked about, as `ask`'s `site`.
	internal var site: String
	internal var password: String

	internal init(
		tabID: BrowserCore.Tab.ID,
		site: String,
		password: String
	) {
		self.tabID = tabID
		self.site = site
		self.password = password
	}

	internal var description: String { "GeneratedPassword(<redacted>)" }
	internal var debugDescription: String { description }
	internal var customMirror: Mirror { Mirror(self, children: []) }
}

/// The strong passwords Arx filled and hasn't seen submitted or edited yet, one per tab (DEV-1531,
/// DEV-1524).
///
/// They live here, in the app process, and nowhere else: never in the store, which agents' reads,
/// snapshots and inventories come from, never in a log, and never on disk. ``reveal`` shows the
/// newest one at the top of its tab, in a panel screen capture and recording leave out. When the
/// tab's form submits and Chromium offers to save the account, ``take(for:)`` hands the password
/// to Apple Passwords instead of Arx's own sheet, once.
@MainActor
internal final class GeneratedPasswords {
	internal static let shared: GeneratedPasswords = .init()

	/// How long a filled password waits for its form to submit.
	internal static let lifetime: Duration = .seconds(600)

	/// How long after the page changes, its form submitted, the save offer may still come.
	internal static let submitGrace: Duration = .seconds(20)

	private struct Entry {
		var password: GeneratedPassword
		var until: ContinuousClock.Instant
	}

	private var entries: [BrowserCore.Tab.ID: Entry] = [:]

	/// Whether the tab's latest sign-in ask was for a password field, so typing goes into it.
	private var typesIntoPassword: [BrowserCore.Tab.ID: Bool] = [:]

	private let now: () -> ContinuousClock.Instant

	/// Shows the newest password; nil in tests that only check the bookkeeping.
	internal var reveal: GeneratedPasswordReveal?

	internal init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
		self.now = now
	}

	/// Arx filled `password`: keep it for the tab and show it over `view`, the tab's page.
	internal func filled(
		_ password: GeneratedPassword,
		view: NSView?,
		client: BrowserEngineClient
	) {
		entries[password.tabID] = Entry(password: password, until: now().advanced(by: Self.lifetime))
		typesIntoPassword[password.tabID] = true
		reveal?.show(password, over: view, client: client, owner: self)
	}

	/// The engine asked about a field of the tab: typing now goes into that field.
	internal func asked(
		_ tabID: BrowserCore.Tab.ID,
		field: BrowserSignInEvent.Field
	) {
		switch field {
		case .password, .newPassword: typesIntoPassword[tabID] = true
		case .username, .oneTimeCode: typesIntoPassword[tabID] = false
		}
	}

	/// A key that edits text went to the tab. While its focus is still on a password field, the
	/// filled password may have changed, so it's forgotten: hidden, and never offered to Apple
	/// Passwords.
	internal func typed(in tabID: BrowserCore.Tab.ID) {
		guard entries[tabID] != nil, typesIntoPassword[tabID] ?? true else { return }
		forget(tabID)
	}

	/// The tab's page changed, its form most likely submitted: the save offer comes now or never.
	internal func pageChanged(_ tabID: BrowserCore.Tab.ID) {
		guard var entry = entries[tabID] else { return }
		entry.until = min(entry.until, now().advanced(by: Self.submitGrace))
		entries[tabID] = entry
	}

	internal func forget(_ tabID: BrowserCore.Tab.ID) {
		entries[tabID] = nil
		typesIntoPassword[tabID] = nil
		reveal?.hide(tabID)
	}

	/// The tab's filled password, while it lasts.
	internal func current(_ tabID: BrowserCore.Tab.ID) -> GeneratedPassword? {
		guard let entry = entries[tabID] else { return nil }
		guard now() < entry.until else {
			forget(tabID)
			return nil
		}
		return entry.password
	}

	/// The filled password a save offer is for (DEV-1524): same tab, same host, still current. It's
	/// handed over once, so one submission never gets two offers.
	internal func take(for offer: BrowserPasswordSaveOffer) -> GeneratedPassword? {
		guard holds(for: offer), let password = current(offer.tabID) else { return nil }
		forget(offer.tabID)
		return password
	}

	/// Whether `take(for:)` would return a password, without taking it.
	internal func holds(for offer: BrowserPasswordSaveOffer) -> Bool {
		guard let password = current(offer.tabID) else { return false }
		return Self.host(of: offer.origin) == password.site.lowercased()
	}

	internal static func host(of origin: String) -> String? {
		URLComponents(string: origin)?.host?.lowercased()
	}
}

// MARK: - Reveal

/// Shows a tab's filled strong password at the top of its page, masked until Show, with Copy and
/// Close (DEV-1531). One at a time, app-wide.
///
/// The panel never becomes key, so typing stays with the page. Screen capture and recording leave it
/// out (`sharingType = .none`), agents' captures included. It hides when the page changes (the form
/// submitted), when its tab's page goes away, when a key edits the password field, or on Close.
@MainActor
internal final class GeneratedPasswordReveal {
	private var panel: GeneratedPasswordPanel?
	private let model: GeneratedPasswordModel = .init()
	private var shown: (tabID: BrowserCore.Tab.ID, revision: UInt64?, url: URL?)?
	private weak var view: NSView?
	private var client: BrowserEngineClient?
	private weak var owner: GeneratedPasswords?
	private var watch: Task<Void, Never>?
	private var keys: Any?

	/// How often the panel checks its page and follows its position.
	private static let interval: Duration = .milliseconds(400)

	/// From the page's top-trailing corner.
	internal static let inset: CGFloat = 12

	internal init() {
		model.close = { [weak self] in
			guard let self, let tabID = shown?.tabID else { return }
			hide(tabID)
		}
	}

	internal var isShown: Bool { panel?.isVisible ?? false }

	internal func show(
		_ password: GeneratedPassword,
		over view: NSView?,
		client: BrowserEngineClient,
		owner: GeneratedPasswords
	) {
		hideNow()
		guard let view, let window = view.window, window.isVisible else { return }

		self.view = view
		self.client = client
		self.owner = owner
		let snapshot = client.snapshot(password.tabID)
		shown = (password.tabID, snapshot?.documentRevision, snapshot?.navigation.url)
		model.show(password.password)

		let panel = self.panel ?? GeneratedPasswordPanel(content: NSHostingView(rootView: GeneratedPasswordView(model: model)))
		self.panel = panel
		window.addChildWindow(panel, ordered: .above)
		place()
		panel.orderFront(nil)
		startWatching(window: window)
	}

	internal func hide(_ tabID: BrowserCore.Tab.ID) {
		guard shown?.tabID == tabID else { return }
		hideNow()
	}

	private func hideNow() {
		watch?.cancel()
		watch = nil
		if let keys { NSEvent.removeMonitor(keys) }
		keys = nil
		shown = nil
		model.clear()
		guard let panel else { return }
		panel.parent?.removeChildWindow(panel)
		panel.orderOut(nil)
	}

	/// At the top-trailing corner of the tab's page.
	private func place() {
		guard let panel, let view, let window = view.window else { return }
		let size: NSSize = panel.contentView?.fittingSize ?? NSSize(width: 320, height: 56)
		let frame: NSRect = window.convertToScreen(view.convert(view.bounds, to: nil))
		let origin: NSPoint = .init(
			x: frame.maxX - size.width - Self.inset,
			y: frame.maxY - size.height - Self.inset
		)
		panel.setFrame(NSRect(origin: origin, size: size), display: true)
	}

	private func startWatching(window: NSWindow) {
		// A key that edits text in this window, while the page has it: the person may be changing the
		// password, so it isn't kept. Shortcuts other than paste and cut don't count.
		keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
			MainActor.assumeIsolated {
				guard let self, let tabID = self.shown?.tabID, event.window === window, Self.edits(event) else { return }
				self.owner?.typed(in: tabID)
			}
			return event
		}
		watch = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: Self.interval)
				guard let self, !Task.isCancelled else { return }
				check()
			}
		}
	}

	private func check() {
		guard let shown else { return }
		guard let view, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else {
			hideNow()
			return
		}
		let snapshot = client?.snapshot(shown.tabID)
		if snapshot == nil || snapshot?.documentRevision != shown.revision || snapshot?.navigation.url != shown.url {
			owner?.pageChanged(shown.tabID)
			hideNow()
			return
		}
		place()
	}

	/// Whether a key event changes a field's text.
	internal static func edits(_ event: NSEvent) -> Bool {
		let modifiers: NSEvent.ModifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
		if modifiers.contains(.command) {
			let key: String = event.charactersIgnoringModifiers?.lowercased() ?? ""
			return key == "v" || key == "x"
		}
		if modifiers.contains(.control) { return false }
		switch Int(event.keyCode) {
		case 51, 117: return true // Delete, Forward Delete
		case 36, 48, 53, 76, 123, 124, 125, 126: return false // Return, Tab, Escape, Enter, arrows
		default: break
		}
		guard let characters = event.characters, !characters.isEmpty else { return false }
		return !characters.unicodeScalars.allSatisfy { CharacterSet.controlCharacters.contains($0) || (0xF700 ... 0xF8FF).contains($0.value) }
	}
}

/// Never key: typing stays with the page. Left out of screen capture and recording.
internal final class GeneratedPasswordPanel: NSPanel {
	internal init(content: NSView) {
		super.init(
			contentRect: .zero,
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: true
		)
		isReleasedWhenClosed = false
		hidesOnDeactivate = true
		hasShadow = true
		isOpaque = false
		backgroundColor = .clear
		sharingType = .none
		animationBehavior = .utilityWindow
		contentView = content
		setAccessibilityLabel(String.localized(.appUI.autofill.generatedPassword))
	}

	override internal var canBecomeKey: Bool { false }
	override internal var canBecomeMain: Bool { false }
}

@MainActor
@Observable
internal final class GeneratedPasswordModel {
	internal private(set) var isRevealed: Bool = false
	internal private(set) var copied: Bool = false
	@ObservationIgnored internal var close: () -> Void = {}

	/// The password itself, for the view only.
	@ObservationIgnored private var password: String = ""
	internal private(set) var length: Int = 0

	@ObservationIgnored private var copiedReset: Task<Void, Never>?
	@ObservationIgnored private var clipboardClear: Task<Void, Never>?

	internal func show(_ password: String) {
		self.password = password
		length = password.count
		isRevealed = false
		copied = false
	}

	internal func clear() {
		password = ""
		length = 0
		isRevealed = false
		copied = false
		copiedReset?.cancel()
	}

	/// What the view draws: the password once revealed, bullets until then.
	internal var shown: String {
		isRevealed ? password : String(repeating: "•", count: max(length, 1))
	}

	internal func toggle() {
		isRevealed.toggle()
	}

	/// Copies it as concealed text, which clipboard managers skip, and clears it from the clipboard a
	/// minute later unless something else was copied since.
	internal func copy() {
		guard !password.isEmpty else { return }
		let pasteboard: NSPasteboard = .general
		pasteboard.clearContents()
		pasteboard.setString(password, forType: .string)
		pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
		let change: Int = pasteboard.changeCount
		clipboardClear?.cancel()
		clipboardClear = Task { @MainActor in
			try? await Task.sleep(for: .seconds(60))
			guard !Task.isCancelled, pasteboard.changeCount == change else { return }
			pasteboard.clearContents()
		}
		copied = true
		copiedReset?.cancel()
		copiedReset = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .seconds(2))
			guard !Task.isCancelled else { return }
			self?.copied = false
		}
	}
}

/// The key, "Strong Password" over the password (bullets until Show), then Show, Copy and Close.
internal struct GeneratedPasswordView: View {
	internal let model: GeneratedPasswordModel

	internal var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "key.fill")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.autofill.generatedPassword)
					.font(.caption)
					.foregroundStyle(.secondary)
				Text(verbatim: model.shown)
					.font(.system(.body, design: .monospaced))
					.lineLimit(1)
					.truncationMode(.middle)
					.accessibilityLabel(Text(localized: .appUI.autofill.generatedPassword))
					.accessibilityValue(model.isRevealed ? Text(verbatim: model.shown) : Text(localized: .appUI.autofill.generatedPasswordHidden))
			}
			.frame(minWidth: 180, alignment: .leading)
			HStack(spacing: 2) {
				button(
					model.isRevealed ? "eye.slash" : "eye",
					help: model.isRevealed ? .appUI.autofill.generatedPasswordHide : .appUI.savedPasswords.show,
					action: model.toggle
				)
				button(
					model.copied ? "checkmark" : "doc.on.doc",
					help: model.copied ? .appUI.savedPasswords.copied : .appUI.savedPasswords.copy,
					action: model.copy
				)
			}
			// Close stands alone, last (DESIGN.md › Headers).
			button("xmark", help: .appUI.common.close, action: model.close)
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
		.fixedSize()
	}

	private func button(
		_ symbol: String,
		help: _XCStringResource,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.frame(width: 22, height: 22)
				.contentShape(Rectangle())
		}
		.buttonStyle(.borderless)
		.help(Text(localized: help))
		.accessibilityLabel(Text(localized: help))
	}
}
#endif
