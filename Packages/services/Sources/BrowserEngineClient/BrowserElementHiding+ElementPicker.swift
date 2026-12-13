import AppKit
import BrowserCore
import ElementPicker

// The element picker's own types as the client tells them, the same for both engines (DEV-1019).

extension BrowserElementHidingEvent {
	public init(_ event: ElementPicker.HidingEvent) {
		func element(_ description: ElementPicker.Description) -> BrowserHiddenElementDescription {
			.init(label: description.label, kind: .init(script: description.kind))
		}
		self = switch event {
		case .opened: .opened
		case let .hidden(filter, description): .hidden(filter: filter, element: element(description))
		case let .refused(filter): .refused(filter: filter)
		case let .selected(filter, description): .selected(filter: filter, element: element(description))
		case let .target(box): .target(box)
		case let .described(found): .described(found.mapValues { $0.map(element) })
		case let .shown(filter, isVisible): .shown(filter: filter, isVisible: isVisible)
		case let .key(key):
			switch key {
			case .escape: .key(.escape)
			case .return: .key(.return)
			case .undo: .key(.undo)
			case .up: .key(.up)
			case .down: .key(.down)
			case .delete: .key(.delete)
			}
		}
	}
}

extension BrowserElementHidingCommand {
	/// The command as the picker takes it.
	public var picker: ElementPicker.HidingCommand {
		switch self {
		case let .unhide(filter): .unhide(filter)
		case let .describe(filters): .describe(filters)
		case let .listOpen(isOpen): .listOpen(isOpen)
		case let .pickAction(action):
			switch action {
			case .hide: .pickAction(.hide)
			case .adjustBackground: .pickAction(.select)
			}
		case .close: .close
		}
	}
}

extension ElementPicker.Style {
	/// Hide Element's mode drawn in `accent`, with white or near-black text on it, whichever
	/// reads better, as Arx's own text on an accent fill does.
	public static func hiding(
		accent: ChromePalette.RGB,
		zoom: Double
	) -> Self {
		let white = ChromePalette.RGB(red: 1, green: 1, blue: 1)
		let dark = ChromePalette.RGB(red: 0.08, green: 0.08, blue: 0.1)
		let text = accent.contrast(with: white) >= accent.contrast(with: dark) ? white : dark
		return .init(
			accent: .init(red: accent.red, green: accent.green, blue: accent.blue),
			onAccent: .init(red: text.red, green: text.green, blue: text.blue),
			zoom: zoom,
			reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
			keepsOpen: true
		)
	}
}
