import AppKit
import BrowserCore
import BrowserDownloadsClient
import WebKit

/// Every WebKit page's downloads (DEV-877, DEV-1357), listed in Arx's Downloads list beside
/// Chromium's through ``client``.
///
/// A download saves into its profile's download folder, asking where to save when the profile
/// asks; a private window follows the profile that opened it. It's listed once it has a
/// destination, with WebKit's progress, under a `webkit-` guid. Pause cancels it with WebKit's
/// resume data and Resume continues from that data, offered only when the server said it can
/// serve the rest (`Accept-Ranges: bytes` and an ETag or Last-Modified). Private transfers leave
/// the list when their private session ends; ordinary finished ones are kept across relaunches.
@MainActor
public final class WebKitDownloads: NSObject {
	nonisolated public static let guidPrefix: String = "webkit-"

	/// Whether a transfer in the Downloads list is a WebKit page's.
	nonisolated public static func owns(_ id: BrowserDownload.ID) -> Bool {
		id.guid.hasPrefix(guidPrefix)
	}

	/// The page a download started from.
	internal struct Source {
		var tabID: Tab.ID?
		var profileID: Profile.ID
		var isPrivate: Bool

		/// Where Ask where to save shows its panel; not kept alive for the transfer.
		weak var window: NSWindow?
	}

	/// A WebKit transfer: the download running now, if any, and what Resume needs.
	private struct Transfer {
		var source: Source

		/// Where WebKit writes: the record's target, or a hidden file beside it when the person
		/// chose to replace a file that's there, which takes its place once the download finishes.
		var partial: URL
		var resumeData: Data?
		var progress: NSKeyValueObservation?
	}

	/// Where a profile saves downloads; nil uses the Downloads folder without asking. The router
	/// answers from Chromium's settings for the profile, or for the one that opened a private window.
	public var settings: @MainActor (Profile.ID, Bool) async -> DownloadSettings? = { _, _ in nil }

	/// Asks where to save a file, proposing a free name in the profile's folder; nil cancels the
	/// download. A save panel, as a sheet on the page's window when it has one.
	internal var chooseDestination: @MainActor (URL, NSWindow?) async -> URL? = { proposed, window in
		await WebKitDownloads.savePanel(proposing: proposed, window: window)
	}

	/// A web view in the profile's data store that can resume a paused transfer; nil when the
	/// profile's store is gone, as a private one is once its window closes.
	internal var resumingWebView: @MainActor (Profile.ID, Bool) -> WKWebView? = { _, _ in nil }

	internal var now: @MainActor () -> Date = { Date() }
	internal var makeGUID: @MainActor () -> String = { UUID().uuidString.lowercased() }

	/// How long progress waits before it's published, so a fast transfer doesn't flood the list.
	internal var progressInterval: Duration = .milliseconds(200)

	internal private(set) var ledger: WebKitDownloadLedger
	private var transfers: [BrowserDownload.ID: Transfer] = [:]
	private var running: [ObjectIdentifier: (download: WKDownload, transfer: BrowserDownload.ID?)] = [:]
	private var pendingSources: [ObjectIdentifier: Source] = [:]
	private var organization: BrowserOrganization = .init()
	private var knownTabSpaces: [Tab.ID: String] = [:]
	private var observers: [UUID: AsyncStream<DownloadQueue>.Continuation] = [:]
	private var publishScheduled: Bool = false

	/// Ordinary finished transfers are kept in `file` across relaunches; none keeps them for the
	/// session only.
	public init(file: URL? = nil) {
		self.ledger = .init(file: file)
		super.init()
	}

	/// Starts listing a transfer a page's navigation became.
	internal func adopt(
		_ download: WKDownload,
		from source: Source
	) {
		download.delegate = self
		pendingSources[ObjectIdentifier(download)] = source
		running[ObjectIdentifier(download)] = (download, nil)
	}

