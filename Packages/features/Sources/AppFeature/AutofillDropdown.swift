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
/// sends back the chosen index. Arrow keys, Return and Escape stay with the page and
/// reach the engine natively.
///
/// DEV-1487 (experiment builds only): Apple Passwords rows come the same way. Arx's sign-in
/// provider, started and stopped with the list, answers the engine's asks, and the engine shows the
/// rows with its own. Other builds never register a provider.
@MainActor
internal final class AutofillDropdown {
	private let store: StoreOf<AppFeature>
	private let client: BrowserEngineClient
	private let view: @MainActor (BrowserCore.Tab.ID) -> NSView?
	private let model: AutofillDropdownModel = .init()
	private var task: Task<Void, Never>?
	private var panel: AutofillPanel?
	private var shown: BrowserAutofillSuggestions?
	private var observers: [any NSObjectProtocol] = []
	private let signIn: SignInProvider
	private lazy var keyButton: AutofillKeyButton = .init(client: client, view: view)

	internal init(
		store: StoreOf<AppFeature>,
		client: BrowserEngineClient,
		view: @escaping @MainActor (BrowserCore.Tab.ID) -> NSView?
	) {
		self.store = store
		self.client = client
		self.view = view
		self.signIn = SignInProvider(store: store, client: client, window: { view($0)?.window })
		signIn.key = { [weak self] tabID, request, field, rtl in
			self?.keyButton.show(tabID: tabID, request: request, field: field, isRightToLeft: rtl)
		}
		model.accept = { [weak self] in self?.accept($0) }
		model.hover = { [weak self] in self?.hover($0) }
		#if APPLE_PASSWORDS_EXPERIMENT
		// DEV-1531: a strong password filled from Apple Passwords shows over its tab's page.
		signIn.pageView = view
		if GeneratedPasswords.shared.reveal == nil { GeneratedPasswords.shared.reveal = GeneratedPasswordReveal() }
		#endif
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
		signIn.start()
	}

	internal func stop() {
		task?.cancel()
		task = nil
		signIn.stop()
		keyButton.hide()
		dismiss()
	}

	private func receive(_ event: BrowserAutofillEvent) {
		switch event {
		case let .shown(suggestions):
			signInLog.notice("list: shown, session \(suggestions.session, privacy: .public), \(Self.shape(suggestions), privacy: .public), \(suggestions.items.count, privacy: .public) rows, by kind: \(Self.kinds(suggestions.items), privacy: .public); footer: \(Self.kinds(suggestions.items.filter(\.isAction)), privacy: .public)")
			if suggestions.anotherDeviceWithheld {
				signInLog.notice("list: no passkey from another device, the request has no security key or phone flow, session \(suggestions.session, privacy: .public)")
			}
			present(suggestions)

		case let .hidden(tabID, session, open, reason):
			signInLog.notice("list: gone (\(reason ?? "unknown", privacy: .public)), session \(session, privacy: .public), on screen \(self.shown?.tabID == tabID && self.shown?.session == session, privacy: .public)")
			guard shown?.tabID == tabID, shown?.session == session else { return }
			close()
			if let open { openSettings(open, tabID: tabID) }
		}
	}

	/// For the log (DEV-1487): whose list it is, the key's (it stays below the field) or a field's,
	/// grouped or flat, and its source rows; counts only.
	internal static func shape(_ suggestions: BrowserAutofillSuggestions) -> String {
		let sources: Int = suggestions.items.filter(\.isSource).count
		let owner: String = suggestions.staysBelow ? "key" : "field"
		guard AutofillSuggestionList.isGrouped(suggestions.items, engine: suggestions.isGrouped) else {
			return "\(owner) list flat"
		}
		let first: Bool = AutofillSuggestionList.entries(suggestions.items).first?.isSource ?? false
		return "\(owner) list grouped\(first ? ", sources first" : ""), \(sources) source rows"
	}

	/// Counts by kind for the log, such as "password 2, text 7": kinds only, nothing from the page.
	internal static func kinds(_ items: [BrowserAutofillItem]) -> String {
		var counts: [String: Int] = [:]
		for item in items {
			let name: String = switch item.kind {
			case .password: "password"
			case .passkey: "passkey"
			case .applePassword: "applePassword"
			case .address: "address"
			case .card: "card"
			case .text: "text"
			case .listed: "listed"
			case .undo: "undo"
			case .manage: "manage"
			case .passkeyFromAnotherDevice: "anotherDevice"
			case .openPasswords: "openPasswords"
			case .source: "source"
			case .back: "back"
			}
			counts[name, default: 0] += 1
		}
		return counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
	}

