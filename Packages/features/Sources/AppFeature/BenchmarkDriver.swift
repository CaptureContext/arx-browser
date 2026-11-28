import AppKit
import Foundation

/// Lets `make benchmark` time tab commands through the path a person's keyboard takes
/// (DEV-939): it posts synthesized key events to the app's own event queue, so they pass
/// the same key monitor, menu and command routing as real keys, and reports back when
/// asked. It only runs with `ARX_BENCHMARK_DRIVER=1` on a throwaway `ARX_ENGINE_PROFILE`,
/// in a windowed run.
///
/// Commands are JSON lines on stdin; each gets one reply line on stdout,
/// `ARX_BENCHMARK_DRIVER {"id":…,"ok":…}`:
/// - `activate`: bring Arx and its main window forward, so keys reach the key window.
/// - `key`: post a key down and up (`keyCode`, `characters`, `modifiers`).
/// - `awaitTextInput`: wait until an empty text field has keyboard focus (a command bar).
/// - `insertText`: insert `text` into the focused text field, as a paste would.
/// - `hoverTab`: move the pointer over the first of `titles` whose sidebar row is on screen, so the
///   row is hovered as it is before a person's press; replies with its title.
/// - `press`: press and release the left button where `hoverTab` put the pointer.
@MainActor
internal final class BenchmarkDriver {
	private struct Command: Decodable {
		internal var id: Int
		internal var action: String
		internal var keyCode: UInt16?
		internal var characters: String?
		internal var modifiers: [String]?
		internal var text: String?
		internal var titles: [String]?
		internal var timeout: Double?
	}

	private struct Reply: Encodable {
		internal var id: Int
		internal var ok: Bool
		internal var detail: String?
	}

	private static var running: BenchmarkDriver?

	private let mainWindow: () -> NSWindow?
	private var buffer: Data = .init()
	private var hovered: (window: NSWindow, point: NSPoint)?

	private init(mainWindow: @escaping () -> NSWindow?) {
		self.mainWindow = mainWindow
	}

	internal static func isRequested(environment: [String: String]) -> Bool {
		environment["ARX_BENCHMARK_DRIVER"] == "1"
		&& environment["ARX_ENGINE_PROFILE"] != nil
	}

	internal static func start(mainWindow: @escaping () -> NSWindow?) {
		guard running == nil else { return }
		let driver = BenchmarkDriver(mainWindow: mainWindow)
		running = driver
		FileHandle.standardInput.readabilityHandler = { handle in
			let data = handle.availableData

			// The main queue keeps chunks in arrival order; a line may span two of them.
			DispatchQueue.main.async {
				MainActor.assumeIsolated { driver.receive(data) }
			}
		}
	}

