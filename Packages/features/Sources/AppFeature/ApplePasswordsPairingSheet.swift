// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
import AppUI
import Observation
import SwiftUI

/// The six digits of the code macOS shows to pair Arx with the Passwords app (DEV-1487, the
/// Apple Passwords experiment), one per slot, and the slot typing goes to.
internal struct PairingCode: Equatable, Sendable {
	internal static let length: Int = 6

	internal private(set) var digits: [Character?] = Array(repeating: nil, count: length)

	/// The slot the next digit goes to.
	internal private(set) var current: Int = 0

	internal init() {}

	internal var isComplete: Bool { digits.allSatisfy { $0 != nil } }

	/// The digits typed so far, in order.
	internal var value: String { String(digits.compactMap { $0 }) }

	/// Writes each digit of `text` to the current slot and moves on; anything else is skipped. After
	/// the last slot the next digit goes to the first empty one, if any.
	internal mutating func type(_ text: String) {
		for character in text where character.isASCII && character.isNumber {
			digits[current] = character
			if current < Self.length - 1 {
				current += 1
			} else if let empty = digits.firstIndex(where: { $0 == nil }) {
				current = empty
			}
		}
	}

	/// Clears the current slot; on an empty one, moves back one and clears that.
	internal mutating func deleteBackward() {
		if digits[current] != nil {
			digits[current] = nil
		} else if current > 0 {
			current -= 1
			digits[current] = nil
		}
	}

	/// A pasted code fills the slots from the first, cut to six digits; anything but digits is
	/// skipped. A paste with no digits changes nothing.
	internal mutating func paste(_ text: String) {
		let pasted: [Character] = Array(text.filter { $0.isASCII && $0.isNumber }.prefix(Self.length))
		guard !pasted.isEmpty else { return }

		digits = (0 ..< Self.length).map { index in index < pasted.count ? pasted[index] : nil }
		current = digits.firstIndex(where: { $0 == nil }) ?? Self.length - 1
	}

	internal mutating func select(_ slot: Int) {
		current = min(max(slot, 0), Self.length - 1)
	}

	internal mutating func move(by step: Int) {
		select(current + step)
	}

	internal mutating func clear() {
		self = .init()
	}
}

/// What a key does in the code field. Backspace arrives on macOS as U+007F (and from some
/// keyboards as U+0008), which SwiftUI's `KeyEquivalent.delete` doesn't match, so it's read from
/// the characters too. Return, Escape, Tab and every other key are the sheet's.
internal enum PairingCodeKey: Equatable, Sendable {
	case digits(String)
	case deleteBackward
	case left
	case right
	case paste

	private static let backspaces: Set<Character> = ["\u{7F}", "\u{08}"]

	/// Nil for a key the field leaves alone.
	internal init?(
		characters: String,
		key: Character,
		command: Bool
	) {
		if command {
			guard characters.lowercased() == "v" else { return nil }
			self = .paste
			return
		}
		if Self.backspaces.contains(key) || characters.count == 1 && characters.first.map(Self.backspaces.contains) == true {
			self = .deleteBackward
		} else if key == KeyEquivalent.leftArrow.character {
			self = .left
		} else if key == KeyEquivalent.rightArrow.character {
			self = .right
		} else if !characters.isEmpty, characters.allSatisfy({ $0.isASCII && $0.isNumber }) {
			self = .digits(characters)
		} else {
			return nil
		}
	}
}

/// What the pairing sheet shows, and what its buttons do.
@MainActor
@Observable
internal final class PairingSheetModel {
	internal var code: PairingCode = .init()

	/// Said in place, under the slots: a code that didn't match.
	internal var message: String?

	/// The helper is checking the code.
	internal var isChecking: Bool = false

	/// Counts up when Arx takes focus back for the code: the code field takes focus.
	internal var focusRequests: Int = 0

	@ObservationIgnored
	internal var pair: @MainActor (String) -> Void = { _ in }

	@ObservationIgnored
	internal var cancel: @MainActor () -> Void = {}

	internal init() {}

	internal func submit() {
		guard code.isComplete, !isChecking else { return }
		pair(code.value)
	}
}