	private func present(_ suggestions: BrowserAutofillSuggestions) {
		guard
			let view = view(suggestions.tabID),
			let window = view.window,
			window.isVisible, !window.isMiniaturized,
			!view.isHiddenOrHasHiddenAncestor,
			let frame = Self.frame(for: suggestions, in: view, window: window)
		else {
			// Nowhere to show them: the page keeps its field, the engine forgets them.
			signInLog.notice("list: nowhere to show session \(suggestions.session, privacy: .public)")
			client.dismissAutofillSuggestions(suggestions.tabID, suggestions.session)
			if shown?.tabID == suggestions.tabID { close() }
			return
		}

		if let shown, shown.tabID != suggestions.tabID {
			client.dismissAutofillSuggestions(shown.tabID, shown.session)
		}
		shown = suggestions
		model.items = suggestions.items
		model.selected = suggestions.selected
		model.isGrouped = suggestions.isGrouped
		model.passkeysFromArx = profileID(suggestions.tabID).map { SignInSettings.saved.passkeys(for: $0) == .chromium } ?? false

		let panel = self.panel ?? makePanel()
		if panel.parent !== window {
			panel.parent?.removeChildWindow(panel)
			observe(window)
			window.addChildWindow(panel, ordered: .above)
		}
		panel.setFrame(frame, display: true)
		panel.orderFront(nil)
	}

	private func accept(_ id: BrowserAutofillItem.ID) {
		guard let shown else {
			signInLog.notice("accept: row \(id, privacy: .public) with no list shown")
			return
		}

		let accepted = client.acceptAutofillSuggestion(shown.tabID, shown.session, id)
		signInLog.notice("accept: row \(id, privacy: .public), session \(shown.session, privacy: .public), engine took it \(accepted, privacy: .public)")
		if !accepted {
			client.dismissAutofillSuggestions(shown.tabID, shown.session)
			close()
		}
	}

	private func hover(_ id: BrowserAutofillItem.ID?) {
		guard let shown else { return }

		model.selected = id
		client.selectAutofillSuggestion(shown.tabID, shown.session, id)
	}

	/// Closes the panel and tells the engine, for the app's own reasons.
	private func dismiss() {
		if let shown { client.dismissAutofillSuggestions(shown.tabID, shown.session) }
		close()
	}

	private func close() {
		shown = nil
		model.items = []
		model.selected = nil
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers.removeAll()
		guard let panel else { return }

		panel.parent?.removeChildWindow(panel)
		panel.orderOut(nil)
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
				MainActor.assumeIsolated {
					signInLog.notice("list: closed by the app, \(name.rawValue, privacy: .public)")
					self?.dismiss()
				}
			}
		}
	}

	/// The tab's profile, as the engine or the workspace knows it.
	private func profileID(_ tabID: BrowserCore.Tab.ID) -> Profile.ID? {
		client.snapshot(tabID)?.nativeProfileID
			?? store.state.workspace.tabs.first(where: { $0.id == tabID })?.profileID
	}

	private func openSettings(
		_ list: BrowserAutofillList,
		tabID: BrowserCore.Tab.ID
	) {
		// The Passwords app, not a Settings list (DEV-1487).
		if list == .passwordsApp {
			Self.openPasswordsApp()
			return
		}
		let profileID = profileID(tabID)
		store.send(.ui(.openSettings))
		guard let profileID else { return }

		switch list {
		case .passwords:
			store.send(.settings(.profileData(.ui(.showSavedPasswords(profileID)))))
		case .addresses, .cards:
			store.send(.settings(.profileData(.ui(.showAutofill(profileID)))))
		case .passwordsApp:
			break
		}
	}

	private static func openPasswordsApp() {
		guard !PasswordsApp.open() else { return }

		signInLog.notice("list: the Passwords app wasn't found")
	}

	/// Below the field, or above it when the screen has no room below; never off screen. A list
	/// Arx's key opened stays below, over the extension's list (DEV-1487): never above.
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
		let size = AutofillSuggestionList.size(
			items: suggestions.items,
			fieldWidth: field.width,
			grouped: suggestions.isGrouped
		)
		var origin = NSPoint(
			x: suggestions.isRightToLeft ? anchor.maxX - size.width : anchor.minX,
			y: anchor.minY - AutofillSuggestionList.gap - size.height
		)
		if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
			if origin.y < visible.minY, !suggestions.staysBelow { origin.y = anchor.maxY + AutofillSuggestionList.gap }
			origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
			if !suggestions.staysBelow {
				origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
			}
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

	/// The profile's passkeys come from its own authenticator ("Use passkeys from" is Chromium):
	/// the Passkeys source takes Arx's icon, not the Passwords app's (DEV-1487).
	internal var passkeysFromArx: Bool = false

	/// The engine grouped the list by source (DEV-1487).
	internal var isGrouped: Bool = false

	@ObservationIgnored
	internal var accept: (BrowserAutofillItem.ID) -> Void = { _ in }

	@ObservationIgnored
	internal var hover: (BrowserAutofillItem.ID?) -> Void = { _ in }
}