	private func receive(_ data: Data) {
		guard !data.isEmpty else {
			FileHandle.standardInput.readabilityHandler = nil
			return
		}
		buffer.append(data)
		while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
			let line = buffer[buffer.startIndex..<newline]
			buffer = Data(buffer[buffer.index(after: newline)...])
			guard let command = try? JSONDecoder().decode(Command.self, from: line) else {
				reply(.init(id: -1, ok: false, detail: "invalidCommand"))
				continue
			}
			Task { await perform(command) }
		}
	}

	private func perform(_ command: Command) async {
		switch command.action {
		case "activate":
			NSApplication.shared.activate(ignoringOtherApps: true)
			mainWindow()?.makeKeyAndOrderFront(nil)
			reply(.init(id: command.id, ok: NSApplication.shared.isActive, detail: nil))

		case "key":
			guard
				let keyCode = command.keyCode,
				let characters = command.characters
			else { return reply(.init(id: command.id, ok: false, detail: "missingKey")) }
			let posted: Bool = postKey(
				keyCode: keyCode,
				characters: characters,
				modifiers: Self.modifierFlags(command.modifiers ?? [])
			)
			reply(.init(id: command.id, ok: posted, detail: posted ? nil : "noWindow"))

		case "awaitTextInput":
			let deadline: Date = .now.addingTimeInterval(command.timeout ?? 5)
			while Date.now < deadline {
				if let field = Self.focusedTextField, field.string.isEmpty {
					return reply(.init(id: command.id, ok: true, detail: nil))
				}
				try? await Task.sleep(for: .milliseconds(2))
			}
			reply(.init(id: command.id, ok: false, detail: "timeout"))

		case "insertText":
			guard
				let field = Self.focusedTextField,
				let text = command.text
			else { return reply(.init(id: command.id, ok: false, detail: "noTextField")) }
			field.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
			reply(.init(id: command.id, ok: true, detail: nil))

		case "hoverTab":
			guard
				let window = NSApplication.shared.keyWindow ?? mainWindow(),
				let row = Self.visibleRow(titled: command.titles ?? [], in: window)
			else { return reply(.init(id: command.id, ok: false, detail: "noRow")) }

			// The sidebar selects on press only for a hovered row, and hover follows the real pointer.
			let screen: NSPoint = window.convertPoint(toScreen: row.point)
			let height: CGFloat = NSScreen.screens.first?.frame.height ?? 0
			let point: CGPoint = .init(x: screen.x, y: height - screen.y)
			CGWarpMouseCursorPosition(point)
			// A warp posts no event, so tracking areas, and the row's hover, wait for a move.
			guard Self.postMouseMoved(to: point, in: window)
			else { return reply(.init(id: command.id, ok: false, detail: "noEvent")) }

			hovered = (window, row.point)
			try? await Task.sleep(for: .milliseconds(150))
			reply(.init(id: command.id, ok: true, detail: row.title))

		case "press":
			guard let hovered else { return reply(.init(id: command.id, ok: false, detail: "noHover")) }

			self.hovered = nil
			let posted: Bool = postClick(at: hovered.point, in: hovered.window)
			reply(.init(id: command.id, ok: posted, detail: posted ? nil : "noEvent"))

		default:
			reply(.init(id: command.id, ok: false, detail: "unknownAction"))
		}
	}

	/// The first of `titles` with an accessibility element inside the window's visible sidebar, and
	/// the middle of that element in window coordinates.
	private static func visibleRow(
		titled titles: [String],
		in window: NSWindow
	) -> (title: String, point: NSPoint)? {
		guard let content = window.contentView else { return nil }

		var found: [String: NSRect] = [:]
		var queue: [Any] = [content]
		var visited: Int = 0
		while !queue.isEmpty, visited < 20_000, found.count < titles.count {
			let element = queue.removeFirst()
			visited += 1
			guard let object = element as? any NSAccessibilityProtocol else { continue }

			let label: [String] = [
				Self.text(object, #selector(NSAccessibilityProtocol.accessibilityLabel)),
				Self.text(object, #selector(NSAccessibilityProtocol.accessibilityTitle)),
			].compactMap(\.self)
			if let title = titles.first(where: { title in label.contains { Self.names($0, title) } }), found[title] == nil {
				found[title] = window.convertFromScreen(object.accessibilityFrame())
			}
			if object.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) {
				queue.append(contentsOf: object.perform(#selector(NSAccessibilityProtocol.accessibilityChildren))?
					.takeUnretainedValue() as? [Any] ?? [])
			}
		}
		let bounds: NSRect = content.bounds.insetBy(dx: 0, dy: 8)
		for title in titles {
			guard let frame = found[title], frame.width > 0, bounds.contains(NSPoint(x: frame.midX, y: frame.midY))
			else { continue }

			return (title, NSPoint(x: frame.midX, y: frame.midY))
		}
		return nil
	}

	/// Whether `label` holds `title` as a whole: `Benchmark tab 1` isn't in `Benchmark tab 12`.
	private static func names(
		_ label: String,
		_ title: String
	) -> Bool {
		guard let range = label.range(of: title) else { return false }

		return label[range.upperBound...].first?.isNumber != true
	}

	/// A string an accessibility element may answer, such as its label.
	private static func text(
		_ object: any NSAccessibilityProtocol,
		_ selector: Selector
	) -> String? {
		guard object.responds(to: selector) else { return nil }

		return object.perform(selector)?.takeUnretainedValue() as? String
	}

	private func postClick(
		at point: NSPoint,
		in window: NSWindow
	) -> Bool {
		for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
			guard let event = NSEvent.mouseEvent(
				with: type,
				location: point,
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: 0,
				clickCount: 1,
				pressure: type == .leftMouseDown ? 1 : 0
			)
			else { return false }

			NSApplication.shared.postEvent(event, atStart: false)
		}
		return true
	}

	/// Posts a mouse move to `point` (global display coordinates) through the window server, as
	/// `Scripts/sidebar_scroll_driver.swift` does, so the window's tracking areas see the pointer.
	private static func postMouseMoved(
		to point: CGPoint,
		in window: NSWindow
	) -> Bool {
		guard let event = CGEvent(
			mouseEventSource: nil,
			mouseType: .mouseMoved,
			mouseCursorPosition: point,
			mouseButton: .left
		)
		else { return false }

		// kCGMouseEventWindowUnderMousePointer and …ThatCanHandleThisEvent.
		for field in [51, 52] {
			if let key = CGEventField(rawValue: UInt32(field)) {
				event.setIntegerValueField(key, value: Int64(window.windowNumber))
			}
		}
		event.postToPid(ProcessInfo.processInfo.processIdentifier)
		return true
	}

	/// The field editor of the key window's focused text field.
	private static var focusedTextField: NSTextView? {
		guard
			let field = NSApplication.shared.keyWindow?.firstResponder as? NSTextView,
			field.isFieldEditor
		else { return nil }

		return field
	}

	private func postKey(
		keyCode: UInt16,
		characters: String,
		modifiers: NSEvent.ModifierFlags
	) -> Bool {
		guard let window = NSApplication.shared.keyWindow ?? mainWindow()
		else { return false }

		for type in [NSEvent.EventType.keyDown, .keyUp] {
			guard let event = NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: modifiers,
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				characters: characters,
				charactersIgnoringModifiers: characters,
				isARepeat: false,
				keyCode: keyCode
			)
			else { return false }

			NSApplication.shared.postEvent(event, atStart: false)
		}
		return true
	}

	private static func modifierFlags(_ names: [String]) -> NSEvent.ModifierFlags {
		names.reduce(into: []) { flags, name in
			switch name {
			case "command": flags.insert(.command)
			case "shift": flags.insert(.shift)
			case "option": flags.insert(.option)
			case "control": flags.insert(.control)
			default: break
			}
		}
	}

	private func reply(_ reply: Reply) {
		guard let json = try? JSONEncoder().encode(reply) else { return }
		FileHandle.standardOutput.write(Data("ARX_BENCHMARK_DRIVER ".utf8) + json + Data("\n".utf8))
	}
}
