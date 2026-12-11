import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import SwiftUI
import _ComposableArchitecture

/// Puts a website's passkey request (DEV-1442) on its window as a sheet, where Chromium's
/// web-modal dialog went.
internal struct PasskeySheetPresentation: ViewModifier {
	@Bindable
	private var store: StoreOf<AppFeature>

	private let windowID: UUID

	internal init(
		store: StoreOf<AppFeature>,
		windowID: UUID
	) {
		self.store = store
		self.windowID = windowID
	}

	internal func body(content: Content) -> some View {
		let isPresented = store.passkeySheet?.windowID == windowID
		content.sheet(
			isPresented: Binding(
				get: { isPresented },
				set: { presented in

					// The sheet closing on its own (Escape) is Cancel.
					if !presented, store.passkeySheet?.windowID == windowID {
						store.send(.passkeySheet(.ui(.cancelButtonTapped)))
					}
				}
			)
		) {
			if let child = store.scope(state: \.passkeySheet, action: \.passkeySheet) {
				PasskeySheetView(store: child)
			}
		}
	}
}

/// Arx's passkey sheet, in the page prompt family (`PagePromptCard`): the site's icon badged with
/// a key, Chromium's title and text for the step, then what the step asks for (the ways to sign
/// in, one passkey to confirm, the accounts, the phone's QR code or a security key's PIN), and
/// full-width buttons with the main one last.
internal struct PasskeySheetView: View {
	@Bindable
	private var store: StoreOf<PasskeySheetPrompt>

	/// Input protection, as Chromium's sheet and the permission prompt have: nothing but Cancel
	/// takes a click or key for a moment after a step appears, so a click or Return meant for the
	/// page or the step before can't answer it.
	@SwiftUI.State
	private var isArmed: Bool = false

	@SwiftUI.State
	private var armGeneration: Int = 0

	@FocusState
	private var focus: PinField?

	private enum PinField: Hashable {
		case pin
		case confirmation
	}

	/// Chromium's own sheet waits 500 ms.
	private static let inputProtection: Duration = .milliseconds(500)

	internal init(store: StoreOf<PasskeySheetPrompt>) {
		self.store = store
	}