/// The list below a focused field. Every row is the passkey row's: a symbol, the account or value,
/// and a second line saying where it comes from, so saved passwords, passkeys, addresses, cards
/// and Arx's Apple Passwords rows read as one list. Rows touch: the gap between two highlights is
/// padding inside each row, and the list's inset is padding on the scrolled content (DESIGN.md).
internal struct AutofillSuggestionList: View {
	internal static let gap: CGFloat = 4

	/// The rows above the line, in the engine's order. The engine sends the Manage rows last and
	/// moves the arrow keys' selection through its list in order, so the list shows rows in the order
	/// the arrows reach them, its own and Arx's Apple Passwords rows alike (DEV-1487).
	internal static func entries(_ items: [BrowserAutofillItem]) -> [BrowserAutofillItem] {
		items.filter { !$0.isAction }
	}

	/// Between the list's edge and the first and last highlight.
	private static let inset: CGFloat = 4
	private static let divider: CGFloat = 9
	private static let visibleRows: Int = 8

	internal let model: AutofillDropdownModel

	internal var body: some View {
		let entries = Self.entries(model.items)
		let manage = model.items.filter(\.isAction)
		let header = Self.header(entries, grouped: grouped)
		let rows = header == nil ? entries : Array(entries.dropFirst())
		VStack(spacing: 0) {
			if let header {
				// Inside a source, its name stays at the top while its rows scroll and pass under it,
				// through a thin material: a plain bar, no soft edge (Max, DEV-1487). An inset, so
				// the scroll view starts its rows below it and AppKit adds no edge effect of its own.
				scroll(rows, manage: manage, top: false, extra: Self.tucksRowsUnderHeader ? Self.tuck : 0)
					.safeAreaInset(edge: .top, spacing: 0) {
						row(header)
							.padding(.horizontal, Self.inset)
							// As much room below the name as above it (Max).
							.padding(.vertical, Self.inset)
							// Its top corners follow the list's, so they never poke out of them; its bottom
							// is a straight edge across the list's full width (Max).
							.background(.thinMaterial, in: Self.headerShape)
							.overlay(alignment: .bottom) {
								if Self.tucksRowsUnderHeader {
									HeaderTuck(radius: Self.tuck)
										.fill(.thinMaterial, style: FillStyle(eoFill: true))
										.frame(height: Self.tuck)
										.offset(y: Self.tuck)
										.allowsHitTesting(false)
								}
							}
					}
					.scrollEdgeEffectHidden(true, for: .top)
			} else {
				scroll(rows, manage: manage, top: true)
			}
			if !manage.isEmpty {
				// The footer stays put while the results scroll; its line runs edge to edge (Max).
				footerDivider
				VStack(spacing: 0) {
					ForEach(manage) { row($0) }
				}
				.padding([.horizontal, .bottom], Self.inset)
			}
		}
		.background(.regularMaterial, in: .rect(cornerRadius: Self.cornerRadius, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
				.strokeBorder(.separator, lineWidth: 0.5)
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(Text(localized: .appUI.autofill.suggestions))
	}

	/// Max's "maybe": the header's lower edge curves the other way, so the rows below read as a card
	/// tucked under it. Off: a straight edge. Tests render both.
	internal static var tucksRowsUnderHeader: Bool = false

	/// The list's corners.
	internal static let cornerRadius: CGFloat = 10

	/// A source's pinned header: the list's top corners, a straight bottom edge (Max, DEV-1487).
	internal static let headerShape: UnevenRoundedRectangle = .init(
		topLeadingRadius: cornerRadius,
		topTrailingRadius: cornerRadius,
		style: .continuous
	)
	private static let tuck: CGFloat = 6

	/// The rows, scrolling: below the list's top inset, or right below a pinned header.
	private func scroll(
		_ rows: [BrowserAutofillItem],
		manage: [BrowserAutofillItem],
		top: Bool,
		extra: CGFloat = 0
	) -> some View {
		ScrollViewReader { proxy in
			ScrollView(.vertical) {
				VStack(spacing: 0) {
					ForEach(Array(rows.enumerated()), id: \.element.id) { position, item in
						// Results, then the sources to open below them (Auto, DEV-1487).
						if Self.dividesBefore(position, in: rows) { divider }
						row(item).id(item.id)
					}
				}
				.padding(.horizontal, Self.inset)
				.padding(.top, top ? Self.inset : extra)
				.padding(.bottom, manage.isEmpty ? Self.inset : 0)
			}
			.scrollIndicators(rows.count > Self.visibleRows ? .automatic : .never)

			// The arrow keys choose natively; keep their choice in view, with its padding.
			.onChange(of: model.selected) { _, selected in
				guard let selected, rows.contains(where: { $0.id == selected }) else { return }
				proxy.scrollTo(selected)
			}
		}
	}

	/// A source's name heading its rows, which stays at the top while they scroll (DEV-1487).
	internal static func header(
		_ entries: [BrowserAutofillItem],
		grouped: Bool
	) -> BrowserAutofillItem? {
		guard let first = entries.first, AutofillRowContent(first, grouped: grouped).isHeader else { return nil }
		return first
	}

	/// A line before the first source that follows results: Auto's other sources (DEV-1487).
	internal static func dividesBefore(_ position: Int, in entries: [BrowserAutofillItem]) -> Bool {
		guard position > 0, entries[position].isSource else { return false }
		let previous = entries[position - 1]
		return !previous.isSource && !AutofillRowContent(previous).isHeader
	}

	/// Above the footer of actions, across the whole list: it ends the scrolling part.
	private var footerDivider: some View {
		Divider()
			.padding(.vertical, (Self.divider - 1) / 2)
	}

	private var divider: some View {
		Divider()
			.padding(.vertical, (Self.divider - 1) / 2)
			.padding(.horizontal, Self.inset + AutofillSuggestionRow.horizontalPadding)
	}

	/// Whether the list is grouped by source: the engine says so (DEV-1487). Rows say so too, for
	/// lists the engine didn't mark (previews, tests): a source, the row back to them, or the row
	/// that opens the Passwords app, which the profile can turn off.
	internal static func isGrouped(_ items: [BrowserAutofillItem], engine: Bool = false) -> Bool {
		engine || items.contains { item in
			switch item.kind {
			case .openPasswords, .source, .back: true
			default: false
			}
		}
	}

	private var grouped: Bool { Self.isGrouped(model.items, engine: model.isGrouped) }

	private func row(_ item: BrowserAutofillItem) -> some View {
		AutofillSuggestionRow(
			content: .init(item, grouped: grouped, passkeysFromArx: model.passkeysFromArx),
			isSelected: model.selected == item.id
		)
			.onHover { model.hover($0 ? item.id : nil) }
			.onTapGesture { model.accept(item.id) }
			.accessibilityAction { model.accept(item.id) }
	}

	internal static func size(
		items: [BrowserAutofillItem],
		fieldWidth: CGFloat,
		grouped engine: Bool = false
	) -> CGSize {
		let entries = items.filter { !$0.isAction }
		let manage = items.filter(\.isAction)
		let grouped = isGrouped(items, engine: engine)
		let height = { (item: BrowserAutofillItem) in AutofillSuggestionRow.height(AutofillRowContent(item, grouped: grouped)) }
		var total = inset * 2 + entries.prefix(visibleRows).map(height).reduce(0, +)
		// A source's pinned name has the list's inset below it too.
		if header(entries, grouped: grouped) != nil { total += inset + (tucksRowsUnderHeader ? tuck : 0) }
		let visible = Array(entries.prefix(visibleRows))
		total += CGFloat(visible.indices.filter { dividesBefore($0, in: visible) }.count) * divider
		if !manage.isEmpty { total += divider + manage.map(height).reduce(0, +) }
		return CGSize(
			width: min(max(fieldWidth, 240), 420),
			height: total
		)
	}
}

/// The material below a pinned header's straight edge at the two corners only: a band less a
/// rounded rectangle's top corners, filled even-odd, so the rows below look like a card with
/// rounded top corners tucked under the header.
internal struct HeaderTuck: Shape {
	internal var radius: CGFloat

	internal func path(in rect: CGRect) -> Path {
		var path = Path(rect)
		path.addRoundedRect(
			in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + radius),
			cornerSize: CGSize(width: radius, height: radius),
			style: .continuous
		)
		return path
	}
}

/// What one suggestion row shows. Every row but Manage has the passkey row's second line naming its
/// type and where it comes from, as Chromium writes "Passkey • Apple Passwords": a saved password,
/// address or card says Arx, or the site, address or expiry the engine gave; text typed before,
/// the page's own suggestions and Undo say what they are. Apple Passwords rows bring their own.
internal struct AutofillRowContent: Equatable {
	/// An app's icon in place of a symbol, as Max's frame draws the action rows (DEV-1487).
	internal enum Picture: Equatable {
		/// Chromium's mark alone, tinted as a symbol: the passwords saved in the profile.
		case chromium