	/// A private session ended: its transfers stop and leave the list.
	internal func endPrivateSession(_ profileID: Profile.ID) {
		for (id, transfer) in transfers where id.profileID == profileID && transfer.source.isPrivate {
			// A finished file stays; only an unfinished one goes with the session.
			if ledger.records[id]?.status == .inProgress {
				stop(id)
				try? FileManager.default.removeItem(at: transfer.partial)
			}
			transfers[id] = nil
		}

		// Those still waiting for a folder or the person's answer never get listed.
		for (key, source) in pendingSources where source.profileID == profileID && source.isPrivate {
			if let download = running[key]?.download {
				detach(download)
				download.cancel { _ in }
			}
		}
		ledger.removePrivate(of: profileID)
		publish()
	}

	// MARK: - Client

	public var client: BrowserDownloadsClient {
		.init(
			configure: { [self] organization in configure(organization) },
			events: { [self] in events() },
			activeCount: { [self] in ledger.activeCount },

			// WebKit can't continue a transfer after a relaunch, so a quit loses every one in progress.
			unresumableCount: { [self] in ledger.activeCount },
			snapshot: { [self] in ledger.snapshot },
			cancel: { [self] id in try cancel(id) },
			cancelAll: { [self] in
				for (id, record) in ledger.records where record.status == .inProgress {
					try? cancel(id)
				}
			},
			open: { [self] id in
				defer { publish() }
				let target = try ledger.fileForOpening(id)
				guard NSWorkspace.shared.open(target)
				else { throw BrowserDownloadsClient.Failure.couldNotOpen }
			},
			reveal: { [self] id in
				defer { publish() }
				let target = try ledger.fileForOpening(id)
				NSWorkspace.shared.activateFileViewerSelecting([target])
			},
			removeHistory: { [self] ids in
				defer { publish() }
				return ledger.removeFinished(ids.filter { ledger.records[$0]?.isPrivate == false })
			},
			setPaused: { [self] id, paused in try setPaused(id, paused: paused) },
			moveToTrash: { [self] id in
				defer { publish() }
				guard ledger.records[id]?.isPrivate == false
				else { throw BrowserDownloadsClient.Failure.missingDownload }

				let target = try ledger.fileForOpening(id)
				do {
					try FileManager.default.trashItem(at: target, resultingItemURL: nil)
				} catch {
					throw BrowserDownloadsClient.Failure.couldNotTrash
				}
				ledger.removeFinished([id])
				transfers[id] = nil
			},
			removeFromList: { [self] id in
				defer { publish() }
				guard let record = ledger.records[id], record.status != .inProgress, !record.isPrivate
				else { throw BrowserDownloadsClient.Failure.missingDownload }

				ledger.removeFinished([id])
				transfers[id] = nil
			}
		)
	}

	private func configure(_ organization: BrowserOrganization) {
		self.organization = organization
		let locations = organization.tabLocations
		for tab in organization.tabs {
			let spaceID: Space.ID? = switch locations[tab.id] {
			case let .pinned(id, _), let .unpinned(id): id
			default: nil
			}
			if let name = spaceID.flatMap({ organization.spaces[id: $0] })?.name {
				knownTabSpaces[tab.id] = name
			}
		}
		let profileIDs = Set(organization.profiles.map(\.id))
		let kept: (Profile.ID) -> Profile.ID = { id in
			.init(rawValue: ProfileStorageAliases.shared.profileID(forStorage: id.rawValue))
		}

		// A transfer of a profile merged into another goes on under the kept one (DEV-1216); one
		// of a deleted profile stops. The ledger then moves or drops their records.
		if !profileIDs.isEmpty {
			for (id, transfer) in transfers where !transfer.source.isPrivate && !profileIDs.contains(id.profileID) {
				let keptID = kept(id.profileID)
				guard keptID != id.profileID, profileIDs.contains(keptID) else {
					if ledger.records[id]?.status == .inProgress {
						stop(id)
						try? FileManager.default.removeItem(at: transfer.partial)
					}
					transfers[id] = nil
					continue
				}
				let moved = BrowserDownload.ID(profileID: keptID, guid: id.guid)
				var transfer = transfer
				transfer.source.profileID = keptID
				transfers[id] = nil
				transfers[moved] = transfer
				for (key, entry) in running where entry.transfer == id {
					running[key] = (entry.download, moved)

					// Progress reports under the moved ID.
					observeProgress(entry.download, moved)
				}
			}

			// Those still waiting for a folder or the person's answer follow too, or never get listed.
			for (key, source) in pendingSources where !source.isPrivate && !profileIDs.contains(source.profileID) {
				let keptID = kept(source.profileID)
				if profileIDs.contains(keptID) {
					pendingSources[key]?.profileID = keptID
				} else if let download = running[key]?.download {
					detach(download)
					download.cancel { _ in }
				}
			}
		}
		ledger.configure(profileIDs: profileIDs, kept: kept)
		publish()
	}

