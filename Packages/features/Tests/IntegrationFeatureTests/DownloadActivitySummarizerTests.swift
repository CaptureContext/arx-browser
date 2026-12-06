import AppUI
import BrowserCore
import BrowserDownloadsClient
import Foundation
import _ComposableArchitecture
import Testing

@testable import AppFeature

/// The Library button's download ring (DEV-1391): overall progress of a window's running
/// transfers, and counts of the ones that start and complete after Arx began watching.
extension IntegrationFeatureTests {
	private static let profile: Profile.ID = .init(rawValue: UUID())

	private static func download(
		_ guid: String,
		_ status: BrowserDownload.Status,
		received: Int64 = 0,
		total: Int64 = 0,
		isPrivate: Bool = false
	) -> BrowserDownload {
		.init(
			id: .init(profileID: profile, guid: guid),
			profileName: "Personal",
			spaceName: nil,
			url: nil,
			target: nil,
			filename: guid,
			status: status,
			receivedBytes: received,
			totalBytes: total,
			startedAt: .now,
			interruptReason: 0,
			isDangerous: false,
			isMissing: false,
			isPrivate: isPrivate
		)
	}

	@Test
	internal func transfersRunningAtLaunchNeitherLiftNorCheck() {
		var summarizer = DownloadActivitySummarizer()
		let scope = SidebarDownloadActivity.Scope.profile(Self.profile.rawValue)
		let first = summarizer.summaries(after: .init(downloads: [
			Self.download("a", .inProgress, received: 50, total: 100),
			Self.download("old", .complete, received: 10, total: 10),
		]))
		#expect(first[scope] == .init(activeCount: 1, fraction: 0.5, started: 0, finished: 0))
	}

	@Test
	internal func aNewTransferStartsAndCompletes() {
		var summarizer = DownloadActivitySummarizer()
		let scope = SidebarDownloadActivity.Scope.profile(Self.profile.rawValue)
		_ = summarizer.summaries(after: .init(downloads: []))

		let running = summarizer.summaries(after: .init(downloads: [
			Self.download("b", .inProgress, received: 25, total: 100),
			Self.download("c", .inProgress, received: 0, total: 0),
		]))
		#expect(running[scope] == .init(activeCount: 2, fraction: 0.25, started: 2, finished: 0))

		let done = summarizer.summaries(after: .init(downloads: [
			Self.download("b", .complete, received: 100, total: 100),
			Self.download("c", .cancelled),
		]))
		#expect(done[scope] == .init(activeCount: 0, fraction: nil, started: 2, finished: 1))
	}

	/// A small file can start and finish between two snapshots: first seen complete, it still counts
	/// as started and finished, so the button plays its fill and check. One that finished before
	/// watching began doesn't.
	@Test
	internal func aTransferFirstSeenCompleteCountsIfItStartedSinceWatching() {
		let since: Date = .now
		var summarizer = DownloadActivitySummarizer(since: since)
		let scope = SidebarDownloadActivity.Scope.profile(Self.profile.rawValue)
		var old = Self.download("old", .complete, received: 10, total: 10)
		old.startedAt = since.addingTimeInterval(-60)
		_ = summarizer.summaries(after: .init(downloads: [old]))

		var instant = Self.download("skills.zip", .complete, received: 10, total: 10)
		instant.startedAt = since.addingTimeInterval(5)
		let done = summarizer.summaries(after: .init(downloads: [old, instant]))
		#expect(done[scope] == .init(activeCount: 0, fraction: nil, started: 1, finished: 1))

		// Seen again, it counts once.
		let again = summarizer.summaries(after: .init(downloads: [old, instant]))
		#expect(again[scope] == .init(activeCount: 0, fraction: nil, started: 1, finished: 1))
	}

	/// The downloads button greys its water only while every running transfer is paused.
	@Test
	internal func pausedTransfersAreCounted() {
		var summarizer = DownloadActivitySummarizer()
		let scope = SidebarDownloadActivity.Scope.profile(Self.profile.rawValue)
		var paused = Self.download("p", .inProgress, received: 30, total: 100)
		paused.isPaused = true
		let summary = summarizer.summaries(after: .init(downloads: [
			paused,
			Self.download("r", .inProgress, received: 10, total: 100),
		]))
		#expect(summary[scope] == .init(activeCount: 2, pausedCount: 1, fraction: 0.2, started: 0, finished: 0))
	}

	@Test
	internal func privateTransfersHaveTheirOwnScope() {
		var summarizer = DownloadActivitySummarizer()
		_ = summarizer.summaries(after: .init(downloads: []))
		let summaries = summarizer.summaries(after: .init(
			downloads: [],
			privateDownloads: [Self.download("p", .inProgress, received: 1, total: 4, isPrivate: true)]
		))
		#expect(summaries[.privateTransfers] == .init(activeCount: 1, fraction: 0.25, started: 1, finished: 0))
		#expect(summaries[.profile(Self.profile.rawValue)] == nil)
	}

	/// The feed follows the client the app gives it. It used to read its own as a dependency
	/// outside the store, which is the empty default whose queue never changes: the Library
	/// button showed no download at all, one that arrived at once included.
	@MainActor
	@Test
	internal func theFeedFollowsTheClientItIsGiven() async throws {
		let (queues, continuation) = AsyncStream<DownloadQueue>.makeStream()
		let since = Date(timeIntervalSince1970: 1_000_000)
		withDependencies {
			$0.date = .constant(since)
		} operation: {
			DownloadActivityFeed.start(downloads: .init(events: { queues }))
		}
		let scope = SidebarDownloadActivity.Scope.profile(Self.profile.rawValue)

		var instant = Self.download(
			"instant",
			.complete,
			received: 10,
			total: 10
		)
		instant.startedAt = since.addingTimeInterval(5)
		continuation.yield(.init(downloads: []))
		continuation.yield(.init(downloads: [instant]))

		for _ in 0 ..< 100 where DownloadActivityFeed.activity.summary(for: scope).finished == 0 {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(DownloadActivityFeed.activity.summary(for: scope) == .init(started: 1, finished: 1))
		continuation.finish()
	}

	@Test
	internal func sizeUnknownTransfersLeaveTheRingIndeterminate() {
		#expect(DownloadActivitySummarizer.fraction(of: [Self.download("x", .inProgress)]) == nil)
	}
}