		/// The Passwords app's own icon, in colour.
		case passwordsApp
	}

	internal var symbol: String
	internal var picture: Picture?

	/// Max's icons (DEV-1487), in experiment builds: the leading icon is the row's store, the
	/// Passwords app's or Arx's plain icon; nil keeps `picture` or `symbol`.
	internal var icon: SignInIcon?

	/// The row's type as a bare glyph at its trailing edge (DEV-1487): a fingerprint for a password,
	/// a key for a passkey, and so on. Nil for none.
	internal var typeGlyph: String?

	/// A single line in a full 40 pt row: the action rows of a grouped sign-in list (DEV-1487).
	internal var isTall: Bool = false
	internal var title: String
	internal var subtitle: String?

	/// A source opens to its rows: a chevron at the trailing edge says so (DEV-1487).
	internal var opens: Bool = false

	/// The thin header over a source's rows: the source's name, small and semibold, with no back
	/// chevron (Max, DEV-1487). It stays at the top while the rows scroll under it. Clicking it goes
	/// back, as Left and Escape do; it's never highlighted, and the arrow keys pass it.
	internal var isHeader: Bool = false

	/// `grouped` for a sign-in list grouped by source (DEV-1487), whose action rows take Max's
	/// titles, icons and full height.
	/// `passkeysFromArx` when the profile's passkeys come from its own authenticator, not Apple
	/// Passwords: the Passkeys source then takes Arx's icon (DEV-1487).
	internal init(_ item: BrowserAutofillItem, grouped: Bool = false, passkeysFromArx: Bool = false) {
		symbol = item.symbol
		title = item.title
		let detail: String? = item.subtitle
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.flatMap { $0.isEmpty ? nil : $0 }
		let source: String = detail ?? String.localized(.appUI.autofill.arxSource)
		subtitle = switch item.kind {
		case .password: String.localized(.appUI.autofill.rowPassword(source))
		case .address: String.localized(.appUI.autofill.rowAddress(source))
		case .card: String.localized(.appUI.autofill.rowCard(source))
		case .passkey, .applePassword: detail
		case .text: String.localized(.appUI.autofill.rowTypedBefore)
		case .listed: String.localized(.appUI.autofill.rowFromThisPage)
		case .undo: String.localized(.appUI.autofill.rowUndo)
		case .manage, .passkeyFromAnotherDevice, .openPasswords: nil
		case let .source(_, count): String.localized(.appUI.autofill.sourceCount(count))
		case .back: nil
		}
		switch item.kind {
		case let .source(source, _):
			title = source.title
			opens = true
			// Arx's saved passwords: Chromium's mark, as Manage Passwords; key.fill is Arx's key (Max).
			if source == .saved { picture = .chromium }
		case .password:
			picture = .chromium
		#if APPLE_PASSWORDS_EXPERIMENT
		case .applePassword where item.title == String.localized(.appUI.autofill.applePasswordsPair):
			// Arx's own row to pair, by its own title: the Passwords app's icon (Max).
			picture = .passwordsApp
		#endif
		case let .back(source):
			title = source.title
			isHeader = true
		case .passkeyFromAnotherDevice:
			title = String.localized(.appUI.autofill.passkeyFromAnotherDevice)
		case .openPasswords:
			title = String.localized(.appUI.autofill.openPasswords)
			picture = .passwordsApp
		case .manage(.passwords):
			// Arx adds the row the engine leaves out, titled here in Arx's language (DEV-1487); a
			// grouped list draws it tall, with Chromium's mark.
			title = String.localized(.appUI.autofill.managePasswords)
			if grouped { picture = .chromium }
		default:
			break
		}
		isTall = grouped && item.isAction
		if SignInIcon.isInUse {
			#if APPLE_PASSWORDS_EXPERIMENT
			let pairing: Bool = item.title == String.localized(.appUI.autofill.applePasswordsPair)
			#else
			let pairing: Bool = false
			#endif
			let icons = Self.icons(for: item, pairing: pairing, passkeysFromArx: passkeysFromArx)
			icon = icons.store
			typeGlyph = icons.type.map(AutofillTrailingGlyph.symbol(for:))
		}
	}

