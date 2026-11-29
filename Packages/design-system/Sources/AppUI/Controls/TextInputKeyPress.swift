import AppKit
import SwiftUI

/// What a window's text input is doing, asked of AppKit: SwiftUI's focus state on a container
/// stays true while a field inside it is being edited, and `onKeyPress` on the container, or on
/// the field itself, runs before the field's editor sees the key (DEV-1419).
///
/// A handler for a key that also means something to text names the state in which the key isn't
/// its own:
///
/// ```swift
/// // A page: ← moves the caret of a field being edited.
/// .onKeyPress(.leftArrow, unless: .editingText) { goBack() }
///
/// // A search field's own keys: ↑ and ↓ pick an input method's candidate while it composes.
/// .onKeyPress(.downArrow, unless: .composingText) { moveSelection(by: 1) }
/// ```
public enum TextInputState: Sendable {
	/// A field or text view has the keys: the window's first responder is its editor. Arrows,
	/// Delete, Return and Escape are the text's.
	case editingText

	/// An input method is composing in the focused field, text view or page, so the keys pick
	/// and confirm its candidates.
	case composingText

	/// Whether `window`'s first responder is in this state.
	@MainActor
	public func holds(in window: NSWindow?) -> Bool {
		guard let responder = window?.firstResponder else { return false }

		let isComposing = (responder as? any NSTextInputClient)?.hasMarkedText() == true
		return switch self {
		case .editingText: responder is NSText || isComposing
		case .composingText: isComposing
		}
	}
}

extension View {
	/// `onKeyPress(_:action:)` that leaves `key` alone while the view's window is in `state`.
	public func onKeyPress(
		_ key: KeyEquivalent,
		unless state: TextInputState,
		action: @escaping () -> KeyPress.Result
	) -> some View {
		modifier(TextInputKeyPress(keys: [key], state: state) { _ in action() })
	}

	/// `onKeyPress(keys:action:)` that leaves `keys` alone while the view's window is in `state`.
	public func onKeyPress(
		keys: Set<KeyEquivalent>,
		unless state: TextInputState,
		action: @escaping (KeyPress) -> KeyPress.Result
	) -> some View {
		modifier(TextInputKeyPress(keys: keys, state: state, action: action))
	}
}

private struct TextInputKeyPress: ViewModifier {
	internal let keys: Set<KeyEquivalent>
	internal let state: TextInputState
	internal let action: (KeyPress) -> KeyPress.Result

	@State
	private var host: TextInputKeyPressHost = .init()

	internal func body(content: Content) -> some View {
		content
			.onKeyPress(keys: keys) { press in
				guard !state.holds(in: host.window) else { return .ignored }

				return action(press)
			}
			.background(TextInputKeyPressAnchor(host: host))
	}
}

/// The window the handler's view is in, which a key press doesn't name.
@MainActor
private final class TextInputKeyPressHost {
	internal weak var view: NSView?

	/// The view's own window; the key window before the view is in one.
	internal var window: NSWindow? { view?.window ?? NSApp.keyWindow }
}

private struct TextInputKeyPressAnchor: NSViewRepresentable {
	internal let host: TextInputKeyPressHost

	internal func makeNSView(context: Context) -> AnchorView {
		let view = AnchorView()
		host.view = view
		return view
	}

	internal func updateNSView(
		_ view: AnchorView,
		context: Context
	) {
		host.view = view
	}

	/// Takes no clicks and isn't an accessibility element.
	internal final class AnchorView: NSView {
		override internal func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}
