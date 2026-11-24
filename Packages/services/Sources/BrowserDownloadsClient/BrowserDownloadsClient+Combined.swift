import BrowserCore
import Foundation

extension BrowserDownloadsClient {
	/// One Downloads list over two sources (DEV-1357): Chromium's transfers and WebKit pages'.
	///
	/// The list, the counts and Cancel All cover both. Every action on one transfer goes to the
	/// source `ownsSecondary` names by its ID, the primary otherwise. `start` always goes to the
	/// primary, which downloads an address on its own.
	public static func combining(
		_ primary: Self,
		_ secondary: Self,
		ownsSecondary: @escaping @Sendable (BrowserDownload.ID) -> Bool
	) -> Self {
		func route(_ id: BrowserDownload.ID) -> Self {
			ownsSecondary(id) ? secondary : primary
		}

		return .init(
			configure: { organization in
				// The secondary's list follows the organization even when the primary fails.
				try await secondary.configure(organization)
				try await primary.configure(organization)
			},
			events: { combinedEvents(primary, secondary) },
			activeCount: { primary.activeCount() + secondary.activeCount() },
			unresumableCount: { primary.unresumableCount() + secondary.unresumableCount() },
			snapshot: { .combining(primary.snapshot(), secondary.snapshot()) },
			cancel: { try route($0).cancel($0) },
			cancelAll: {
				// Both sources stop, whichever fails first.
				var failure: (any Error)?
				do { try secondary.cancelAll() } catch { failure = error }
				try primary.cancelAll()
				if let failure { throw failure }
			},
			open: { try route($0).open($0) },
			reveal: { try route($0).reveal($0) },
			start: { try await primary.start($0, $1) },
			removeHistory: { ids in
				let owned = ids.filter(ownsSecondary)
				let removed = try secondary.removeHistory(owned)
				return removed + (try primary.removeHistory(ids.subtracting(owned)))
			},
			setPaused: { try route($0).setPaused($0, $1) },
			moveToTrash: { try route($0).moveToTrash($0) },
			removeFromList: { try route($0).removeFromList($0) }
		)
	}

	/// Each source's latest queue, merged whenever either changes. It starts with both
	/// snapshots, so the first queue a subscriber sees already holds both sources' transfers.
	@MainActor
	private static func combinedEvents(
		_ primary: Self,
		_ secondary: Self
	) -> AsyncStream<DownloadQueue> {
		let (stream, continuation) = AsyncStream<DownloadQueue>.makeStream(
			bufferingPolicy: .bufferingNewest(1)
		)
		let latest = LatestQueues(primary: primary.snapshot(), secondary: secondary.snapshot())
		continuation.yield(latest.combined)

		let primaryEvents = primary.events()
		let secondaryEvents = secondary.events()
		let tasks = [
			Task { @MainActor in
				for await queue in primaryEvents {
					latest.primary = queue
					continuation.yield(latest.combined)
				}
			},
			Task { @MainActor in
				for await queue in secondaryEvents {
					latest.secondary = queue
					continuation.yield(latest.combined)
				}
			},
		]
		continuation.onTermination = { _ in
			for task in tasks { task.cancel() }
		}
		return stream
	}
}

@MainActor
private final class LatestQueues {
	var primary: DownloadQueue
	var secondary: DownloadQueue

	init(
		primary: DownloadQueue,
		secondary: DownloadQueue
	) {
		self.primary = primary
		self.secondary = secondary
	}

	var combined: DownloadQueue { .combining(primary, secondary) }
}

extension DownloadQueue {
	/// Both queues' transfers, newest first, and the first one's message, else the second's.
	public static func combining(
		_ first: Self,
		_ second: Self
	) -> Self {
		func newestFirst(_ downloads: [BrowserDownload]) -> [BrowserDownload] {
			downloads.enumerated()
				.sorted { lhs, rhs in
					lhs.element.startedAt == rhs.element.startedAt
					? lhs.offset < rhs.offset
					: lhs.element.startedAt > rhs.element.startedAt
				}
				.map(\.element)
		}

		return .init(
			downloads: newestFirst(first.downloads + second.downloads),
			privateDownloads: newestFirst(first.privateDownloads + second.privateDownloads),
			message: first.message ?? second.message
		)
	}
}
