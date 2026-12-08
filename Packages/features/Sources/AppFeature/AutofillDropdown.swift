import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Observation
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

extension BrowserEngineClient {
	/// Settings › General › Autofill (DEV-875). Cards always ask; the reasons finish
	/// macOS's "Arx is trying to …" prompt.
	@MainActor
	internal func configureAutofill(asksBeforeFillingPasswords: Bool) {
		setAutofillAuthentication(
			asksBeforeFillingPasswords ? .ask : .fillPasswordsWithoutAsking,
			String.localized(.appUI.autofill.passwordReason),
			String.localized(.appUI.autofill.cardReason)
		)
	}

	/// Settings › General › Autofill (DEV-893): addresses and cards, for ordinary profiles.
	@MainActor
	internal func configureAutofill(_ general: GeneralPreferences) {
		configureAutofill(asksBeforeFillingPasswords: general.asksBeforeFillingPasswords)
		setAutofillProducts(general.fillsAddresses, general.fillsPaymentCards)
	}
}

extension GeneralPreferences {
	/// Settings › General › Autofill's switches, observed together.
	internal var autofillSwitches: [Bool] {
		[asksBeforeFillingPasswords, fillsAddresses, fillsPaymentCards]
	}
}

/// Draws a tab's autofill suggestions (DEV-875, DEV-893) below its focused field, in
/// whichever window shows the tab: a main window, a Split View pane, Little Arx or a
/// Peek. The engine keeps the suggestions and every value; this only shows titles and
/// sends back the chosen index.
///
/// DEV-1487 adds Apple Passwords rows of Arx's own, which the engine never sees. While the list
/// shows, the arrow keys, Return and Escape are the list's: it moves the selection across the
/// engine's rows and Arx's alike, and tells the engine which of its own is chosen. Typing still
/// reaches the page and narrows Arx's rows to what the field holds; the engine narrows its own
/// and may hide them, and Arx's stay while the field keeps focus.
@MainActor
internal final class AutofillDropdown {
	/// Arx's own rows for a tab's focused login field.
	private struct Own {
		var tabID: BrowserCore.Tab.ID
		var field: ApplePasswordsAutofill.LoginField

		/// Every row for the site; the list shows those `field.value` matches.
		var items: [BrowserAutofillItem]
	}

	/// What asked to read the focused field again.
	private enum Probe {
		/// Focus moved: a click, Tab, the engine's report or its suggestions.
		case focus

		/// The person typed: narrow the rows, but never bring back rows Escape closed.
		case typing
	}

	private let store: StoreOf<AppFeature>
	private let client: BrowserEngineClient
	private let view: @MainActor (BrowserCore.Tab.ID) -> NSView?
	private let model: AutofillDropdownModel = .init()
	private let applePasswords: ApplePasswordsAutofill
	private var task: Task<Void, Never>?
	private var fieldTask: Task<Void, Never>?
	private var probeTask: Task<Void, Never>?
	private var panel: AutofillPanel?

	/// The engine's suggestions on screen.
	private var shown: BrowserAutofillSuggestions?

	/// Arx's rows on screen, or ready to show as the field's text changes.
	private var own: Own?

	/// The focused field each tab's engine last reported, where it reports them.
	private var reportedField: (tabID: BrowserCore.Tab.ID, bounds: CGRect)?

	/// The tab whose rows Escape closed; they come back when focus moves.
	private var closedByEscape: BrowserCore.Tab.ID?
	private var observers: [any NSObjectProtocol] = []
	private var monitor: Any?

	internal init(
		store: StoreOf<AppFeature>,
		client: BrowserEngineClient,
		view: @escaping @MainActor (BrowserCore.Tab.ID) -> NSView?
	) {
		self.store = store
		self.client = client
		self.view = view
		self.applePasswords = ApplePasswordsAutofill(store: store, client: client)
		model.accept = { [weak self] in self?.accept($0) }
		model.hover = { [weak self] in self?.hover($0) }
	}

