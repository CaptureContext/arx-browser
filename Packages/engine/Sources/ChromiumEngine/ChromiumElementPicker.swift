import AppKit
import ElementPicker
import Foundation

/// A Chromium page as the element picker sees it (DEV-1201): its view, its address and its
/// translation world, the app's own isolated world of the main frame.
@MainActor
internal final class ChromiumElementPickerPage: ElementPickerPage {
	private let runtime: ChromiumRuntime
	private let page: ChromiumPage

	internal init(
		runtime: ChromiumRuntime,
		page: ChromiumPage
	) {
		self.runtime = runtime
		self.page = page
	}

	internal var elementPickerView: NSView { page.view }
	internal var elementPickerURL: URL? { page.navigation.url }

	internal func evaluateElementPickerScript(
		_ source: String,
		maximumBytes: Int
	) async throws -> ElementPickerReply {
		let value: ChromiumScriptValue
		do {
			value = try await runtime.evaluateTranslationScript(
				page,
				source: source,
				maximumBytes: maximumBytes,
				timeoutMilliseconds: 2_000
			)
		} catch ChromiumDeveloperFailure.busy {
			return .busy
		} catch ChromiumDeveloperFailure.timedOut {
			return .timedOut
		}

		guard case let .json(text) = value else { return .other }
		return .json(text)
	}
}

extension ChromiumRuntime {
	/// Whether this engine runs Arx's own element picker (DEV-1201): it runs the app's scripts in
	/// a page's translation world.
	public var supportsElementPicker: Bool {
		supportsTranslationScripts
	}

	/// Whether the picker may run on `page`: an ordinary http(s) page, never a private one.
	public func canPickElements(on page: ChromiumPage) -> Bool {
		supportsElementPicker
			&& !page.isPrivate
			&& !page.isClosed
			&& pages[page.id] === page
			&& page.navigation.url.flatMap(ElementPicker.site(of:)) != nil
	}

	/// Runs Arx's own element picker on `page` until it ends with one pick, handed to `save`.
	/// `unavailable`, without opening, where it can't run.
	public func pickElement(
		on page: ChromiumPage,
		style: ElementPicker.Style,
		save: @MainActor (String) -> Bool
	) async -> ElementPicker.Outcome {
		guard canPickElements(on: page) else { return .unavailable }

		return await ElementPicker.pick(on: ChromiumElementPickerPage(runtime: self, page: page), style: style, save: save)
	}

	/// Hide Element's mode (DEV-1298) on `page`: see ``ElementPicker/hideElements(on:style:cursor:save:events:)``.
	/// False, without opening, where it can't run.
	public func hideElements(
		on page: ChromiumPage,
		style: ElementPicker.Style,
		cursor: NSCursor? = nil,
		save: @escaping @MainActor (String) -> Bool,
		events: @escaping @MainActor (ElementPicker.HidingEvent) -> Void
	) async -> Bool {
		guard canPickElements(on: page) else { return false }

		return await ElementPicker.hideElements(
			on: ChromiumElementPickerPage(runtime: self, page: page),
			style: style,
			cursor: cursor,
			save: save,
			events: events
		)
	}

	/// Hands Hide Element's mode on `page` what the app asks of it (DEV-1298). False when no
	/// mode is open there.
	@discardableResult
	public func sendHidingCommand(
		_ command: ElementPicker.HidingCommand,
		on page: ChromiumPage
	) -> Bool {
		ElementPicker.send(command, over: page.view)
	}
}
