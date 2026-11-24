import BrowserCore
import BrowserDownloadsClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// WebKit pages' downloads in Arx's Downloads list (DEV-1357): the ledger, the combined client's
/// routing, and real `WKDownload`s from a loopback server.
@Suite(.serialized)
@MainActor
internal struct WebKitDownloadsTests {
	private let profileID: Profile.ID = .init(rawValue: UUID())

	private func record(
		_ guid: String,
		status: BrowserDownload.Status = .complete,
		startedAt: Date = .init(timeIntervalSince1970: 1_000),
		isPrivate: Bool = false,
		profileID: Profile.ID? = nil,
		target: URL? = nil
	) -> BrowserDownload {
		.init(
			id: .init(profileID: profileID ?? self.profileID, guid: guid),
			profileName: "Profile",
			target: target,
			filename: guid,
			status: status,
			startedAt: startedAt,
			isPrivate: isPrivate
		)
	}

	private func temporaryDirectory() throws -> URL {
		let directory = FileManager.default.temporaryDirectory
			.appending(path: "WebKitDownloadsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		return directory
	}

	// MARK: - Ledger

	@Test
	internal func theLedgerKeepsOrdinaryRecordsAcrossRelaunchesAndPrivateOnesNever() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let file = directory.appending(path: "webkit-downloads.json")
		let kept = directory.appending(path: "kept.bin")
		try Data("x".utf8).write(to: kept)

		var ledger = WebKitDownloadLedger(file: file)
		ledger.insert(record("webkit-done", target: kept))
		ledger.insert(record("webkit-gone", target: directory.appending(path: "gone.bin")))
		ledger.insert(record("webkit-running", status: .inProgress, startedAt: .init(timeIntervalSince1970: 2_000)))
		ledger.insert(record("webkit-private", isPrivate: true))
		#expect(ledger.snapshot.downloads.map(\.id.guid) == ["webkit-running", "webkit-done", "webkit-gone"])
		#expect(ledger.snapshot.privateDownloads.map(\.id.guid) == ["webkit-private"])

		let relaunched = WebKitDownloadLedger(file: file)
		let records = relaunched.snapshot.downloads
		#expect(records.map(\.id.guid) == ["webkit-running", "webkit-done", "webkit-gone"])
		#expect(relaunched.snapshot.privateDownloads.isEmpty)

		// WebKit can't continue a transfer after a relaunch: it comes back stopped, quietly.
		#expect(records[0].status == .interrupted)
		#expect(records[0].interruptReason == WebKitDownloadLedger.shutdownReason)
		#expect(records[0].canResume == false)
		#expect(records[1].isMissing == false)
		#expect(records[2].isMissing == true)
	}

	@Test
	internal func removingKeepsTransfersInProgressAndPrivateSessionsLeaveTogether() {
		let other: Profile.ID = .init(rawValue: UUID())
		var ledger = WebKitDownloadLedger()
		ledger.insert(record("webkit-done"))
		ledger.insert(record("webkit-running", status: .inProgress))
		ledger.insert(record("webkit-private", isPrivate: true))
		ledger.insert(record("webkit-other-private", isPrivate: true, profileID: other))

		let ids = Set(ledger.records.keys.filter { $0.guid != "webkit-other-private" })
		#expect(ledger.removeFinished(ids.filter { $0.guid != "webkit-private" }) == 1)
		#expect(ledger.records.keys.map(\.guid).sorted() == ["webkit-other-private", "webkit-private", "webkit-running"])

		ledger.removePrivate(of: profileID)
		#expect(ledger.records.keys.map(\.guid).sorted() == ["webkit-other-private", "webkit-running"])
	}

	@Test
	internal func aDeletedProfilesTransfersGoAndAMergedOnesMove() {
		let deleted: Profile.ID = .init(rawValue: UUID())
		let merged: Profile.ID = .init(rawValue: UUID())
		var ledger = WebKitDownloadLedger()
		ledger.insert(record("webkit-kept"))
		ledger.insert(record("webkit-deleted", profileID: deleted))
		ledger.insert(record("webkit-merged", profileID: merged))
		ledger.insert(record("webkit-private", isPrivate: true, profileID: deleted))

		ledger.configure(profileIDs: [profileID]) { $0 == merged ? profileID : $0 }
		#expect(ledger.records.keys.map(\.guid).sorted() == ["webkit-kept", "webkit-merged", "webkit-private"])
		#expect(ledger.records[.init(profileID: profileID, guid: "webkit-merged")] != nil)
	}