	internal func start() {
		guard task == nil else { return }

		let events = client.autofillEvents()
		task = Task { @MainActor [weak self] in
			for await event in events {
				guard !Task.isCancelled else { break }
				self?.receive(event)
			}
		}
		let fields = client.autofillFieldEvents()
		fieldTask = Task { @MainActor [weak self] in
			for await event in fields {
				guard !Task.isCancelled else { break }
				self?.receive(event)
			}
		}
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel]) { [weak self] event in
			self?.handle(event) ?? event
		}
	}

	internal func stop() {
		task?.cancel()
		task = nil
		fieldTask?.cancel()
		fieldTask = nil
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
		dismiss()
	}

	// MARK: - Engine

	private func receive(_ event: BrowserAutofillEvent) {
		switch event {
		case let .shown(suggestions):
			applePasswordsLog.notice("engine: shown \(suggestions.items.count, privacy: .public) rows, login field \(ApplePasswordsAutofill.isLoginField(suggestions.items), privacy: .public)")
			if let own, own.tabID != suggestions.tabID { self.own = nil }
			if let shown, shown.tabID != suggestions.tabID {
				client.dismissAutofillSuggestions(shown.tabID, shown.session)
			}
			let selected = model.selected
			shown = suggestions
			model.selected = suggestions.selected ?? selected.flatMap { applePasswords.owns($0) ? $0 : nil }
			render()
			if own == nil || own?.tabID != suggestions.tabID {
				probe(suggestions.tabID, .focus, engineOffersLogins: ApplePasswordsAutofill.isLoginField(suggestions.items))
			}

		case let .hidden(tabID, session, open):
			applePasswordsLog.notice("engine: hidden")
			guard shown?.tabID == tabID, shown?.session == session else { return }
			shown = nil
			if let open {
				close()
				openSettings(open, tabID: tabID)
				return
			}
			// Typing that matches none of the engine's rows hides them; Arx's stay while the field
			// is still a login field.
			render()
			if own?.tabID == tabID { probe(tabID, .typing) }
		}
	}

	private func receive(_ event: BrowserAutofillFieldEvent) {
		switch event {
		case let .focused(tabID, field):
			applePasswordsLog.notice("field event: focused, \(Int(field.width), privacy: .public)x\(Int(field.height), privacy: .public) at \(Int(field.minX), privacy: .public),\(Int(field.minY), privacy: .public)")
			reportedField = (tabID, field)
			closedByEscape = nil
			probe(tabID, .focus)

		case let .blurred(tabID):
			applePasswordsLog.notice("field event: blurred")
			if reportedField?.tabID == tabID { reportedField = nil }
			guard own?.tabID == tabID else { return }
			probeTask?.cancel()
			own = nil
			render()
		}
	}

	// MARK: - Keys and the pointer

	/// Arrows, Return and Escape while the list shows; reads the field again after a key, a click
	/// or Tab that may have moved focus or changed its text.
	private func handle(_ event: NSEvent) -> NSEvent? {
		switch event.type {
		case .keyDown:
			return key(event)

		case .leftMouseDown:
			guard event.window !== panel else { return event }
			// The click lands first; read what it focused once the page has it.
			let clicked = tab(in: event.window, at: event.locationInWindow)
			applePasswordsLog.notice("click: \(clicked == nil ? "no tab" : "found tab", privacy: .public)")
			if let tabID = clicked {
				closedByEscape = nil
				probe(tabID, .focus, after: .milliseconds(80))
			} else if own != nil {
				own = nil
				render()
			}
			return event

		case .scrollWheel:
			// The field moves away from the list: Arx's rows close as the engine's do.
			if own != nil, event.window === tabWindow {
				own = nil
				render()
			}
			return event

		default:
			return event
		}
	}

	private func key(_ event: NSEvent) -> NSEvent? {
		let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
		let showing = panel?.isVisible == true && event.window === tabWindow && !model.items.isEmpty

		if showing, modifiers.isEmpty {
			switch event.keyCode {
			case 125, 126: // Down, Up
				move(event.keyCode == 125 ? 1 : -1)
				return nil
			case 36, 76: // Return, Enter
				guard let selected = model.selected, model.items.contains(where: { $0.id == selected }) else { return event }
				accept(selected)
				return nil
			case 53: // Escape
				closedByEscape = own?.tabID ?? shown?.tabID
				dismiss()
				return nil
			default:
				break
			}
		}

		guard modifiers.subtracting(.shift).isEmpty else { return event }
		if event.keyCode == 48 { // Tab
			if let tabID = tab(in: event.window) {
				closedByEscape = nil
				probe(tabID, .focus, after: .milliseconds(80))
			}
		} else if let tabID = own?.tabID, event.window === tabWindow {
			probe(tabID, .typing, after: .milliseconds(60))
		}
		return event
	}

	/// Moves the selection through the list as shown, wrapping at either end.
	private func move(_ step: Int) {
		let order = AutofillSuggestionList.order(model.items)
		guard !order.isEmpty else { return }

		let current = model.selected.flatMap { selected in order.firstIndex { $0.id == selected } }
		let next = current.map { ($0 + step + order.count) % order.count } ?? (step > 0 ? 0 : order.count - 1)
		hover(order[next].id)
	}

	// MARK: - Arx's rows

	/// Reads the tab's focused field and shows Arx's rows for it, or takes them away.
	private func probe(
		_ tabID: BrowserCore.Tab.ID,
		_ reason: Probe,
		engineOffersLogins: Bool = false,
		after delay: Duration = .zero
	) {
		guard applePasswords.offers(in: tabID) else {
			applePasswordsLog.notice("probe (\(String(describing: reason), privacy: .public)): tab doesn't offer Apple Passwords")
			if own != nil {
				own = nil
				render()
			}
			return
		}
		if reason == .focus, closedByEscape == tabID {
			applePasswordsLog.notice("probe: skipped, closed by Escape")
			return
		}

		probeTask?.cancel()
		probeTask = Task { @MainActor [weak self] in
			if delay > .zero { try? await Task.sleep(for: delay) }
			guard let self, !Task.isCancelled else { return }

			let scale = view(tabID)?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
			var field = await applePasswords.probe(tabID, backingScale: scale)
			guard !Task.isCancelled else { return }

			// A login form in a frame: only the engine can tell, and its suggestions say where.
			if field == nil, engineOffersLogins, let shown, shown.tabID == tabID {
				field = .init(bounds: shown.field, isRightToLeft: shown.isRightToLeft, value: "", isPassword: true)
			}
			guard var field else {
				applePasswordsLog.notice("probe (\(String(describing: reason), privacy: .public)): no login field")
				if own?.tabID == tabID || reason == .focus {
					own = nil
					render()
				}
				return
			}
			if reason == .typing, own?.tabID != tabID || closedByEscape == tabID {
				applePasswordsLog.notice("probe (typing): skipped, no rows open")
				return
			}

			// The engine measures the field exactly, frames and zoom included.
			if let reported = reportedField, reported.tabID == tabID {
				applePasswordsLog.notice("probe: using the engine's bounds, \(Int(reported.bounds.width), privacy: .public)x\(Int(reported.bounds.height), privacy: .public) at \(Int(reported.bounds.minX), privacy: .public),\(Int(reported.bounds.minY), privacy: .public)")
				field.bounds = reported.bounds
			}

			let items: [BrowserAutofillItem]
			if let own, own.tabID == tabID, reason == .typing {
				items = own.items
			} else {
				items = await applePasswords.items(in: tabID)
				guard !Task.isCancelled else {
					applePasswordsLog.notice("probe: cancelled while reading rows")
					return
				}
			}
			applePasswordsLog.notice("probe: \(items.count, privacy: .public) rows of ours")
			own = Own(tabID: tabID, field: field, items: items)
			render()
		}
	}

	// MARK: - The list

	/// Shows the engine's rows and Arx's for one tab, or closes the list when there are none.
	private func render() {
		let tabID = shown?.tabID ?? own?.tabID
		let ownItems = own.flatMap { own in
			own.tabID == tabID
				? ApplePasswordsAutofill.filter(own.items, pairID: applePasswords.pairID, value: own.field.value)
				: nil
		} ?? []
		var items = shown?.items ?? []
		items.removeAll { $0.kind == .applePassword }
		items.insert(contentsOf: ownItems, at: AutofillSuggestionList.applePasswordsIndex(in: items))

		guard let tabID, !items.isEmpty else {
			applePasswordsLog.notice("render: no items (ours \(ownItems.count, privacy: .public), own set \(self.own != nil, privacy: .public))")
			hidePanel()
			return
		}
		guard let view = view(tabID) else {
			applePasswordsLog.notice("render: no view")
			dismiss()
			return
		}
		guard
			let window = view.window,
			window.isVisible, !window.isMiniaturized,
			!view.isHiddenOrHasHiddenAncestor
		else {
			// Nowhere to show them: the page keeps its field, the engine forgets them.
			applePasswordsLog.notice("render: window hidden (window \(view.window != nil, privacy: .public), visible \(view.window?.isVisible ?? false, privacy: .public), view hidden \(view.isHiddenOrHasHiddenAncestor, privacy: .public))")
			dismiss()
			return
		}

		let suggestions = BrowserAutofillSuggestions(
			tabID: tabID,
			session: shown?.session ?? 0,
			field: shown?.field ?? own?.field.bounds ?? .zero,
			isRightToLeft: shown?.isRightToLeft ?? own?.field.isRightToLeft ?? false,
			selected: nil,
			items: items
		)
		guard let frame = Self.frame(for: suggestions, in: view, window: window) else {
			// Nowhere to show them: the page keeps its field, the engine forgets them.
			let field = suggestions.field
			applePasswordsLog.notice("render: frame nil, field \(Int(field.width), privacy: .public)x\(Int(field.height), privacy: .public) at \(Int(field.minX), privacy: .public),\(Int(field.minY), privacy: .public) in view \(Int(view.bounds.width), privacy: .public)x\(Int(view.bounds.height), privacy: .public), flipped \(view.isFlipped, privacy: .public)")
			dismiss()
			return
		}

		model.items = items
		if let selected = model.selected, !items.contains(where: { $0.id == selected }) { model.selected = nil }

		let panel = self.panel ?? makePanel()
		if panel.parent !== window {
			panel.parent?.removeChildWindow(panel)
			observe(window)
			window.addChildWindow(panel, ordered: .above)
		}
		panel.setFrame(frame, display: true)
		panel.orderFront(nil)
		applePasswordsLog.notice("render: shown \(items.count, privacy: .public) rows (ours \(ownItems.count, privacy: .public))")
	}

	private func accept(_ id: BrowserAutofillItem.ID) {
		// Ours: the engine never knew the row, so it only forgets its own suggestions.
		if applePasswords.owns(id), let tabID = own?.tabID ?? shown?.tabID {
			let window = view(tabID)?.window
			applePasswords.accept(id, tabID: tabID, window: window) { [weak self] in
				// Paired: offer the accounts for the field the person is still in.
				self?.probe(tabID, .focus)
			}
			dismiss()
			return
		}

		guard let shown else { return }

		if !client.acceptAutofillSuggestion(shown.tabID, shown.session, id) {
			dismiss()
		}
	}

	private func hover(_ id: BrowserAutofillItem.ID?) {
		model.selected = id
		guard let shown else { return }

		client.selectAutofillSuggestion(shown.tabID, shown.session, id.flatMap { applePasswords.owns($0) ? nil : $0 })
	}

	/// Closes the list and tells the engine, for the app's own reasons.
	private func dismiss() {
		if let shown { client.dismissAutofillSuggestions(shown.tabID, shown.session) }
		close()
	}

	private func close() {
		probeTask?.cancel()
		probeTask = nil
		shown = nil
		own = nil
		applePasswords.reset()
		hidePanel()
	}

	private func hidePanel() {
		model.items = []
		model.selected = nil
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers.removeAll()
		guard let panel else { return }

		panel.parent?.removeChildWindow(panel)
		panel.orderOut(nil)
	}

	/// The window of the tab whose list shows.
	private var tabWindow: NSWindow? {
		(shown?.tabID ?? own?.tabID).flatMap { view($0)?.window }
	}

	/// The tab, in a profile whose Autofill choice offers Apple Passwords (DEV-1492), whose page is
	/// under `point`, or, without a point, holds the window's focus.
	private func tab(
		in window: NSWindow?,
		at point: NSPoint? = nil
	) -> BrowserCore.Tab.ID? {
		guard let window else { return nil }

		let settings: SignInSettings = .saved
		let responder = window.firstResponder as? NSView
		return store.state.workspace.tabs.first { tab in
			guard
				settings.autofill(for: tab.profileID).offersApplePasswords(paired: true),
				let page = view(tab.id),
				page.window === window
			else { return false }

			if let point {
				return !page.isHiddenOrHasHiddenAncestor && page.bounds.contains(page.convert(point, from: nil))
			}
			return responder.map { $0 === page || $0.isDescendant(of: page) } ?? false
		}?.id
	}

	private func makePanel() -> AutofillPanel {
		let panel = AutofillPanel(content: NSHostingView(rootView: AutofillSuggestionList(model: model)))
		self.panel = panel
		return panel
	}

	/// The window going away, moving to the back or changing size ends the suggestions,
	/// as the page losing focus does.
	private func observe(_ window: NSWindow) {
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers = [
			NSWindow.didResignKeyNotification,
			NSWindow.willCloseNotification,
			NSWindow.didResizeNotification,
			NSWindow.didMiniaturizeNotification,
		].map { name in
			NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.dismiss() }
			}
		}
	}

	private func openSettings(
		_ list: BrowserAutofillList,
		tabID: BrowserCore.Tab.ID
	) {
		let profileID = client.snapshot(tabID)?.nativeProfileID
			?? store.state.workspace.tabs.first(where: { $0.id == tabID })?.profileID
		store.send(.ui(.openSettings))
		guard let profileID else { return }

		switch list {
		case .passwords:
			store.send(.settings(.profileData(.ui(.showSavedPasswords(profileID)))))
		case .addresses, .cards:
			store.send(.settings(.profileData(.ui(.showAutofill(profileID)))))
		}
	}

	/// Below the field, or above it when the screen has no room below; never off screen.
	internal static func frame(
		for suggestions: BrowserAutofillSuggestions,
		in view: NSView,
		window: NSWindow
	) -> NSRect? {
		let field = suggestions.field
		let local = view.isFlipped
		? field
		: NSRect(x: field.minX, y: view.bounds.height - field.maxY, width: field.width, height: field.height)
		guard view.bounds.intersects(local) else { return nil }

		let anchor = window.convertToScreen(view.convert(local, to: nil))
		let size = AutofillSuggestionList.size(items: suggestions.items, fieldWidth: field.width)
		var origin = NSPoint(
			x: suggestions.isRightToLeft ? anchor.maxX - size.width : anchor.minX,
			y: anchor.minY - AutofillSuggestionList.gap - size.height
		)
		if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
			if origin.y < visible.minY { origin.y = anchor.maxY + AutofillSuggestionList.gap }
			origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
			origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
		}
		return NSRect(origin: origin, size: size)
	}
}