	internal var body: some View {
		PagePromptCard(
			symbols: [Self.codeIcon],
			title: title,
			// Chromium's titles name the site.
			embedder: nil,
			// The QR code step has Safari's plain header: its title and line, no icon (Max).
			isPlain: Self.scanWords(store.sheet) != nil,
			// Arx's own icon, badged with the passkey (Max, DEV-1487).
			icon: { Self.arxIcon },
			details: { details },
			actions: { actions }
		)
		.background(ArxModalMetrics.background)
		// Each step arms anew; a step's own changes (a button enabled, an error) don't.
		.task(id: "\(store.id) \(store.sheet.stage)") { await arm() }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			Task { await arm() }
		}
	}

	private var title: String {
		if let words = Self.scanWords(store.sheet) { return words.title }
		return store.sheet.title.isEmpty ? String.localized(.appUI.passkeySheet.title) : store.sheet.title
	}

	/// The QR code step speaks as Safari's sheet does (Max, DEV-1487): Apple's title, and one line
	/// naming the site, in place of Chromium's. Nil for other steps, and where the engine named no
	/// site.
	internal static func scanWords(_ sheet: BrowserPasskeySheet) -> (title: String, text: String)? {
		guard sheet.step == .phone, !sheet.site.isEmpty else { return nil }
		let text: String = sheet.isCreating
			? String.localized(.appUI.passkeySheet.scanToSave(sheet.site))
			: String.localized(.appUI.passkeySheet.scanToSignIn(sheet.site))
		return (String.localized(.appUI.passkeySheet.scanTitle), text)
	}

	private var hasText: Bool {
		!store.sheet.message.isEmpty || !store.sheet.details.isEmpty || !store.sheet.error.isEmpty
	}

	// MARK: - Details

	@ViewBuilder
	private var details: some View {
		if let words = Self.scanWords(store.sheet) {
			secondary(words.text)
		} else {
			if !store.sheet.message.isEmpty {
				secondary(store.sheet.message)
			}
			ForEach(Array(store.sheet.details.enumerated()), id: \.offset) { _, detail in
				secondary(detail)
			}
		}
		switch store.sheet.step {
		case .mechanisms:
			mechanisms
		case .priority:
			if let index = store.sheet.priority {
				PasskeyMechanismRow(mechanism: store.sheet.mechanisms[index])
			}
		case .accounts:
			accounts
		case .phone:
			phoneCode
		case .pin:
			pinFields
		case .message:
			if !hasText {
				secondary(String.localized(.appUI.passkeySheet.unsupported))
			}
		}
		if !store.sheet.error.isEmpty {
			Label(store.sheet.error, systemImage: "exclamationmark.triangle.fill")
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
		if !store.sheet.hint.isEmpty {
			secondary(store.sheet.hint)
				.font(.callout)
		}
		if store.sheet.isBusy {
			ProgressView()
				.controlSize(.small)
				.frame(maxWidth: .infinity)
		}
	}

	private func secondary(_ text: String) -> some View {
		Text(text)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private var mechanisms: some View {
		VStack(spacing: 4) {
			ForEach(Array(store.sheet.mechanisms.enumerated()), id: \.offset) { index, mechanism in
				Button {
					store.send(.ui(.mechanismTapped(index)))
				} label: {
					PasskeyMechanismRow(mechanism: mechanism)
				}
				.buttonStyle(PasskeySheetRowButtonStyle())
				.disabled(!isArmed || store.sheet.isBusy)
			}
		}
		.padding(.top, 4)
	}

	private var accounts: some View {
		VStack(spacing: 4) {
			ForEach(Array(store.sheet.accounts.enumerated()), id: \.offset) { index, account in
				Button {
					store.send(.ui(.accountTapped(index)))
				} label: {
					PasskeySheetRowLabel(
						symbol: "person.crop.circle",
						name: account.displayName.isEmpty ? account.name : account.displayName,
						detail: account.displayName.isEmpty || account.displayName == account.name ? "" : account.name
					)
				}
				.buttonStyle(PasskeySheetRowButtonStyle())
				.disabled(!isArmed || store.sheet.isBusy)
			}
		}
		.padding(.top, 4)
	}

	/// The phone's QR code across the sheet's width, rounded as Iris draws its codes, with the
	/// sheet's passkey glyph in the middle (Max, DEV-1487). Chromium's payload as it is.
	@ViewBuilder
	private var phoneCode: some View {
		if let code = store.sheet.phoneCode, let matrix = QRCodeMatrix(code, correction: .high) {
			QRCodeCard(matrix, symbol: Self.codeIcon)
			.padding(.top, 4)
			.accessibilityElement()
			.accessibilityLabel(Text(localized: .appUI.passkeySheet.phoneCode))
			if store.sheet.acceptsSecurityKey {
				// Safari's sheet says it under the code, and so does Chrome's: Chromium takes a
				// key only on this step when it offers the two as one way (DEV-1504).
				Label {
					Text(localized: .appUI.passkeySheet.securityKeyToo)
				} icon: {
					Image(systemName: "key.horizontal.fill")
				}
				.font(.callout)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	/// The glyph the sheet's header shows: a person with a key.
	internal static let codeIcon: String = "person.badge.key.fill"

	/// Arx's app icon, as the sign-in icons draw it, in the header's rounded square.
	private static var arxIcon: some View {
		Image(nsImage: AppIconStyle.dark.image ?? NSImage())
			.resizable()
			.interpolation(.high)
			.clipShape(.rect(cornerRadius: 56 * SignInIconMetrics.cornerRatio, style: .continuous))
	}

	private var pinFields: some View {
		VStack(spacing: 8) {
			SecureField(
				String.localized(.appUI.passkeySheet.pin),
				text: Binding(get: { store.pin }, set: { store.send(.ui(.pinChanged($0))) }),
				prompt: Text(localized: .appUI.passkeySheet.pin)
			)
			.focused($focus, equals: .pin)
			.onSubmit {
				if store.asksToConfirmPin { focus = .confirmation } else { submitPin() }
			}
			if store.asksToConfirmPin {
				SecureField(
					String.localized(.appUI.passkeySheet.confirmPin),
					text: Binding(get: { store.pinConfirmation }, set: { store.send(.ui(.pinConfirmationChanged($0))) }),
					prompt: Text(localized: .appUI.passkeySheet.confirmPin)
				)
				.focused($focus, equals: .confirmation)
				.onSubmit(submitPin)
			}
		}
		.textFieldStyle(.arx(size: .large))
		.labelsHidden()
		.autocorrectionDisabled()
		.padding(.top, 4)
		.onAppear { focus = .pin }
	}

	private func submitPin() {
		guard isArmed else { return }
		store.send(.ui(.pinSubmitted))
	}

	// MARK: - Actions

	@ViewBuilder
	private var actions: some View {
		if let back = store.sheet.backTitle, !store.skippedChooser {
			AppLinkPromptButton(back) { store.send(.ui(.backButtonTapped)) }
				.disabled(!isArmed || store.sheet.isBusy)
		}
		AppLinkPromptButton(
			store.sheet.cancelTitle ?? String.localized(.appUI.pagePrompts.cancel),
			keyHint: .escape
		) {
			store.send(.ui(.cancelButtonTapped))
		}
		.keyboardShortcut(.cancelAction)
		if let accept = store.sheet.acceptTitle {
			AppLinkPromptButton(accept, prominence: .primary, keyHint: .return) {
				store.send(.ui(.acceptButtonTapped))
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!isArmed || !acceptIsEnabled)
		}
	}

	private var acceptIsEnabled: Bool {
		store.sheet.pin != nil ? store.canSubmitPin : store.sheet.acceptIsEnabled && !store.sheet.isBusy
	}

	private func arm() async {
		armGeneration += 1
		let generation = armGeneration
		isArmed = false
		do {
			try await Task.sleep(for: Self.inputProtection)
		} catch {
			return
		}
		guard generation == armGeneration else { return }
		isArmed = true
	}
}

/// One way to sign in, as the sheet lists it: its symbol, its name and where it's kept.
private struct PasskeyMechanismRow: View {
	let mechanism: BrowserPasskeySheet.Mechanism

	var body: some View {
		PasskeySheetRowLabel(symbol: Self.symbol(mechanism.kind), name: mechanism.name, detail: mechanism.detail)
	}

	static func symbol(_ kind: BrowserPasskeySheet.Mechanism.Kind) -> String {
		switch kind {
		case .applePasswords: "key.fill"
		case .phone: "iphone"
		case .securityKey: "key.horizontal.fill"
		case .thisDevice: "laptopcomputer"
		case .password: "ellipsis.rectangle"
		case .other: "person.badge.key"
		}
	}
}

private struct PasskeySheetRowLabel: View {
	let symbol: String
	let name: String
	let detail: String

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: symbol)
				.font(.system(size: 15, weight: .medium))
				.foregroundStyle(.secondary)
				.frame(width: 22)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 1) {
				// Chromium's names run long ("Use a phone, tablet, or security key"): two lines,
				// never cut in the middle (Max, DEV-1487).
				Text(name)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
				if !detail.isEmpty {
					Text(detail)
						.font(.callout)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
			Spacer(minLength: 0)
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 7)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(.rect)
	}
}

/// A list row that lightens on hover and darkens when pressed, on the quaternary fill the
/// device chooser's list sits on.
private struct PasskeySheetRowButtonStyle: ButtonStyle {
	@SwiftUI.State
	private var isHovered: Bool = false

	@Environment(\.isEnabled)
	private var isEnabled

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.background(
				.quaternary.opacity(configuration.isPressed ? 1 : isHovered && isEnabled ? 0.75 : 0.45),
				in: RoundedRectangle(cornerRadius: 8, style: .continuous)
			)
			.opacity(isEnabled ? 1 : 0.6)
			.onHover { isHovered = $0 }
	}
}