	// MARK: - Actions

	private func cancel(_ id: BrowserDownload.ID) throws {
		guard ledger.records[id]?.status == .inProgress
		else { throw BrowserDownloadsClient.Failure.missingDownload }

		stop(id)
		transfers[id]?.resumeData = nil
		let partial = transfers[id]?.partial
		ledger.update(id) { record in
			record.status = .cancelled
			record.isPaused = false
			record.canPause = false
			record.canResume = false
		}

		// The partial file is Arx's, under a name it picked or beside the file it would replace;
		// nothing can finish it now.
		if let partial { try? FileManager.default.removeItem(at: partial) }
		publish()
	}

	private func setPaused(
		_ id: BrowserDownload.ID,
		paused: Bool
	) throws {
		guard let record = ledger.records[id]
		else { throw BrowserDownloadsClient.Failure.missingDownload }
		guard paused ? record.canPause : record.canResume
		else { throw BrowserDownloadsClient.Failure.notResumable }

		if paused {
			guard let download = download(for: id)
			else { throw BrowserDownloadsClient.Failure.notResumable }

			detach(download)
			transfers[id]?.progress = nil
			download.cancel { [weak self] data in
				Task { @MainActor [weak self] in self?.paused(id, resumeData: data) }
			}
			return
		}

		guard
			let data = transfers[id]?.resumeData,
			let source = transfers[id]?.source,
			let webView = resumingWebView(source.profileID, source.isPrivate)
		else { throw BrowserDownloadsClient.Failure.notResumable }

		transfers[id]?.resumeData = nil
		ledger.update(id) { record in
			record.status = .inProgress
			record.isPaused = false
			record.canResume = false
			record.interruptReason = 0
		}
		publish()
		Task { @MainActor [weak self] in
			let download = await webView.resumeDownload(fromResumeData: data)
			self?.resumed(id, download)
		}
	}

	private func paused(
		_ id: BrowserDownload.ID,
		resumeData: Data?
	) {
		guard ledger.records[id]?.status == .inProgress else { return }
		transfers[id]?.resumeData = resumeData
		ledger.update(id) { record in
			if resumeData == nil {
				// WebKit gave nothing to continue from: the transfer stopped for good.
				record.status = .interrupted
				record.interruptReason = Self.networkFailed
				record.isPaused = false
				record.canResume = false
			} else {
				record.isPaused = true
				record.canResume = true
			}
			record.canPause = false
		}
		publish()
	}

	private func resumed(
		_ id: BrowserDownload.ID,
		_ download: WKDownload
	) {
		guard ledger.records[id]?.status == .inProgress else {
			// Cancelled while WebKit resumed it.
			download.cancel { _ in }
			return
		}
		download.delegate = self
		running[ObjectIdentifier(download)] = (download, id)
		observeProgress(download, id)
		ledger.update(id) { $0.canPause = true }
		publish()
	}

	/// Stops the running download of a transfer, if one is running, without hearing from it again.
	private func stop(_ id: BrowserDownload.ID) {
		transfers[id]?.progress = nil
		guard let download = download(for: id) else { return }
		detach(download)
		download.cancel { _ in }
	}

	private func download(for id: BrowserDownload.ID) -> WKDownload? {
		running.values.first { $0.transfer == id }?.download
	}

	private func detach(_ download: WKDownload) {
		running[ObjectIdentifier(download)] = nil
		pendingSources[ObjectIdentifier(download)] = nil
	}

