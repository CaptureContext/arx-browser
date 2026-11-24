import BrowserCore
import BrowserDownloadsClient
import Foundation

/// The Downloads list's records of WebKit pages' transfers (DEV-1357), newest first.
///
/// Ordinary records are saved to `file` when they start, finish, stop or leave the list, never
/// on a progress tick; private ones never are. A transfer in progress when the app quit comes
/// back interrupted: WebKit keeps nothing a relaunch could continue it from.
internal struct WebKitDownloadLedger {
	internal private(set) var records: [BrowserDownload.ID: BrowserDownload] = [:]
	private var order: [BrowserDownload.ID] = []
	private let file: URL?

	/// Chromium's reason for a transfer the browser's shutdown stopped, which the list and its
	/// sounds treat as nothing to report.
	internal static let shutdownReason: Int = 41

	internal init(file: URL? = nil) {
		self.file = file
		guard
			let file,
			let data = try? Data(contentsOf: file),
			let stored = try? JSONDecoder().decode(Stored.self, from: data)
		else { return }

		for var record in stored.records where !record.isPrivate && WebKitDownloads.owns(record.id) {
			if record.status == .inProgress {
				record.status = .interrupted
				record.interruptReason = Self.shutdownReason
			}
			if record.status == .complete, let target = record.target, target.isFileURL {
				record.isMissing = !FileManager.default.fileExists(atPath: target.path(percentEncoded: false))
			}
			records[record.id] = record
		}
		reorder()
	}

	internal var snapshot: DownloadQueue {
		let values = order.compactMap { records[$0] }
		return .init(downloads: values, privateDownloads: values)
	}

	internal var activeCount: Int {
		records.values.count { $0.status == .inProgress }
	}

	// MARK: - Changes

	internal mutating func insert(_ record: BrowserDownload) {
		records[record.id] = record
		reorder()
		persist()
	}

	/// Changes a record; `persists` saves the list too, for a change of state rather than progress.
	internal mutating func update(
		_ id: BrowserDownload.ID,
		persists: Bool = true,
		_ change: (inout BrowserDownload) -> Void
	) {
		guard var record = records[id] else { return }
		change(&record)
		records[id] = record
		if persists { persist() }
	}

	/// Forgets finished transfers among `ids`; returns how many. Transfers in progress stay.
	@discardableResult
	internal mutating func removeFinished(_ ids: some Sequence<BrowserDownload.ID>) -> Int {
		var removed = 0
		for id in ids where records[id].map({ $0.status != .inProgress }) == true {
			records[id] = nil
			removed += 1
		}
		guard removed > 0 else { return 0 }
		reorder()
		persist()
		return removed
	}

	/// A private session ended: its transfers leave the list.
	internal mutating func removePrivate(of profileID: Profile.ID) {
		let before = records.count
		records = records.filter { !($0.value.isPrivate && $0.key.profileID == profileID) }
		if records.count != before { reorder() }
	}

	/// Follows the organization's profiles: one merged into another keeps its transfers under the
	/// kept one (DEV-1216), and a deleted profile's ordinary transfers leave the list. Private
	/// transfers stay; their profiles aren't the organization's.
	internal mutating func configure(
		profileIDs: Set<Profile.ID>,
		kept: (Profile.ID) -> Profile.ID
	) {
		guard !profileIDs.isEmpty else { return }
		var changed = false
		for (id, record) in records where !record.isPrivate && !profileIDs.contains(id.profileID) {
			records[id] = nil
			changed = true
			let keptID = kept(id.profileID)
			guard keptID != id.profileID, profileIDs.contains(keptID) else { continue }
			var moved = record
			moved.id = .init(profileID: keptID, guid: id.guid)
			records[moved.id] = moved
		}
		guard changed else { return }
		reorder()
		persist()
	}

	/// The file of a finished transfer Open, Show in Finder or Move to Trash acts on.
	internal mutating func fileForOpening(_ id: BrowserDownload.ID) throws -> URL {
		guard let record = records[id]
		else { throw BrowserDownloadsClient.Failure.missingDownload }
		guard record.status == .complete, let target = record.target, target.isFileURL
		else { throw BrowserDownloadsClient.Failure.notOpenable }

		let exists = FileManager.default.fileExists(atPath: target.path(percentEncoded: false))
		if record.isMissing == exists {
			update(id) { $0.isMissing = !exists }
		}
		guard exists else { throw BrowserDownloadsClient.Failure.fileMissing }
		return target
	}

	// MARK: - Storage

	private struct Stored: Codable {
		var records: [BrowserDownload]
	}

	private mutating func reorder() {
		order = records.values
			.sorted { $0.startedAt == $1.startedAt ? $0.id.guid < $1.id.guid : $0.startedAt > $1.startedAt }
			.map(\.id)
	}

	private func persist() {
		guard let file else { return }
		let stored = Stored(records: order.compactMap { records[$0] }.filter { !$0.isPrivate })
		guard let data = try? JSONEncoder().encode(stored) else { return }
		try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		try? data.write(to: file, options: .atomic)
	}
}
