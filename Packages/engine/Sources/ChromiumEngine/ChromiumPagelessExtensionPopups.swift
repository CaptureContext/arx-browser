import ChromiumBridge
import Darwin
import Foundation

/// `uint32_t ArxEngineOpenExtensionPopup(const char* profile_key, const char* extension_id,
/// double screen_x, double screen_y, bool anchored)` (DEV-1371): main thread. Opens an
/// extension's action popup with no page under it, in an ordinary profile, hung by the middle of
/// its top edge from the AppKit screen point when `anchored`, else centred on the key window's
/// screen. Answers an `ArxExtensionActionRunStatus`. Outside the ABI table: engines built before
/// it lack it.
internal typealias ChromiumOpenExtensionPopupFunction = @convention(c) (
	UnsafePointer<CChar>?,
	UnsafePointer<CChar>?,
	Double,
	Double,
	Bool
) -> UInt32

/// `size_t ArxEngineCopyExtensionPopups(const char* profile_key, char* buffer, size_t capacity)`
/// (DEV-1371): main thread. The extensions whose popup would open with no page in that ordinary
/// profile now, one `id<TAB>name<LF>` line each in UTF-8, the name with no control characters.
/// Returns the length, copying only when `capacity` holds it all; 0 when there are none.
internal typealias ChromiumCopyExtensionPopupsFunction = @convention(c) (
	UnsafePointer<CChar>?,
	UnsafeMutablePointer<CChar>?,
	Int
) -> Int

internal let ChromiumOpenExtensionPopupSymbol: String = "ArxEngineOpenExtensionPopup"
internal let ChromiumCopyExtensionPopupsSymbol: String = "ArxEngineCopyExtensionPopups"

/// The page-less popup exports (DEV-1371), both or neither.
internal struct ChromiumPagelessPopupFunctions {
	internal var open: ChromiumOpenExtensionPopupFunction
	internal var copy: ChromiumCopyExtensionPopupsFunction

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let open = dlsym(handle, ChromiumOpenExtensionPopupSymbol),
			let copy = dlsym(handle, ChromiumCopyExtensionPopupsSymbol)
		else { return nil }

		return .init(
			open: unsafeBitCast(open, to: ChromiumOpenExtensionPopupFunction.self),
			copy: unsafeBitCast(copy, to: ChromiumCopyExtensionPopupsFunction.self)
		)
	}
}

/// Where a popup opened with no page goes (DEV-1371).
public enum ChromiumExtensionPopupPlacement: Equatable, Sendable {
	/// Hung by the middle of its top edge from an AppKit screen point, inside that screen.
	case anchored(CGPoint)

	/// Centred on the key window's screen.
	case centered
}

extension ChromiumRuntime {
	/// Whether this engine opens an extension's popup with no page (DEV-1371).
	public var supportsPagelessExtensionPopups: Bool {
		state == .running && optionalExports.pagelessPopups != nil
	}

	/// The extensions whose popup would open with no page in the ordinary profile `profileID`
	/// now: enabled, Manifest V3, not a component, no permission increase waiting, with an action
	/// popup. Empty for a private or unloaded profile, and with an engine built before it.
	public func extensionPopupsWithoutPage(in profileID: UUID) -> [ChromiumPagelessExtensionPopup] {
		guard state == .running, let functions = optionalExports.pagelessPopups else { return [] }

		let key = profileID.uuidString.lowercased()
		var length = functions.copy(key, nil, 0)
		guard length > 0, length <= Self.maximumExtensionPopupListBytes else { return [] }

		// The list may grow between the two calls; read again into a larger buffer once.
		for _ in 0..<2 {
			var buffer = [CChar](repeating: 0, count: length + 1)
			let copied = buffer.withUnsafeMutableBufferPointer { pointer in
				functions.copy(key, pointer.baseAddress, length)
			}
			guard copied > length else {
				let bytes = buffer.prefix(copied).map { UInt8(bitPattern: $0) }
				return ChromiumPagelessExtensionPopup.parse(String(decoding: bytes, as: UTF8.self))
			}
			guard copied <= Self.maximumExtensionPopupListBytes else { return [] }
			length = copied
		}
		return []
	}

	/// A profile holds a few hundred extensions at most; a longer list isn't read.
	nonisolated internal static let maximumExtensionPopupListBytes: Int = 1 << 20

	/// Opens `extensionID`'s action popup with no page under it, in the ordinary profile
	/// `profileID` (DEV-1371). The extension finds no current window then:
	/// `tabs.query({active: true, currentWindow: true})` answers no tab. No activeTab is granted
	/// and `action.onClicked` never fires, so an extension without a popup is `.refused`. Asked
	/// for again, the open popup comes forward. Only for the person's own choice.
	public func openExtensionPopupWithoutPage(
		_ extensionID: String,
		in profileID: UUID,
		placement: ChromiumExtensionPopupPlacement
	) throws(ChromiumExtensionActionFailure) {
		guard state == .running, let functions = optionalExports.pagelessPopups
		else { throw .unavailable }

		let point: CGPoint
		let anchored: Bool
		switch placement {
		case let .anchored(anchor):
			point = anchor
			anchored = true
		case .centered:
			point = .zero
			anchored = false
		}
		guard ChromiumExtension.validID(extensionID), point.x.isFinite, point.y.isFinite
		else { throw .invalid }

		let status = functions.open(
			profileID.uuidString.lowercased(),
			extensionID,
			Double(point.x),
			Double(point.y),
			anchored
		)
		switch status {
		case UInt32(ARX_EXTENSION_ACTION_RUN_POPUP.rawValue): return
		case UInt32(ARX_EXTENSION_ACTION_RUN_INVALID.rawValue): throw .invalid
		case UInt32(ARX_EXTENSION_ACTION_RUN_REFUSED.rawValue): throw .refused
		default: throw .unavailable
		}
	}
}

/// An extension whose popup opens with no page (DEV-1371).
public struct ChromiumPagelessExtensionPopup: Equatable, Sendable {
	public var id: String
	public var name: String

	public init(id: String, name: String) {
		self.id = id
		self.name = name
	}

	/// The engine's `id<TAB>name<LF>` lines; a line with an invalid ID or no name is skipped, and
	/// an ID listed twice counts once.
	internal static func parse(_ text: String) -> [Self] {
		var seen: Set<String> = []
		return text.split(separator: "\n").compactMap { line in
			let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
			guard fields.count == 2 else { return nil }

			let id = String(fields[0])
			let name = fields[1].trimmingCharacters(in: .whitespaces)
			guard ChromiumExtension.validID(id), !name.isEmpty, seen.insert(id).inserted else { return nil }

			return .init(id: id, name: name)
		}
	}
}