	// MARK: - Progress

	private func observeProgress(
		_ download: WKDownload,
		_ id: BrowserDownload.ID
	) {
		transfers[id]?.progress = download.progress.observe(\.completedUnitCount, options: [.initial]) { [weak self] progress, _ in
			let received = progress.completedUnitCount
			let total = progress.totalUnitCount
			Task { @MainActor [weak self] in self?.progressed(id, received: received, total: total) }
		}
	}

	private func progressed(
		_ id: BrowserDownload.ID,
		received: Int64,
		total: Int64
	) {
		guard ledger.records[id]?.status == .inProgress else { return }
		ledger.update(id, persists: false) { record in
			record.receivedBytes = max(0, received)
			if total > 0 { record.totalBytes = total }
		}
		schedulePublish()
	}

	private func schedulePublish() {
		guard !publishScheduled else { return }
		publishScheduled = true
		Task { @MainActor [weak self] in
			guard let interval = self?.progressInterval else { return }
			try? await Task.sleep(for: interval)
			self?.publishScheduled = false
			self?.publish()
		}
	}

	// MARK: - Destinations

	/// The first name in `folder` that's free: `name`, then `name 2`, `name 3`, …
	internal static func freeDestination(
		for name: String,
		in folder: URL,
		exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
	) -> URL {
		let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
		let file = safe.isEmpty ? "Download" : safe
		let base = (file as NSString).deletingPathExtension
		let suffix = (file as NSString).pathExtension
		var candidate = folder.appending(path: file)
		var number = 2
		while exists(candidate) {
			let numbered = suffix.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(suffix)"
			candidate = folder.appending(path: numbered)
			number += 1
		}
		return candidate
	}

	/// Whether the server said it can send the rest of the file later: byte ranges, and a
	/// validator that tells the rest belongs to the same file.
	nonisolated internal static func canResume(_ response: URLResponse) -> Bool {
		guard let response = response as? HTTPURLResponse else { return false }
		let ranges = (response.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
		let validator = response.value(forHTTPHeaderField: "ETag") ?? response.value(forHTTPHeaderField: "Last-Modified")
		return ranges.contains("bytes") && validator?.isEmpty == false
	}

	private static func savePanel(
		proposing proposed: URL,
		window: NSWindow?
	) async -> URL? {
		let panel = NSSavePanel()
		panel.directoryURL = proposed.deletingLastPathComponent()
		panel.nameFieldStringValue = proposed.lastPathComponent
		panel.canCreateDirectories = true
		let response: NSApplication.ModalResponse = if let window {
			await panel.beginSheetModal(for: window)
		} else {
			panel.runModal()
		}
		return response == .OK ? panel.url : nil
	}

	// MARK: - Failures

	/// Chromium's interrupt reasons, so the list words them as it does Chromium's.
	nonisolated internal static let fileFailed: Int = 1
	nonisolated internal static let networkFailed: Int = 20
	nonisolated internal static let networkTimeout: Int = 21
	nonisolated internal static let networkDisconnected: Int = 22

	nonisolated internal static func interruptReason(_ error: any Error) -> Int {
		let error = error as NSError
		switch (error.domain, error.code) {
		case (NSURLErrorDomain, NSURLErrorTimedOut): return networkTimeout
		case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet),
			(NSURLErrorDomain, NSURLErrorNetworkConnectionLost): return networkDisconnected
		case (NSCocoaErrorDomain, _), (NSPOSIXErrorDomain, _): return fileFailed
		default: return networkFailed
		}
	}

	// MARK: - Events

	private func events() -> AsyncStream<DownloadQueue> {
		let token = UUID()
		let (stream, continuation) = AsyncStream<DownloadQueue>.makeStream(
			bufferingPolicy: .bufferingNewest(1)
		)
		observers[token] = continuation
		continuation.yield(ledger.snapshot)
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.observers[token] = nil }
		}
		return stream
	}

	private func publish() {
		let snapshot = ledger.snapshot
		for continuation in observers.values { continuation.yield(snapshot) }
	}
}

