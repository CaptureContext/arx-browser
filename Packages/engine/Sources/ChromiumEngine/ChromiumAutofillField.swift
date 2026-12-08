import CoreGraphics
import Foundation

/// `void ArxEngineSetAutofillFieldHandler(handler, context)` (DEV-1487): main thread. The handler
/// hears, after the engine's own task, that an editable element of an ordinary page took focus,
/// with its bounds, or that focus left it. Outside the ABI table, like the other optional exports:
/// an engine built before it never reports a field, and the app's own autofill rows show only
/// beside the engine's suggestions.
internal typealias ChromiumAutofillFieldHandler = @convention(c) (
	UnsafeMutableRawPointer?,
	UInt64,
	UnsafePointer<UInt8>?,
	Int
) -> Void

internal typealias ChromiumSetAutofillFieldHandlerFunction = @convention(c) (
	ChromiumAutofillFieldHandler?,
	UnsafeMutableRawPointer?
) -> Void

internal let ChromiumSetAutofillFieldHandlerSymbol: String = "ArxEngineSetAutofillFieldHandler"

/// What the engine reports about a page's focused field. Never its value or its kind.
public enum ChromiumAutofillField: Equatable, Sendable {
	/// An editable element took focus. Its bounds are in the page view's points from its top left,
	/// as ``ChromiumAutofillSuggestions/field`` is.
	case focused(CGRect)

	/// Focus left it.
	case blurred

	/// Nil for anything malformed.
	internal static func decode(_ data: Data) -> Self? {
		struct Report: Decodable {
			var state: String
			var x: Double?
			var y: Double?
			var width: Double?
			var height: Double?
		}

		guard let report = try? JSONDecoder().decode(Report.self, from: data) else { return nil }

		switch report.state {
		case "blurred":
			return .blurred

		case "focused":
			guard
				let x = report.x, let y = report.y,
				let width = report.width, let height = report.height,
				[x, y, width, height].allSatisfy(\.isFinite),
				width >= 0, height >= 0
			else { return nil }

			return .focused(CGRect(x: x, y: y, width: width, height: height))

		default:
			return nil
		}
	}
}

@MainActor
private var autofillFieldHandlers: [ObjectIdentifier: (ChromiumPage, ChromiumAutofillField) -> Void] = [:]

extension ChromiumRuntime {
	/// Whether this engine reports which field has focus (DEV-1487).
	public var supportsAutofillFieldReports: Bool {
		optionalExports.setAutofillFieldHandler != nil
	}

	/// Hears each ordinary page's focused field. Nil stops.
	public func observeAutofillFields(_ handler: ((ChromiumPage, ChromiumAutofillField) -> Void)?) {
		guard let setHandler = optionalExports.setAutofillFieldHandler else { return }

		autofillFieldHandlers[ObjectIdentifier(self)] = handler
		guard handler != nil else {
			setHandler(nil, nil)
			return
		}

		setHandler(
			{ context, page, json, count in
				MainActor.assumeIsolated { ChromiumRuntime.autofillFieldChanged(context, page, json, count) }
			},
			Unmanaged.passUnretained(self).toOpaque()
		)
	}

	/// Reports bigger than this are malformed.
	private static let maximumAutofillFieldBytes: Int = 1024

	private static func autofillFieldChanged(
		_ context: UnsafeMutableRawPointer?,
		_ page: UInt64,
		_ json: UnsafePointer<UInt8>?,
		_ count: Int
	) {
		guard let context, let json, (1...maximumAutofillFieldBytes).contains(count) else { return }

		let runtime = Unmanaged<ChromiumRuntime>.fromOpaque(context).takeUnretainedValue()
		guard
			let owner = runtime.pages[page],
			let handler = autofillFieldHandlers[ObjectIdentifier(runtime)],
			let field = ChromiumAutofillField.decode(Data(bytes: json, count: count))
		else { return }

		handler(owner, field)
	}
}