/// The sheet asking for the code macOS shows in a notification, laid out as Max's frames for it
/// and Arx's quit confirmation are: one column on one content width, the Passwords app's icon at the top left
/// beside the title and the step's text, the six slots across the full width, a line for a wrong
/// code or the check in progress, then Cancel and Pair, full width, Pair last. A code that doesn't
/// match clears the slots and says so there; macOS shows a new one.
internal struct PairingSheetView: View {
	internal static let width: CGFloat = 327
	internal static let iconSide: CGFloat = 56
	private static let iconSpacing: CGFloat = 10

	/// The title's column beside the icon. Every language's title fits it on one line, which a test
	/// measures; at larger text it wraps rather than being cut off.
	internal static var titleWidth: CGFloat {
		width - ArxModalMetrics.contentPadding * 2 - iconSide - iconSpacing
	}

	internal static let titleFont: NSFont = .systemFont(ofSize: 17, weight: .semibold)


	/// Arx's icon with a key badge, where the Passwords app can't be found.
	private var fallbackIcon: some View {
		Image(nsImage: NSApplication.shared.applicationIconImage)
			.resizable()
			.interpolation(.high)
			.overlay(alignment: .bottomTrailing) {
				Image(systemName: "key.fill")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 22, height: 22)
					.background(.tint, in: .circle)
			}
	}

	@Bindable
	internal var model: PairingSheetModel

	internal var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(alignment: .top, spacing: 10) {
				Group {
					if let icon = PasswordsApp.icon() {
						Image(nsImage: icon)
							.resizable()
							.interpolation(.high)
					} else {
						fallbackIcon
					}
				}
				.frame(width: Self.iconSide, height: Self.iconSide)
				.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 4) {
					Text(localized: .appUI.autofill.applePasswordsCodeTitle)
						.font(Font(Self.titleFont))
						.accessibilityAddTraits(.isHeader)
					Text(localized: .appUI.autofill.applePasswordsCodeMessage)
						.font(.system(size: 12))
						.foregroundStyle(.secondary)
				}
				.fixedSize(horizontal: false, vertical: true)
				.padding(.vertical, 6)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.bottom, 16)

			PairingCodeField(model: model)

			if let message = model.message {
				Label(message, systemImage: "exclamationmark.triangle.fill")
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.top, 8)
			} else if model.isChecking {
				ProgressView()
					.controlSize(.small)
					.frame(maxWidth: .infinity)
					.padding(.top, 8)
			}

			VStack(spacing: ArxModalMetrics.buttonSpacing) {
				AppLinkPromptButton(String.localized(.appUI.pagePrompts.cancel), keyHint: .escape) {
					model.cancel()
				}
				.keyboardShortcut(.cancelAction)
				AppLinkPromptButton(
					String.localized(.appUI.autofill.applePasswordsPairButton),
					prominence: .primary,
					keyHint: .return
				) {
					model.submit()
				}
				.keyboardShortcut(.defaultAction)
				.disabled(!model.code.isComplete || model.isChecking)
			}
			.padding(.top, 24)
		}
		.padding(ArxModalMetrics.contentPadding)
		.frame(width: Self.width, alignment: .leading)
		.background(ArxModalMetrics.background)
	}
}

/// Six slots that only draw; the row takes the keys. Digits fill the current slot and move on,
/// Delete clears, Left and Right move, ⌘V pastes a code, a click picks a slot. VoiceOver reads it
/// as one code field.
internal struct PairingCodeField: View {
	@Bindable
	internal var model: PairingSheetModel

	@FocusState
	private var isFocused: Bool

	/// Slots with an Arx field's fill, corners and focus ring, as the passkey sheet's PIN field has,
	/// sharing the sheet's content width; taller than a large field's 34 pt so a digit reads at a
	/// glance.
	private static let height: CGFloat = 44
	private static let spacing: CGFloat = 10

