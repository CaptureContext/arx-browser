import AppKit
import Foundation

/// A page the element picker runs on, Chromium's or WebKit's (DEV-1019).
@MainActor
public protocol ElementPickerPage: AnyObject {
	/// The view the picker's input covers: the page's own view, which shows nothing else.
	var elementPickerView: NSView { get }

	/// The address the page shows now; its site names what's picked.
	var elementPickerURL: URL? { get }

	/// Runs one of the picker's scripts, the body of an async function, in the app's isolated
	/// world for the page's main frame, waiting at most two seconds.
	///
	/// - Throws: when the page went away or can't run it.
	func evaluateElementPickerScript(
		_ source: String,
		maximumBytes: Int
	) async throws -> ElementPickerReply
}

/// What a page made of one of the picker's scripts.
public enum ElementPickerReply: Equatable, Sendable {
	/// The script's JSON value.
	case json(String)

	/// It ran, but gave no JSON value.
	case other

	/// Another of the app's scripts held the page: this one never ran.
	case busy

	/// No answer in time: it may have run.
	case timedOut
}

extension ElementPicker {
	/// A picker that stays open this long, forgotten in a background tab, closes.
	internal static let longestSession: Duration = .seconds(15 * 60)

	/// Runs the picker on `page` until it ends with one pick, handed to `save` as its line. ⇧⌘H
	/// again closes a picker that's open, which ends this session as `closed`; so does cancelling
	/// the task.
	@MainActor
	public static func pick(
		on page: some ElementPickerPage,
		style: Style,
		save: @MainActor (String) -> Bool
	) async -> Outcome {
		let opening = open(style: style, request: UUID().uuidString)
		guard let opened = await event(on: page, source: opening) else {
			// Cancelled while it opened: it may be on the page with nothing left to save a pick.
			if Task.isCancelled { closeSoon(on: page) }
			return .closed
		}
		guard opened.state == "active", let session = opened.session
		else { return .closed }

		// The app's view over the page takes the pointer and the keys while it's open (DEV-1206).
		let view = page.elementPickerView
		let input = ElementPickerInput.install(over: view)
		defer { input.remove() }

		let start = ContinuousClock.now
		while ContinuousClock.now - start < longestSession {
			// Looks at once when there's input, else every 100 ms.
			do {
				try await waitForInput(input)
			} catch {
				closeSoon(on: page)
				return .closed
			}

			let commands = input.drain()
			do {
				let source = poll(session: session, commands: commands, backing: backing(of: view))
				let event: Event
				switch try await reply(on: page, source: source) {
				case let .event(reply):
					event = reply

				case .busy:
					// Refused before it ran: the commands go with the next look.
					input.restore(commands)
					continue

				case .timedOut:
					// It may have run, so its commands aren't sent again: a second ↑ would widen twice.
					continue
				}

				switch event.state {
				case "active":
					continue

				case "picked":
					guard
						let selector = event.selector,
						let url = page.elementPickerURL,
						let site = site(of: url),
						let filter = filter(site: site, selector: selector)
					else { return .closed }

					return save(filter) ? .hidden(filter: filter) : .refused(filter: filter)

				default:
					return .closed
				}
			} catch {
				if Task.isCancelled { closeSoon(on: page) }
				return .closed
			}
		}

		closeSoon(on: page)
		return .closed
	}

	/// Hide Element's mode (DEV-1298): the picker stays open over `page`, each pick handed to
	/// `save` as it's made, until Done, ⇧⌘H again, the page going away or the task being
	/// cancelled. `events` hears each pick, the outline's box, what the app's commands came to
	/// and the keys it answers. `cursor` is the pointer over the page. True once it ends; false
	/// when it never opened.
	@MainActor
	public static func hideElements(
		on page: some ElementPickerPage,
		style: Style,
		cursor: NSCursor? = nil,
		save: @escaping @MainActor (String) -> Bool,
		events: @escaping @MainActor (HidingEvent) -> Void
	) async -> Bool {
		var style = style
		style.keepsOpen = true
		let opening = open(style: style, request: UUID().uuidString)
		guard let opened = await event(on: page, source: opening) else {
			if Task.isCancelled { closeSoon(on: page) }
			return true
		}
		guard opened.state == "active", let session = opened.session
		else { return true }

		let view = page.elementPickerView
		let input = ElementPickerInput.install(over: view)
		if let cursor { input.cursor = cursor }
		input.takesAppKeys = true
		defer { input.remove() }
		events(.opened)

		var target: CGRect?
		let start = ContinuousClock.now
		session: while ContinuousClock.now - start < longestSession {
			do {
				try await waitForInput(input)
			} catch {
				closeSoon(on: page)
				return true
			}

			// The input may have been retired by a newer session on the page.
			guard input.superview != nil else { return true }

			// A key the app answers waits for the input before it, so ⌘Z right after a click
			// takes back that click's pick, not the one before.
			var commands = input.drain()
			while true {
				let split = commands.firstIndex(where: \.isAppKey) ?? commands.endIndex
				let scriptCommands = Array(commands[..<split])
				let event: Event
				do {
					let source = poll(session: session, commands: scriptCommands, backing: backing(of: view))
					switch try await reply(on: page, source: source, maximumBytes: 65_536) {
					case let .event(reply):
						event = reply

					case .busy:
						input.restore(commands)
						continue session

					case .timedOut:
						// The script's part may have run; the keys still wait their turn.
						input.restore(Array(commands[split...]))
						continue session
					}
				} catch {
					if Task.isCancelled { closeSoon(on: page) }
					return true
				}

				// A look that ends the session still tells what came with it, such as a click or
				// an element shown again in the same batch as Done.
				report(event, input: input, url: page.elementPickerURL, save: save, events: events)
				guard event.state == "active" else { return true }

				let box = event.target?.rect
				if box != target {
					target = box
					events(.target(box))
				}

				var rest = commands[split...]
				while let first = rest.first, case let .app(key) = first {
					events(.key(key))
					rest.removeFirst()
				}
				guard !rest.isEmpty else { break }
				commands = Array(rest)
			}
		}

		closeSoon(on: page)
		return true
	}

