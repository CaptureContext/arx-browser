// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
import AppUI
import Observation
import SwiftUI

/// The six digits of the code macOS shows to pair Arx with the Passwords app (DEV-1487, an
/// experiment on its own branch), one per slot, and the slot typing goes to.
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

/// What the pairing sheet shows, and what its buttons do.
@MainActor
@Observable
internal final class PairingSheetModel {
	internal var code: PairingCode = .init()

	/// Said in place, under the slots: a code that didn't match.
	internal var message: String?

	/// The helper is checking the code.
	internal var isChecking: Bool = false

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

/// The sheet asking for the code macOS shows in a notification: six slots typed into from the
/// keyboard, Pair once all six are there, Cancel. A code that doesn't match clears the slots and
/// says so here; macOS shows a new one.
internal struct PairingSheetView: View {
	@Bindable
	internal var model: PairingSheetModel

	internal var body: some View {
		PagePromptCard(
			symbols: [],
			title: String.localized(.appUI.autofill.applePasswordsCodeTitle),
			embedder: nil,
			icon: {
				Image(systemName: "key.icloud.fill")
					.font(.system(size: 30, weight: .regular))
					.foregroundStyle(.tint)
					.frame(width: 56, height: 56)
					.accessibilityHidden(true)
			},
			details: {
				VStack(spacing: 12) {
					Text(localized: .appUI.autofill.applePasswordsCodeMessage)
						.font(.callout)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.center)
						.fixedSize(horizontal: false, vertical: true)
					PairingCodeField(model: model)
					if let message = model.message {
						Text(verbatim: message)
							.font(.callout)
							.foregroundStyle(Color(nsColor: .systemRed))
							.multilineTextAlignment(.center)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
			},
			actions: {
				AppLinkPromptButton(String.localized(.appUI.common.cancel), keyHint: .escape) {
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
		)
		.frame(width: 420)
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

	private static let side: CGFloat = 48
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
		.disabled(model.isChecking)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(localized: .appUI.autofill.applePasswordsCodeField))
		.accessibilityValue(Text(verbatim: model.code.value.map(String.init).joined(separator: " ")))
	}

	private func slot(_ slot: Int) -> some View {
		let isCurrent: Bool = isFocused && slot == model.code.current
		let shape: RoundedRectangle = .init(cornerRadius: Self.side / 4, style: .continuous)
		return shape
			.fill(Color(nsColor: .controlBackgroundColor))
			.overlay {
				shape.strokeBorder(
					isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .separatorColor)),
					lineWidth: isCurrent ? 2 : 1
				)
			}
			.overlay {
				if let digit = model.code.digits[slot] {
					Text(verbatim: String(digit))
						.font(.system(size: 22, weight: .bold, design: .monospaced))
						.monospacedDigit()
				}
			}
			.frame(width: Self.side, height: Self.side)
	}

	private func key(_ press: KeyPress) -> KeyPress.Result {
		if press.modifiers.contains(.command) {
			guard press.characters.lowercased() == "v" else { return .ignored }
			paste()
			return .handled
		}
		switch press.key {
		case .delete:
			model.code.deleteBackward()
			model.message = nil
			return .handled
		case .leftArrow:
			model.code.move(by: -1)
			return .handled
		case .rightArrow:
			model.code.move(by: 1)
			return .handled
		default:
			// Return and Escape go to the sheet's buttons.
			guard !press.characters.isEmpty, press.characters.allSatisfy({ $0.isASCII && $0.isNumber }) else {
				return .ignored
			}
			model.code.type(press.characters)
			model.message = nil
			return .handled
		}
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

#Preview("Pairing sheet, wrong code") {
	let model: PairingSheetModel = .init()
	model.message = String.localized(.appUI.autofill.applePasswordsWrongCodeAgain)
	return PairingSheetView(model: model)
}
#endif