	internal var body: some View {
		HStack(spacing: Self.spacing) {
			ForEach(0 ..< PairingCode.length, id: \.self) { slot in
				self.slot(slot)
					.contentShape(.rect)
					.onTapGesture {
						model.code.select(slot)
						isFocused = true
					}
			}
		}
		.focusable()
		.focused($isFocused)
		.focusEffectDisabled()
		.onKeyPress(phases: [.down, .repeat]) { press in key(press) }
		.onPasteCommand(of: [.plainText]) { _ in paste() }
		.onAppear { isFocused = true }
		.onChange(of: model.focusRequests) { isFocused = true }
		.disabled(model.isChecking)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(localized: .appUI.autofill.applePasswordsCodeField))
		.accessibilityValue(Text(verbatim: model.code.value.map(String.init).joined(separator: " ")))
	}

	private func slot(_ slot: Int) -> some View {
		let isCurrent: Bool = isFocused && slot == model.code.current
		return Color.clear
			.frame(maxWidth: .infinity)
			.frame(height: Self.height)
			.arxFieldBackground(isFocused: isCurrent)
			.overlay {
				if let digit = model.code.digits[slot] {
					Text(verbatim: String(digit))
						.font(.system(size: 20, weight: .semibold))
						.monospacedDigit()
				}
			}
	}

	private func key(_ press: KeyPress) -> KeyPress.Result {
		guard let key = PairingCodeKey(
			characters: press.characters,
			key: press.key.character,
			command: press.modifiers.contains(.command)
		)
		else { return .ignored }

		switch key {
		case let .digits(digits):
			model.code.type(digits)
			model.message = nil
		case .deleteBackward:
			model.code.deleteBackward()
			model.message = nil
		case .left:
			model.code.move(by: -1)
		case .right:
			model.code.move(by: 1)
		case .paste:
			paste()
		}
		return .handled
	}

	private func paste() {
		guard let text = NSPasteboard.general.string(forType: .string) else { return }
		model.code.paste(text)
		model.message = nil
	}
}

/// Puts the sheet on the tab's window, or in a window of its own when there's none.
@MainActor
internal final class PairingSheetPresenter {
	private let parent: NSWindow?
	private let window: NSWindow

	internal init(
		model: PairingSheetModel,
		parent: NSWindow?
	) {
		self.parent = parent
		let controller: NSHostingController<PairingSheetView> = .init(rootView: PairingSheetView(model: model))
		controller.sizingOptions = .preferredContentSize
		window = NSWindow(contentViewController: controller)
		window.styleMask = parent == nil ? [.titled, .closable] : [.titled]
		window.isReleasedWhenClosed = false
		window.setAccessibilityLabel(String.localized(.appUI.autofill.applePasswordsCodeTitle))
	}

	internal func show() {
		if let parent {
			parent.beginSheet(window)
		} else {
			window.center()
			window.makeKeyAndOrderFront(nil)
		}
	}

	/// Brings Arx and the sheet forward, the sheet key. True once they are; false while macOS
	/// refuses, or once the sheet is gone.
	internal func bringForward() -> Bool {
		guard window.isVisible else { return false }

		NSApp.activate()
		if let parent {
			parent.makeKeyAndOrderFront(nil)
		}
		window.makeKeyAndOrderFront(nil)
		return NSApp.isActive && window.isKeyWindow
	}

	internal func close() {
		if let parent, window.sheetParent === parent {
			parent.endSheet(window)
		} else {
			window.orderOut(nil)
		}
	}
}

#Preview("Pairing sheet") {
	let model: PairingSheetModel = .init()
	model.code.type("482")
	return PairingSheetView(model: model)
}

#Preview("Pairing sheet, code complete") {
	let model: PairingSheetModel = .init()
	model.code.paste("482917")
	return PairingSheetView(model: model)
}

#Preview("Pairing sheet, checking") {
	let model: PairingSheetModel = .init()
	model.code.paste("482917")
	model.isChecking = true
	return PairingSheetView(model: model)
}

#Preview("Pairing sheet, wrong code") {
	let model: PairingSheetModel = .init()
	model.message = String.localized(.appUI.autofill.applePasswordsWrongCodeAgain)
	return PairingSheetView(model: model)
}
#endif