	/// Max's rule for the list (DEV-1487): the leading icon says where a row comes from, the
	/// Passwords app's for Apple Passwords and Arx's for Chromium's own stores, and a trailing glyph
	/// says what it is. A passkey's store comes from the engine's record of the credential, never its
	/// kind. Nil where his set has nothing, which keeps today's symbol.
	internal static func icons(
		for item: BrowserAutofillItem,
		pairing: Bool = false,
		passkeysFromArx: Bool = false
	) -> (store: SignInIcon?, type: SignInIconBadge?) {
		switch item.kind {
		case let .source(source, _), let .back(source): (source.store(passkeysFromArx: passkeysFromArx), nil)
		case .applePassword: (.passwords, pairing ? nil : .password)
		case .password: (.arx, .password)
		case .passkey:
			switch item.store {
			case .applePasswords: (.passwords, .passkey)
			case .profile: (.arx, .passkey)
			case .other, nil: (nil, .passkey)
			}
		case .text: (.arx, .used)
		case .openPasswords, .manage(.passwordsApp): (.passwords, nil)
		case .manage(.passwords): (.arx, .settings)
		// Chromium's own flow for a phone, tablet or security key, not macOS's.
		case .passkeyFromAnotherDevice: (.arx, .otherDevice)
		case .manage, .address, .card, .listed, .undo: (nil, nil)
		}
	}
}

extension BrowserAutofillSource {
	internal var title: String {
		switch self {
		case .applePasswords: String.localized(.appUI.autofill.sourceApplePasswords)
		case .passkeys: String.localized(.appUI.autofill.sourcePasskeys)
		case .saved: String.localized(.appUI.autofill.sourceSaved)
		case .typed: String.localized(.appUI.autofill.sourceTyped)
		case .listed: String.localized(.appUI.autofill.sourceListed)
		}
	}

