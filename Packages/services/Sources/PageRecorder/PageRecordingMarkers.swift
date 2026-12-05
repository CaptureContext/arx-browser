import BrowserCore
import Foundation
import Synchronization

/// The recordings that draw their client's clicks and pointer moves, by tab (DEV-870). A
/// recording with `markers` registers here while it runs, and the click and pointer operations of
/// the same client on the same tab mark it.
public final class PageRecordingMarkers: Sendable {
	public static let shared: PageRecordingMarkers = .init()

	private struct Entry: Sendable {
		var recordingID: UUID
		var clientID: UUID
		var recorder: PageVideoRecorder
	}

	private let entries: Mutex<[Tab.ID: [Entry]]> = .init([:])

	public init() {}

	public func register(
		_ recorder: PageVideoRecorder,
		recordingID: UUID,
		tabID: Tab.ID,
		clientID: UUID
	) {
		entries.withLock {
			$0[tabID, default: []].append(.init(recordingID: recordingID, clientID: clientID, recorder: recorder))
		}
	}

	public func unregister(_ recordingID: UUID) {
		entries.withLock { entries in
			for (tabID, list) in entries {
				let kept = list.filter { $0.recordingID != recordingID }
				entries[tabID] = kept.isEmpty ? nil : kept
			}
		}
	}

	/// Marks every recording of `tabID` that `clientID` runs, at viewport points `x`, `y`.
	public func mark(
		_ kind: PageRecordingMarker.Kind,
		x: Double,
		y: Double,
		tabID: Tab.ID,
		clientID: UUID
	) async {
		let recorders = entries.withLock { $0[tabID, default: []].filter { $0.clientID == clientID }.map(\.recorder) }
		for recorder in recorders { await recorder.mark(kind, x: x, y: y) }
	}

	/// Whether `clientID` records `tabID` with markers now.
	public func isMarking(
		tabID: Tab.ID,
		clientID: UUID
	) -> Bool {
		entries.withLock { $0[tabID]?.contains { $0.clientID == clientID } ?? false }
	}
}
