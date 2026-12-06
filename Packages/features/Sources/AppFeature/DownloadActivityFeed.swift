import AppUI
import BrowserCore
import BrowserDownloadsClient
import Foundation
import _ComposableArchitecture

/// Keeps the Library button's download ring current (DEV-1391) from the download queue's own
/// stream, outside the store: a transfer's progress updates only the observable activity, which
/// only the button reads.
@MainActor
internal enum DownloadActivityFeed {
	internal static let activity: SidebarDownloadActivity = .init()

	private static var task: Task<Void, Never>?

	/// Starts following the queue, once for the app. It takes the store's own client: read as a
	/// dependency outside the store, the client is the empty default, whose queue never changes,
	/// so the button never showed a download.
	internal static func start(downloads: BrowserDownloadsClient) {
		guard task == nil else { return }

		@Dependency(\.date) var date
		let since: Date = date.now
		task = Task { @MainActor in
			var summarizer = DownloadActivitySummarizer(since: since)
			for await queue in await downloads.events() {
				activity.update(summarizer.summaries(after: queue))
			}
		}
	}
}

/// Turns queue snapshots into each window scope's summary. It counts the transfers that start and
/// complete from the first snapshot on; ones already running or done then count as neither, so
/// nothing lifts or checks at launch. A transfer first seen already complete counts as started and
/// finished if it started since watching began: a small file can finish between two snapshots,
/// and the button still shows it (as `DownloadOutcomes` plays its sound).
internal struct DownloadActivitySummarizer {
	/// When watching began.
	private let since: Date
	private var hasBaseline: Bool = false
	private var seen: Set<BrowserDownload.ID> = []
	private var completed: Set<BrowserDownload.ID> = []
	private var started: [SidebarDownloadActivity.Scope: Int] = [:]
	private var finished: [SidebarDownloadActivity.Scope: Int] = [:]

	/// - Parameter since: When watching began. The default counts no transfer first seen complete.
	internal init(since: Date = .distantFuture) {
		self.since = since
	}

	internal mutating func summaries(
		after queue: DownloadQueue
	) -> [SidebarDownloadActivity.Scope: SidebarDownloadActivity.Summary] {
		var running: [SidebarDownloadActivity.Scope: [BrowserDownload]] = [:]
		let all = queue.downloads.map { ($0, SidebarDownloadActivity.Scope.profile($0.id.profileID.rawValue)) }
			+ queue.privateDownloads.map { ($0, SidebarDownloadActivity.Scope.privateTransfers) }

		for (download, scope) in all {
			if download.status == .inProgress {
				running[scope, default: []].append(download)
				if seen.insert(download.id).inserted, hasBaseline { started[scope, default: 0] += 1 }
			} else if download.status == .complete {
				let wasSeen: Bool = seen.contains(download.id)
				let isNew: Bool = completed.insert(download.id).inserted
				if isNew, hasBaseline, wasSeen {
					finished[scope, default: 0] += 1
				} else if isNew, !wasSeen, download.startedAt >= since {
					// Started and finished between two snapshots.
					started[scope, default: 0] += 1
					finished[scope, default: 0] += 1
				}
				seen.insert(download.id)
			} else {
				seen.insert(download.id)
			}
		}
		hasBaseline = true

		var result: [SidebarDownloadActivity.Scope: SidebarDownloadActivity.Summary] = [:]
		for scope in Set(running.keys).union(started.keys).union(finished.keys) {
			let transfers = running[scope] ?? []
			result[scope] = .init(
				activeCount: transfers.count,
				pausedCount: transfers.filter(\.isPaused).count,
				fraction: Self.fraction(of: transfers),
				started: started[scope] ?? 0,
				finished: finished[scope] ?? 0
			)
		}
		return result
	}

	/// Received over total bytes of the transfers whose size is known.
	internal static func fraction(of transfers: [BrowserDownload]) -> Double? {
		let sized = transfers.filter { $0.totalBytes > 0 }
		guard !sized.isEmpty else { return nil }

		let total = sized.reduce(Int64(0)) { $0 + $1.totalBytes }
		let received = sized.reduce(Int64(0)) { $0 + min($1.receivedBytes, $1.totalBytes) }
		return min(max(Double(received) / Double(total), 0), 1)
	}
}