	/// The source's store, as the list's leading icon (DEV-1487): Arx's for Chromium's own stores,
	/// the Passwords app's for Apple Passwords and for passkeys macOS keeps; none for the page's list.
	internal func store(passkeysFromArx: Bool) -> SignInIcon? {
		switch self {
		case .applePasswords: .passwords
		case .passkeys: passkeysFromArx ? .arx : .passwords
		case .saved, .typed: .arx
		case .listed: nil
		}
	}

	internal var symbol: String {
		switch self {
		case .applePasswords: "key.shield.fill"
		case .passkeys: "person.badge.key.fill"
		case .saved: "key.fill"
		case .typed: "clock.arrow.circlepath"
		case .listed: "list.bullet"
		}
	}
}

/// One row of the autofill list, every kind alike: the symbol in a fixed column, the title, and
/// the second line in the caption's secondary style. The highlight sits half the gap in from the
/// row's top and bottom, so rows touch and the selection never jumps.
internal struct AutofillSuggestionRow: View {
	internal static let horizontalPadding: CGFloat = 8
	private static let highlight: CGFloat = 28
	private static let detailedHighlight: CGFloat = 40

	/// Between two highlights, half of it inside each row.
	private static let gap: CGFloat = 2

	internal let content: AutofillRowContent
	internal let isSelected: Bool

	/// The thin header back from a source: one line of 11 pt text (DEV-1487).
	private static let header: CGFloat = 13

	internal static func height(_ content: AutofillRowContent) -> CGFloat {
		if content.isHeader { return header + gap }
		return (content.subtitle == nil && !content.isTall ? highlight : detailedHighlight) + gap
	}

	internal var body: some View {
		if content.isHeader {
			headerBody
		} else {
			rowBody
		}
	}

	/// The icon column: 24 pt for Max's icons (DEV-1487, chosen from renders at 18, 22 and 24; the
	/// rows keep their height), 18 pt for the symbols where they're off.
	internal static var iconSize: CGFloat = SignInIcon.isInUse ? 24 : 18

	@ViewBuilder
	private var icon: some View {
		if let icon = content.icon {
			SignInIconView(icon, size: Self.iconSize, fallback: content.symbol)
		} else {
			legacyIcon
		}
	}

	@ViewBuilder
	private var legacyIcon: some View {
		switch content.picture {
		case .chromium:
			// Chromium's mark alone, no tile behind it, tinted as the other rows' symbols (Max).
			Image.resource(decorative: .autofill.chromiumMark)
				.resizable()
				.renderingMode(.template)
				.interpolation(.high)
				.foregroundStyle(.secondary)
				.frame(width: 16, height: 16)
		case .passwordsApp:
			if let passwords = PasswordsApp.icon() {
				Image(nsImage: passwords)
					.resizable()
					.interpolation(.high)
					.frame(width: 18, height: 18)
			} else {
				Image(systemName: content.symbol)
					.foregroundStyle(.secondary)
			}
		case nil:
			Image(systemName: content.symbol)
				.foregroundStyle(.secondary)
		}
	}

	/// Max: the source's name alone, 11 pt semibold; no chevron, no highlight and no line under it.
	private var headerBody: some View {
		HStack(spacing: 0) {
			Text(verbatim: content.title)
				.font(.system(size: 11, weight: .semibold))
				.lineLimit(1)
				.truncationMode(.middle)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, Self.horizontalPadding)
		.frame(height: Self.header)
		.padding(.vertical, Self.gap / 2)
		.contentShape(.rect)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
	}