/// Never key: typing, arrows and Return stay with the page's field.
internal final class AutofillPanel: NSPanel {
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
		animationBehavior = .utilityWindow
		contentView = content
		setAccessibilityLabel(String.localized(.appUI.autofill.suggestions))
	}

	override internal var canBecomeKey: Bool { false }
	override internal var canBecomeMain: Bool { false }
}

@MainActor
@Observable
internal final class AutofillDropdownModel {
	internal var items: [BrowserAutofillItem] = []
	internal var selected: BrowserAutofillItem.ID?

	@ObservationIgnored
	internal var accept: (BrowserAutofillItem.ID) -> Void = { _ in }

	@ObservationIgnored
	internal var hover: (BrowserAutofillItem.ID?) -> Void = { _ in }
}

internal struct AutofillSuggestionList: View {
	internal static let gap: CGFloat = 4
	private static let padding: CGFloat = 5
	private static let rowHeight: CGFloat = 28
	private static let detailedRowHeight: CGFloat = 40
	private static let divider: CGFloat = 9
	private static let visibleRows: Int = 8

	internal let model: AutofillDropdownModel

	/// The rows in the order the list shows them: the entries, then the Manage rows below the line.
	internal static func order(_ items: [BrowserAutofillItem]) -> [BrowserAutofillItem] {
		items.filter { !$0.isManage } + items.filter(\.isManage)
	}