	@Test
	internal func onlyFinishedFilesThatAreThereOpen() throws {
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let file = directory.appending(path: "file.bin")
		try Data("x".utf8).write(to: file)

		var ledger = WebKitDownloadLedger()
		ledger.insert(record("webkit-done", target: file))
		ledger.insert(record("webkit-running", status: .inProgress, target: file))
		let done = BrowserDownload.ID(profileID: profileID, guid: "webkit-done")
		#expect(try ledger.fileForOpening(done) == file)
		#expect(throws: BrowserDownloadsClient.Failure.notOpenable) {
			try ledger.fileForOpening(.init(profileID: profileID, guid: "webkit-running"))
		}

		try FileManager.default.removeItem(at: file)
		#expect(throws: BrowserDownloadsClient.Failure.fileMissing) { try ledger.fileForOpening(done) }
		#expect(ledger.records[done]?.isMissing == true)
	}

	@Test
	internal func resumingNeedsRangesAndAValidator() {
		func response(_ headers: [String: String]) -> URLResponse {
			HTTPURLResponse(url: URL(string: "https://example.com/f")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
		}
		#expect(WebKitDownloads.canResume(response(["Accept-Ranges": "bytes", "ETag": "\"1\""])))
		#expect(WebKitDownloads.canResume(response(["Accept-Ranges": "bytes", "Last-Modified": "Thu, 12 Nov 2026 00:00:00 GMT"])))
		#expect(!WebKitDownloads.canResume(response(["Accept-Ranges": "bytes"])))
		#expect(!WebKitDownloads.canResume(response(["Accept-Ranges": "none", "ETag": "\"1\""])))
		#expect(!WebKitDownloads.canResume(URLResponse(url: URL(string: "data:,x")!, mimeType: nil, expectedContentLength: 1, textEncodingName: nil)))
	}

	@Test
	internal func failuresUseChromiumsReasons() {
		#expect(WebKitDownloads.interruptReason(URLError(.timedOut)) == WebKitDownloads.networkTimeout)
		#expect(WebKitDownloads.interruptReason(URLError(.networkConnectionLost)) == WebKitDownloads.networkDisconnected)
		#expect(WebKitDownloads.interruptReason(URLError(.badServerResponse)) == WebKitDownloads.networkFailed)
		#expect(WebKitDownloads.interruptReason(CocoaError(.fileWriteNoPermission)) == WebKitDownloads.fileFailed)
	}

	@Test
	internal func freeDestinationsNumberTakenNames() {
		let folder = URL(filePath: "/tmp/folder", directoryHint: .isDirectory)
		let taken: Set<String> = ["/tmp/folder/a.txt", "/tmp/folder/a 2.txt"]
		#expect(WebKitDownloads.freeDestination(for: "a.txt", in: folder) { taken.contains($0.path) }.lastPathComponent == "a 3.txt")
		#expect(WebKitDownloads.freeDestination(for: "x/y:z", in: folder) { _ in false }.lastPathComponent == "x-y-z")
		#expect(WebKitDownloads.freeDestination(for: "", in: folder) { _ in false }.lastPathComponent == "Download")
	}

	// MARK: - Combined client

	@Test
	internal func theCombinedClientRoutesEachTransferToItsSource() throws {
		var calls: [String] = []
		func source(_ name: String, _ queue: DownloadQueue) -> BrowserDownloadsClient {
			.init(
				activeCount: { 1 },
				unresumableCount: { name == "webkit" ? 1 : 0 },
				snapshot: { queue },
				cancel: { calls.append("\(name).cancel \($0.guid)") },
				cancelAll: { calls.append("\(name).cancelAll") },
				open: { calls.append("\(name).open \($0.guid)") },
				reveal: { calls.append("\(name).reveal \($0.guid)") },
				removeHistory: { ids in
					calls.append("\(name).removeHistory \(ids.map(\.guid).sorted())")
					return ids.count
				},
				setPaused: { calls.append("\(name).setPaused \($0.guid) \($1)") },
				moveToTrash: { calls.append("\(name).moveToTrash \($0.guid)") },
				removeFromList: { calls.append("\(name).removeFromList \($0.guid)") }
			)
		}
		let chromium = source("chromium", .init(
			downloads: [record("c-new", startedAt: .init(timeIntervalSince1970: 3)), record("c-old", startedAt: .init(timeIntervalSince1970: 1))],
			message: "chromium"
		))
		let webKit = source("webkit", .init(
			downloads: [record("webkit-mid", startedAt: .init(timeIntervalSince1970: 2))],
			privateDownloads: [record("webkit-private", isPrivate: true)]
		))
		let client = BrowserDownloadsClient.combining(chromium, webKit, ownsSecondary: WebKitDownloads.owns)

		let queue = client.snapshot()
		#expect(queue.downloads.map(\.id.guid) == ["c-new", "webkit-mid", "c-old"])
		#expect(queue.privateDownloads.map(\.id.guid) == ["webkit-private"])
		#expect(queue.message == "chromium")
		#expect(client.activeCount() == 2)
		#expect(client.unresumableCount() == 1)

		let c = BrowserDownload.ID(profileID: profileID, guid: "c-old")
		let w = BrowserDownload.ID(profileID: profileID, guid: "webkit-mid")
		try client.cancel(w)
		try client.cancel(c)
		try client.open(w)
		try client.reveal(c)
		try client.setPaused(w, true)
		try client.moveToTrash(w)
		try client.removeFromList(c)
		#expect(try client.removeHistory([c, w]) == 2)
		try client.cancelAll()
		#expect(calls == [
			"webkit.cancel webkit-mid",
			"chromium.cancel c-old",
			"webkit.open webkit-mid",
			"chromium.reveal c-old",
			"webkit.setPaused webkit-mid true",
			"webkit.moveToTrash webkit-mid",
			"chromium.removeFromList c-old",
			"webkit.removeHistory [\"webkit-mid\"]",
			"chromium.removeHistory [\"c-old\"]",
			"webkit.cancelAll",
			"chromium.cancelAll",
		])
	}

	@Test
	internal func theCombinedEventsMergeBothSourcesLatestQueues() async throws {
		let (chromiumStream, chromium) = AsyncStream<DownloadQueue>.makeStream()
		let (webKitStream, webKit) = AsyncStream<DownloadQueue>.makeStream()
		let client = BrowserDownloadsClient.combining(
			.init(events: { chromiumStream }, snapshot: { .init(downloads: [record("c")]) }),
			.init(events: { webKitStream }, snapshot: { .init() }),
			ownsSecondary: WebKitDownloads.owns
		)
		var events = client.events().makeAsyncIterator()
		#expect(await events.next()?.downloads.map(\.id.guid) == ["c"])

		webKit.yield(.init(downloads: [record("webkit-1", startedAt: .init(timeIntervalSince1970: 5_000))]))
		#expect(await events.next()?.downloads.map(\.id.guid) == ["webkit-1", "c"])

		chromium.yield(.init())
		#expect(await events.next()?.downloads.map(\.id.guid) == ["webkit-1"])
	}

	// MARK: - Real downloads

	/// An ordinary page's page and the downloads that list its transfers, saving into `folder`.
	private func page(
		downloads: WebKitDownloads,
		folder: URL,
		asks: Bool = false
	) -> WebKitPage {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profileID,
			isPrivate: false,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		page.onDownload = { page, download in
			downloads.adopt(download, from: .init(tabID: page.tabID, profileID: page.profileID, isPrivate: page.isPrivate))
		}
		downloads.settings = { _, _ in .init(directory: folder, asksWhereToSave: asks, defaultDirectory: folder) }
		downloads.resumingWebView = { _, _ in page.webView }
		downloads.progressInterval = .milliseconds(10)
		return page
	}

	private func waitFor(
		_ downloads: WebKitDownloads,
		_ condition: (BrowserDownload) -> Bool
	) async throws -> BrowserDownload {
		for _ in 0 ..< 500 {
			if let record = downloads.ledger.snapshot.downloads.first(where: condition) { return record }
			try await Task.sleep(for: .milliseconds(20))
		}
		Issue.record("Timed out; the list is \(downloads.ledger.snapshot.downloads)")
		throw CancellationError()
	}

	@Test
	internal func aPagesDownloadIsListedAndSavedInTheProfilesFolder() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 200_000, chunks: 4)
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder)
		defer { page.close() }
		var events = downloads.client.events().makeAsyncIterator()
		#expect(await events.next()?.downloads.isEmpty == true)

		page.load(base.appending(path: "plain"))
		let done = try await waitFor(downloads) { $0.status == .complete }
		#expect(WebKitDownloads.owns(done.id))
		#expect(done.id.profileID == profileID)
		#expect(done.sourceTabID == page.tabID)
		#expect(done.filename == "fixture.bin")
		#expect(done.target == folder.appending(path: "fixture.bin"))
		#expect(done.receivedBytes == 200_000)
		#expect(done.totalBytes == 200_000)
		#expect(done.url == base.appending(path: "plain"))
		#expect(done.canOpen)
		#expect(try Data(contentsOf: folder.appending(path: "fixture.bin")) == LoopbackFileServer.payload(0 ..< 200_000))

		// A second download of the same file takes a free name.
		page.load(base.appending(path: "plain"))
		let second = try await waitFor(downloads) { $0.status == .complete && $0.id != done.id }
		#expect(second.filename == "fixture 2.bin")

		try downloads.client.removeFromList(done.id)
		#expect(!downloads.client.snapshot().downloads.contains { $0.id == done.id })
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "fixture.bin").path))
	}

	@Test
	internal func pauseKeepsWhatArrivedAndResumeAsksForTheRest() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let size = 2_000_000
		let server = try LoopbackFileServer(size: size, chunks: 100, delay: .milliseconds(40))
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder)
		defer { page.close() }

		page.load(base.appending(path: "file"))
		let running = try await waitFor(downloads) { $0.status == .inProgress && $0.receivedBytes > 100_000 }
		#expect(running.canPause)
		#expect(running.totalBytes == Int64(size))

		try downloads.client.setPaused(running.id, true)
		let paused = try await waitFor(downloads) { $0.id == running.id && $0.isPaused }
		#expect(paused.status == .inProgress)
		#expect(paused.canResume)
		#expect(!paused.canPause)
		#expect(downloads.client.activeCount() == 1)
		#expect(downloads.client.unresumableCount() == 1)

		try downloads.client.setPaused(running.id, false)
		let done = try await waitFor(downloads) { $0.id == running.id && $0.status == .complete }
		#expect(done.receivedBytes == Int64(size))
		#expect(try Data(contentsOf: folder.appending(path: "fixture.bin")) == LoopbackFileServer.payload(0 ..< size))
		#expect(server.requestedRanges.contains { $0 > 0 })
	}

	@Test
	internal func cancelStopsTheTransferAndRemovesThePartialFile() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 2_000_000, chunks: 100, delay: .milliseconds(40))
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder)
		defer { page.close() }

		// Without ranges, Pause isn't offered.
		page.load(base.appending(path: "plain"))
		let running = try await waitFor(downloads) { $0.status == .inProgress && $0.receivedBytes > 0 }
		#expect(!running.canPause)
		#expect(throws: BrowserDownloadsClient.Failure.notResumable) { try downloads.client.setPaused(running.id, true) }

		try downloads.client.cancel(running.id)
		#expect(downloads.client.snapshot().downloads.first?.status == .cancelled)
		#expect(downloads.client.activeCount() == 0)
		try await Task.sleep(for: .milliseconds(300))
		#expect(downloads.client.snapshot().downloads.first?.status == .cancelled)
		#expect(!FileManager.default.fileExists(atPath: folder.appending(path: "fixture.bin").path))
	}

	@Test
	internal func askingWhereToSaveUsesThePersonsChoiceAndNothingIsListedWhenTheyCancel() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 1_000)
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder, asks: true)
		defer { page.close() }
		var proposals: [URL] = []
		var answer: URL? = nil
		downloads.chooseDestination = { proposed, _ in
			proposals.append(proposed)
			return answer
		}

		page.load(base.appending(path: "plain"))
		for _ in 0 ..< 250 where proposals.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
		#expect(proposals == [folder.appending(path: "fixture.bin")])
		try await Task.sleep(for: .milliseconds(300))
		#expect(downloads.ledger.records.isEmpty)

		answer = folder.appending(path: "chosen.bin")
		page.load(base.appending(path: "plain"))
		let done = try await waitFor(downloads) { $0.status == .complete }
		#expect(done.filename == "chosen.bin")
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "chosen.bin").path))
	}

	@Test
	internal func replacingAFileThePersonChoseKeepsItUntilTheDownloadFinishes() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let existing = folder.appending(path: "existing.bin")
		try Data("old".utf8).write(to: existing)
		let server = try LoopbackFileServer(size: 5_000)
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder, asks: true)
		defer { page.close() }
		downloads.chooseDestination = { _, _ in existing }

		page.load(base.appending(path: "plain"))
		let done = try await waitFor(downloads) { $0.status == .complete }
		#expect(done.target == existing)
		#expect(done.filename == "existing.bin")
		#expect(try Data(contentsOf: existing) == LoopbackFileServer.payload(0 ..< 5_000))
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["existing.bin"])
	}

	@Test
	internal func aPrivateSessionThatEndsWhileTheDownloadWaitsListsNothing() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 5_000)
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profileID,
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		defer { page.close() }
		page.onDownload = { page, download in
			downloads.adopt(download, from: .init(tabID: page.tabID, profileID: page.profileID, isPrivate: true))
		}
		let (asked, asking) = AsyncStream<Void>.makeStream()
		let (answer, answering) = AsyncStream<Void>.makeStream()
		downloads.settings = { _, _ in .init(directory: folder, asksWhereToSave: true, defaultDirectory: folder) }
		downloads.chooseDestination = { proposed, _ in
			asking.yield()
			for await _ in answer { break }
			return proposed
		}

		page.load(base.appending(path: "plain"))
		for await _ in asked { break }
		downloads.endPrivateSession(profileID)
		answering.yield()
		try await Task.sleep(for: .milliseconds(500))
		#expect(downloads.ledger.records.isEmpty)
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
	}

	@Test
	internal func aDeletedProfilesRunningDownloadStops() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 2_000_000, chunks: 100, delay: .milliseconds(40))
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = page(downloads: downloads, folder: folder)
		defer { page.close() }

		page.load(base.appending(path: "file"))
		_ = try await waitFor(downloads) { $0.status == .inProgress && $0.receivedBytes > 0 }
		let other = Profile(id: .init(rawValue: UUID()), name: "Other")
		try await downloads.client.configure(.init(profiles: [other]))
		#expect(downloads.ledger.records.isEmpty)
		#expect(downloads.client.activeCount() == 0)
		try await Task.sleep(for: .milliseconds(300))
		#expect(downloads.ledger.records.isEmpty)
		#expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
	}

	@Test
	internal func aFinishedPrivateDownloadKeepsItsFileWhenTheSessionEnds() async throws {
		let folder = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: folder) }
		let server = try LoopbackFileServer(size: 5_000)
		defer { server.stop() }
		let base = try await server.start()

		let downloads = WebKitDownloads()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profileID,
			isPrivate: true,
			dataStore: .nonPersistent(),
			returnsToChromium: false,
			swipes: false
		)
		defer { page.close() }
		page.onDownload = { page, download in
			downloads.adopt(download, from: .init(tabID: page.tabID, profileID: page.profileID, isPrivate: true))
		}
		downloads.settings = { _, _ in .init(directory: folder, defaultDirectory: folder) }

		page.load(base.appending(path: "plain"))
		var done: BrowserDownload?
		for _ in 0 ..< 500 {
			done = downloads.ledger.snapshot.privateDownloads.first { $0.status == .complete }
			if done != nil { break }
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(done?.isPrivate == true)
		#expect(done?.spaceName == nil)
		#expect(downloads.client.snapshot().downloads.isEmpty)

		downloads.endPrivateSession(profileID)
		#expect(downloads.ledger.records.isEmpty)
		#expect(FileManager.default.fileExists(atPath: folder.appending(path: "fixture.bin").path))
	}
}