	private var rowBody: some View {
		HStack(spacing: 8) {
			icon
				.frame(width: Self.iconSize)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: content.title)
					.lineLimit(1)
					.truncationMode(.middle)
				if let subtitle = content.subtitle {
					Text(verbatim: subtitle)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
			Spacer(minLength: 0)
			if let glyph = content.typeGlyph {
				AutofillTrailingGlyph(glyph)
			}
			if content.opens {
				AutofillTrailingGlyph.chevron
			}
		}
		.padding(.horizontal, Self.horizontalPadding)
		.frame(height: content.subtitle == nil && !content.isTall ? Self.highlight : Self.detailedHighlight)
		.background(
			isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
			in: .rect(cornerRadius: 6, style: .continuous)
		)
		.padding(.vertical, Self.gap / 2)
		.contentShape(.rect)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
	}
}

/// A row's trailing glyph, its type or a source's chevron (Max, DEV-1487): centred in one column as
/// wide as the widest glyph of the set, so every trailing glyph in a list shares one vertical axis.
internal struct AutofillTrailingGlyph: View {
	internal var symbol: String
	internal var isChevron: Bool = false

	internal init(_ symbol: String) {
		self.symbol = symbol
	}

	internal static var chevron: Self {
		var glyph: Self = .init("chevron.right")
		glyph.isChevron = true
		return glyph
	}

	/// A type's glyph in the list. A passkey is the person with a key, as the passkey sheet draws it
	/// (Max, DEV-1487); the sign-in icon set in Settings keeps its key. The rest are the set's.
	nonisolated internal static func symbol(for badge: SignInIconBadge) -> String {
		switch badge {
		case .passkey: "person.badge.key.fill"
		case .password, .iCloud, .used, .settings, .otherDevice: badge.symbol
		}
	}

	/// Every type glyph the list draws.
	nonisolated internal static var symbols: [String] { SignInIconBadge.allCases.map(symbol(for:)) }

	/// The widest glyph of the list's type set at the row's font, rounded up to a whole point.
	internal static let column: CGFloat = {
		let widths: [CGFloat] = symbols.map { width(of: $0) }
		return (widths.max() ?? 18).rounded(.up)
	}()

	/// How far a glyph's ink sits right of its image's middle, in points, as the row draws it: a
	/// badge pulls the person with a key off its middle (DEV-1487). Measured once per glyph.
	@MainActor
	internal static func inkOffset(_ symbol: String, isChevron: Bool) -> CGFloat {
		let key: String = "\(symbol) \(isChevron)"
		if let cached = inkOffsets[key] { return cached }
		let view = Self.image(symbol, isChevron: isChevron)
			.foregroundStyle(.black)
			.frame(width: column + 8, height: 24)
		let renderer: ImageRenderer = .init(content: view)
		renderer.scale = 2
		var offset: CGFloat = 0
		if let image = renderer.cgImage {
			let (width, height) = (image.width, image.height)
			var pixels: [UInt8] = .init(repeating: 0, count: width * height * 4)
			let context = CGContext(
				data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
				space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
			context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
			var lowest: Int?
			var highest: Int?
			for x in 0 ..< width {
				for y in 0 ..< height where pixels[(y * width + x) * 4 + 3] > 24 {
					lowest = min(lowest ?? x, x)
					highest = max(highest ?? x, x)
					break
				}
			}
			if let lowest, let highest {
				offset = CGFloat(lowest + highest + 1) / 4 - CGFloat(width) / 4
			}
		}
		inkOffsets[key] = offset
		return offset
	}

	@MainActor
	private static var inkOffsets: [String: CGFloat] = [:]

	private static func image(_ symbol: String, isChevron: Bool) -> some View {
		Group {
			if isChevron {
				Image(systemName: symbol)
					.font(.caption.weight(.semibold))
			} else {
				Image(systemName: symbol)
			}
		}
	}

	/// A symbol's width at the body text style, as the row draws it.
	internal static func width(of symbol: String) -> CGFloat {
		let configuration: NSImage.SymbolConfiguration = .init(textStyle: .body)
		let image: NSImage? = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
			.withSymbolConfiguration(configuration)
		return image?.size.width ?? 0
	}

	internal var body: some View {
		Self.image(symbol, isChevron: isChevron)
			.foregroundStyle(isChevron ? .tertiary : .secondary)
			.offset(x: -Self.inkOffset(symbol, isChevron: isChevron))
			.frame(width: Self.column, alignment: .center)
			.accessibilityHidden(true)
	}
}

extension BrowserAutofillItem {
	/// Below the line at the list's end: Manage, and the passkey from another device (DEV-1487).
	internal var isAction: Bool {
		switch kind {
		case .manage, .passkeyFromAnotherDevice, .openPasswords: true
		default: false
		}
	}

	internal var isSource: Bool {
		if case .source = kind { true } else { false }
	}