	/// Where Arx's Apple Passwords rows go among the engine's: above its saved passwords, which
	/// Auto puts below every other row (DEV-1492), so they read passkeys, Apple Passwords, saved
	/// passwords. After the engine's entries when it shows no saved passwords.
	internal static func applePasswordsIndex(in items: [BrowserAutofillItem]) -> Int {
		items.firstIndex { $0.kind == .password }
			?? items.firstIndex(where: \.isManage)
			?? items.endIndex
	}

	internal var body: some View {
		let entries = model.items.filter { !$0.isManage }
		let manage = model.items.filter(\.isManage)
		VStack(spacing: 0) {
			ScrollViewReader { proxy in
				ScrollView(.vertical) {
					VStack(spacing: 0) {
						ForEach(entries) { row($0).id($0.id) }
					}
				}
				.scrollIndicators(entries.count > Self.visibleRows ? .automatic : .never)

				// Keep the arrow keys' choice in view.
				.onChange(of: model.selected) { _, selected in
					guard let selected, entries.contains(where: { $0.id == selected }) else { return }
					proxy.scrollTo(selected)
				}
			}
			if !manage.isEmpty {
				Divider().padding(.vertical, 4)
				ForEach(manage) { row($0) }
			}
		}
		.padding(Self.padding)
		.background(.regularMaterial, in: .rect(cornerRadius: 10, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(.separator, lineWidth: 0.5)
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(Text(localized: .appUI.autofill.suggestions))
	}

	private func row(_ item: BrowserAutofillItem) -> some View {
		HStack(spacing: 8) {
			Image(systemName: item.symbol)
				.foregroundStyle(.secondary)
				.frame(width: 18)
			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: item.title)
					.lineLimit(1)
				if let subtitle = item.subtitle {
					Text(verbatim: subtitle)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
			Spacer(minLength: 0)
		}
		.padding(.horizontal, 8)
		.frame(height: item.subtitle == nil ? Self.rowHeight : Self.detailedRowHeight)
		.background(
			model.selected == item.id ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
			in: .rect(cornerRadius: 6, style: .continuous)
		)
		.contentShape(.rect)
		.onHover { model.hover($0 ? item.id : nil) }
		.onTapGesture { model.accept(item.id) }
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
		.accessibilityAction { model.accept(item.id) }
	}

	internal static func size(
		items: [BrowserAutofillItem],
		fieldWidth: CGFloat
	) -> CGSize {
		let entries = items.filter { !$0.isManage }
		let manage = items.filter(\.isManage)
		let height = { (item: BrowserAutofillItem) in item.subtitle == nil ? rowHeight : detailedRowHeight }
		var total = entries.prefix(visibleRows).map(height).reduce(0, +)
		if !manage.isEmpty { total += divider + manage.map(height).reduce(0, +) }
		return CGSize(
			width: min(max(fieldWidth, 240), 420),
			height: total + padding * 2
		)
	}
}

extension BrowserAutofillItem {
	internal var isManage: Bool {
		if case .manage = kind { true } else { false }
	}

	internal var symbol: String {
		switch kind {
		case .password: "key.fill"
		case .passkey: "person.badge.key.fill"
		case .applePassword: "key.icloud.fill"
		case .address: "house"
		case .card: "creditcard"
		case .text: "clock.arrow.circlepath"
		case .undo: "arrow.uturn.backward"
		case .manage: "gearshape"
		}
	}
}