// MARK: - WKDownloadDelegate

extension WebKitDownloads: WKDownloadDelegate {
	public func download(
		_ download: WKDownload,
		decideDestinationUsing response: URLResponse,
		suggestedFilename: String
	) async -> URL? {
		let key = ObjectIdentifier(download)

		// A resumed transfer saves where it saved before.
		if let id = running[key]?.transfer { return transfers[id]?.partial }
		guard let asked = pendingSources[key] else { return nil }

		let settings = await settings(asked.profileID, asked.isPrivate)
		let folder = settings?.directory
			?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
			?? FileManager.default.homeDirectoryForCurrentUser
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let proposed = Self.freeDestination(for: suggestedFilename, in: folder)
		let destination: URL? = settings?.asksWhereToSave == true
		? await chooseDestination(proposed, asked.window)
		: proposed

		// Cancelled while it waited for the folder or the person, or its private session ended.
		guard running[key] != nil, let source = pendingSources[key], let destination else {
			detach(download)
			return nil
		}

		// WebKit writes only to a file that isn't there: a file the person chose to replace stays
		// until the download has finished.
		let partial = FileManager.default.fileExists(atPath: destination.path(percentEncoded: false))
		? Self.freeDestination(
			for: "." + destination.lastPathComponent + ".download",
			in: destination.deletingLastPathComponent()
		)
		: destination

		let id = BrowserDownload.ID(profileID: source.profileID, guid: Self.guidPrefix + makeGUID())
		let tab = source.isPrivate ? nil : source.tabID
		let record = BrowserDownload(
			id: id,
			profileName: source.isPrivate
			? "Private"
			: organization.profiles[id: source.profileID]?.name ?? "Profile",
			spaceName: tab.flatMap { knownTabSpaces[$0] },
			url: download.originalRequest?.url ?? response.url,
			target: destination,
			filename: destination.lastPathComponent,
			status: .inProgress,
			totalBytes: max(0, response.expectedContentLength),
			startedAt: now(),
			isPrivate: source.isPrivate,
			canPause: Self.canResume(response),
			sourceTabID: source.tabID
		)
		pendingSources[key] = nil
		running[key] = (download, id)
		transfers[id] = .init(source: source, partial: partial)
		ledger.insert(record)
		observeProgress(download, id)
		publish()
		return partial
	}

	public func downloadDidFinish(_ download: WKDownload) {
		guard let id = running.removeValue(forKey: ObjectIdentifier(download))?.transfer else { return }
		transfers[id]?.progress = nil
		transfers[id]?.resumeData = nil
		if let partial = transfers[id]?.partial, let target = ledger.records[id]?.target, partial != target {
			do {
				_ = try FileManager.default.replaceItemAt(target, withItemAt: partial)
			} catch {
				try? FileManager.default.removeItem(at: partial)
				ledger.update(id) { record in
					record.status = .interrupted
					record.interruptReason = Self.fileFailed
					record.canPause = false
					record.canResume = false
				}
				publish()
				return
			}
		}
		ledger.update(id) { record in
			record.status = .complete
			if record.totalBytes > 0 { record.receivedBytes = record.totalBytes }
			if let target = record.target,
			   let size = (try? FileManager.default.attributesOfItem(atPath: target.path(percentEncoded: false)))?[.size] as? NSNumber {
				record.receivedBytes = size.int64Value
				record.totalBytes = size.int64Value
			}
			record.isPaused = false
			record.canPause = false
			record.canResume = false
		}
		publish()
	}

	public func download(
		_ download: WKDownload,
		didFailWithError error: any Error,
		resumeData: Data?
	) {
		let key = ObjectIdentifier(download)
		pendingSources[key] = nil
		guard let id = running.removeValue(forKey: key)?.transfer else { return }
		transfers[id]?.progress = nil
		transfers[id]?.resumeData = resumeData
		ledger.update(id) { record in
			record.status = .interrupted
			record.interruptReason = Self.interruptReason(error)
			record.isPaused = false
			record.canPause = false
			record.canResume = resumeData != nil
		}
		publish()
	}
}