	internal var symbol: String {
		switch kind {
		case .password: "key.fill"
		case .passkey: "person.badge.key.fill"
		case .applePassword: "key.shield.fill"
		case .address: "house"
		case .card: "creditcard"
		case .text: "clock.arrow.circlepath"
		case .listed: "list.bullet"
		case .undo: "arrow.uturn.backward"
		case .manage: "gear"
		case .passkeyFromAnotherDevice: "macbook.and.iphone"
		case .openPasswords: "key.fill"
		case let .source(source, _): source.symbol
		case .back: "chevron.left"
		}
	}
}

// MARK: - Previews

extension AutofillDropdownModel {
	fileprivate static func preview(_ items: [BrowserAutofillItem], selected: BrowserAutofillItem.ID? = nil) -> AutofillDropdownModel {
		let model: AutofillDropdownModel = .init()
		model.items = items
		model.selected = selected
		return model
	}
}

@MainActor
private func autofillListPreview(_ items: [BrowserAutofillItem], selected: BrowserAutofillItem.ID? = nil) -> some View {
	let size = AutofillSuggestionList.size(items: items, fieldWidth: 280)
	return AutofillSuggestionList(model: .preview(items, selected: selected))
		.frame(width: size.width, height: size.height)
		.padding(20)
}

#Preview("Sign-in field") {
	autofillListPreview([
		.init(id: 0, kind: .passkey, title: "kim@example.com", subtitle: "Passkey • Apple Passwords"),
		.init(id: 1, kind: .password, title: "kim@example.com"),
		.init(id: 2, kind: .password, title: "kim.work", subtitle: "accounts.example.com"),
		.init(id: 3, kind: .manage(.passwords), title: String.localized(.appUI.autofill.manage)),
	], selected: 1)
}

#Preview("Address and card fields") {
	autofillListPreview([
		.init(id: 0, kind: .address, title: "Kim Lee", subtitle: "1 Infinite Loop, Cupertino"),
		.init(id: 1, kind: .card, title: "Visa •••• 4242", subtitle: "Expires 04/29"),
		.init(id: 2, kind: .text, title: "kim@example.com"),
		.init(id: 5, kind: .listed, title: "Cupertino"),
		.init(id: 3, kind: .undo, title: "Undo"),
		.init(id: 4, kind: .manage(.addresses), title: String.localized(.appUI.autofill.manage)),
	])
}

#if APPLE_PASSWORDS_EXPERIMENT
#Preview("Apple Passwords rows") {
	autofillListPreview([
		.init(id: 0, kind: .applePassword, title: "kim@example.com", subtitle: String.localized(.appUI.autofill.rowApplePasswords)),
		.init(id: 1, kind: .password, title: "kim@example.com"),
	], selected: 0)
}

#Preview("Grouped by source") {
	autofillListPreview([
		.init(id: 65_536, kind: .source(.applePasswords, count: 2), title: ""),
		.init(id: 65_537, kind: .source(.passkeys, count: 1), title: ""),
		.init(id: 65_538, kind: .source(.saved, count: 3), title: ""),
		.init(id: 65_539, kind: .source(.typed, count: 4), title: ""),
		.init(id: 7, kind: .manage(.passwords), title: String.localized(.appUI.autofill.manage)),
		.init(id: 65_790, kind: .openPasswords, title: ""),
	], selected: 65_536)
}

#Preview("Auto, other sources below") {
	autofillListPreview([
		.init(id: 0, kind: .passkey, title: "kim@example.com", subtitle: "Passkey • Apple Passwords"),
		.init(id: 1, kind: .applePassword, title: "kim@example.com", subtitle: String.localized(.appUI.autofill.rowApplePasswords)),
		.init(id: 65_538, kind: .source(.saved, count: 2), title: ""),
		.init(id: 65_539, kind: .source(.typed, count: 2), title: ""),
		.init(id: 5, kind: .passkeyFromAnotherDevice, title: ""),
		.init(id: 6, kind: .manage(.passwords), title: String.localized(.appUI.autofill.manage)),
		.init(id: 65_790, kind: .openPasswords, title: ""),
	], selected: 0)
}

#Preview("Inside a source") {
	autofillListPreview([
		.init(id: 65_791, kind: .back(.applePasswords), title: ""),
		.init(id: 0, kind: .applePassword, title: "kim@example.com", subtitle: String.localized(.appUI.autofill.rowApplePasswords)),
		.init(id: 1, kind: .applePassword, title: "kim.work", subtitle: String.localized(.appUI.autofill.rowApplePasswords)),
	], selected: 0)
}

#Preview("Pairing row") {
	autofillListPreview([
		.init(
			id: 0,
			kind: .applePassword,
			title: String.localized(.appUI.autofill.applePasswordsPair),
			subtitle: String.localized(.appUI.autofill.applePasswordsPairDetail)
		),
	])
}
#endif