	/// Hands Hide Element's mode over `view` what the app asks of it (DEV-1298). False when no
	/// mode is open there.
	@MainActor
	@discardableResult
	public static func send(
		_ command: HidingCommand,
		over view: NSView
	) -> Bool {
		guard
			let input = ElementPickerInput.current(over: view),
			input.takesAppKeys
		else { return false }

		switch command {
		case let .unhide(filter):
			guard let selector = selector(of: filter) else { return false }
			input.unhiddenLines[selector, default: []].append(filter)
			input.enqueue(.unhide(selector))

		case let .describe(filters):
			var selectors: [String] = []
			for filter in filters {
				guard let selector = selector(of: filter) else { continue }
				if input.describedLines[selector] == nil { selectors.append(selector) }
				input.describedLines[selector, default: []].insert(filter)
			}
			guard !selectors.isEmpty else { return !input.describedLines.isEmpty }
			input.enqueue(.describe(selectors))

		case let .listOpen(isOpen):
			input.listIsOpen = isOpen

		case let .pickAction(action):
			input.enqueue(.action(action))

		case .close:
			input.takesAppKeys = false
			input.enqueue(.key("Escape"))
		}
		return true
	}

	/// The picker's view over `view` while a picker is open there, which takes the keyboard in
	/// the page's place (DEV-1206).
	@MainActor
	public static func inputView(over view: NSView) -> NSView? {
		ElementPickerInput.current(over: view)
	}

	// MARK: - Helpers

	/// Tells what a look at Hide Element's mode came to: its picks, saved, and what the app's
	/// commands did, named by the very lines the app asked about, which may be a parent domain's.
	@MainActor
	private static func report(
		_ event: Event,
		input: ElementPickerInput,
		url: URL?,
		save: @MainActor (String) -> Bool,
		events: @MainActor (HidingEvent) -> Void
	) {
		let site = url.flatMap(site(of:))
		for pick in event.picks ?? [] {
			guard
				let site,
				let filter = filter(site: site, selector: pick.selector)
			else { continue }

			// A pick to adjust stays on the page and out of the profile's hidden elements.
			if pick.action == "select" {
				events(.selected(filter: filter, description: .init(label: pick.label, kind: pick.kind)))
				continue
			}
			events(save(filter)
			? .hidden(filter: filter, description: .init(label: pick.label, kind: pick.kind))
			: .refused(filter: filter))
		}
		for (selector, isVisible) in (event.shown ?? [:]).sorted(by: { $0.key < $1.key }) {
			let asked = input.unhiddenLines.removeValue(forKey: selector) ?? []
			let fallback = site.flatMap { filter(site: $0, selector: selector) }
			for filter in asked.isEmpty ? fallback.map { [$0] } ?? [] : asked {
				events(.shown(filter: filter, isVisible: isVisible))
			}
		}
		var described: [String: Description?] = [:]
		for (selector, description) in event.described ?? [:] {
			for filter in input.describedLines.removeValue(forKey: selector) ?? [] {
				described[filter] = description
			}
		}
		if !described.isEmpty { events(.described(described)) }
	}

	@MainActor
	private static func waitForInput(_ input: ElementPickerInput) async throws {
		var waited: Duration = .zero
		repeat {
			try await Task.sleep(for: .milliseconds(16))
			waited += .milliseconds(16)
		} while !input.hasPending && waited < .milliseconds(100)
	}

	@MainActor
	private static func backing(of view: NSView) -> Double {
		Double(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
	}

	/// Closes the picker from a task of its own, which a cancelled session's can't do: the
	/// engines' script requests check for cancellation first.
	@MainActor
	private static func closeSoon(on page: some ElementPickerPage) {
		Task { @MainActor [weak page] in
			guard let page else { return }
			_ = await event(on: page, source: close)
		}
	}

	@MainActor
	private static func event(
		on page: some ElementPickerPage,
		source: String
	) async -> Event? {
		for _ in 0 ..< 20 {
			do {
				switch try await reply(on: page, source: source) {
				case let .event(event): return event
				case .busy, .timedOut: break
				}
				try await Task.sleep(for: .milliseconds(50))
			} catch {
				return nil
			}
		}
		return nil
	}

	private enum Reply {
		case event(Event)

		/// Another of the app's scripts held the page: this one never ran.
		case busy

		/// No answer in time: it may have run.
		case timedOut
	}

	@MainActor
	private static func reply(
		on page: some ElementPickerPage,
		source: String,
		maximumBytes: Int = 16_384
	) async throws -> Reply {
		switch try await page.evaluateElementPickerScript(source, maximumBytes: maximumBytes) {
		case let .json(text):
			guard let event = try? JSONDecoder().decode(Event.self, from: Data(text.utf8))
			else { return .event(.init(state: "closed")) }

			return .event(event)

		case .other: return .event(.init(state: "closed"))
		case .busy: return .busy
		case .timedOut: return .timedOut
		}
	}
}
