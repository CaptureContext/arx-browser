#if DEBUG
import BrowserCore
import BrowserDownloadsClient
import BrowserEngineClient
import CryptoKit
import Foundation
import MainFeature
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-download` phase (DEV-1357), run only when the runner sets
/// `ARX_WEBKIT_DOWNLOAD_SMOKE`: a WebKit page's downloads in Arx's Downloads list.
///
/// The phase lists `localhost` for WebKit and opens the fixture's `webkit-download.html` there, so
/// the tab moves to WebKit. From that page, by script, it downloads the download smoke's fixture
/// endpoints:
///
/// 1. `/downloads/complete` finishes in the profile's download folder with the fixture's bytes, and
///    the Downloads list (the app's queue) shows it as a WebKit transfer from this tab.
/// 2. `/downloads/resumable` pauses once it's running, then resumes and finishes with every byte.
/// 3. `/downloads/slow` is cancelled and ends cancelled.
///
/// Every transfer then leaves the list, and the tab returns to Chromium on the fixture's index, so
/// the download smoke after it sees only its own.
@MainActor
internal enum WebKitDownloadSmoke {
	internal static let page: String = "webkit-download.html"
	internal static let listedHost: String = "localhost"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		downloads: BrowserDownloadsClient,
		baseURL: URL,
		environment: [String: String]
	) async throws {
		guard
			let tab = store.main.viewer.item.tab,
			let directory = environment["ARX_DOWNLOAD_SMOKE_DIRECTORY"],
			let digest = environment["ARX_DOWNLOAD_SMOKE_SHA256"],
			let bytes = environment["ARX_DOWNLOAD_SMOKE_BYTES"].flatMap(Int64.init),
			let slowBytes = environment["ARX_DOWNLOAD_SMOKE_SLOW_BYTES"].flatMap(Int64.init)
		else { throw Failure("The fixture's download folder, digest or sizes are missing") }

		let listed = try address(page, on: listedHost, baseURL: baseURL)
		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(listed)
		}

		try await engine.command(tab.id, .navigate(listed))
		try await wait("The listed page did not open in WebKit") {
			pageEngines.engine(tab.id) == .webKit
			&& engine.snapshot(tab.id).map { !$0.navigation.isLoading && $0.navigation.url?.host() == listedHost } == true
		}
		guard let webView = pages.page(tab.id)?.webView
		else { throw Failure("The tab has no WebKit page") }
		print("ARX_WEBKIT_DOWNLOAD_SMOKE in WebKit")

		func download(_ path: String) async throws {
			_ = try await webView.evaluateJavaScript("location.assign('\(path)'); true")
		}

		func transfer(
			_ path: String,
			_ message: String,
			_ condition: @escaping (BrowserDownload) -> Bool
		) async throws -> BrowserDownload {
			var found: BrowserDownload?
			try await wait(message + ": \(describe(downloads.snapshot()))") {
				found = downloads.snapshot().downloads.first { record in
					WebKitDownloads.owns(record.id) && record.url?.path() == path && condition(record)
				}
				return found != nil
			}
			return found!
		}

		// 1. A finished download, in the profile's folder and the app's list.
		try await download("/downloads/complete?smoke=webkit")
		let complete = try await transfer("/downloads/complete", "The WebKit download did not finish") {
			$0.status == .complete
		}
		guard
			let target = complete.target,
			target.deletingLastPathComponent().standardizedFileURL.path == URL(filePath: directory).standardizedFileURL.path,
			complete.receivedBytes == bytes,
			complete.sourceTabID == tab.id,
			!complete.isPrivate,
			let data = try? Data(contentsOf: target),
			SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
		else { throw Failure("The finished WebKit download is wrong: \(complete)") }
		try await wait("The Downloads list does not show the WebKit download") {
			store.downloads.queue.downloads.contains { $0.id == complete.id && $0.status == .complete }
		}
		print("ARX_WEBKIT_DOWNLOAD_SMOKE listed")

		// 2. Pause and resume.
		try await download("/downloads/resumable")
		let running = try await transfer("/downloads/resumable", "The resumable WebKit download did not start") {
			$0.status == .inProgress && $0.receivedBytes > 0 && $0.canPause
		}
		try downloads.setPaused(running.id, true)
		_ = try await transfer("/downloads/resumable", "The WebKit download did not pause") {
			$0.id == running.id && $0.isPaused && $0.canResume
		}
		print("ARX_WEBKIT_DOWNLOAD_SMOKE paused")
		try downloads.setPaused(running.id, false)
		let resumed = try await transfer("/downloads/resumable", "The resumed WebKit download did not finish") {
			$0.id == running.id && $0.status == .complete
		}
		guard resumed.receivedBytes == slowBytes
		else { throw Failure("The resumed WebKit download has \(resumed.receivedBytes) of \(slowBytes) bytes") }
		print("ARX_WEBKIT_DOWNLOAD_SMOKE resumed")

		// 3. Cancel.
		try await download("/downloads/slow")
		let slow = try await transfer("/downloads/slow", "The slow WebKit download did not start") {
			$0.status == .inProgress && $0.receivedBytes > 0
		}
		try downloads.cancel(slow.id)
		_ = try await transfer("/downloads/slow", "The WebKit download did not cancel") {
			$0.id == slow.id && $0.status == .cancelled
		}
		try await wait("A WebKit download is still running") { downloads.activeCount() == 0 }
		print("ARX_WEBKIT_DOWNLOAD_SMOKE cancelled")

		for record in downloads.snapshot().downloads where WebKitDownloads.owns(record.id) {
			try downloads.removeFromList(record.id)
		}
		guard !downloads.snapshot().downloads.contains(where: { WebKitDownloads.owns($0.id) })
		else { throw Failure("WebKit downloads stayed in the list") }

		// Back in Chromium, so later phases see their own engine.
		store.settings.$webKitPages.withLock { $0 = saved }
		try await engine.command(tab.id, .navigate(baseURL))
		try await wait("The tab did not return to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_DOWNLOAD_SMOKE_SUCCESS")
		fflush(stdout)
	}

	private static func describe(_ queue: DownloadQueue) -> String {
		queue.downloads
			.map { "\($0.id.guid) \($0.url?.path() ?? "?") \($0.status) \($0.receivedBytes)/\($0.totalBytes) paused=\($0.isPaused)" }
			.joined(separator: "; ")
	}

	/// The fixture's `file` on `host`, at the base URL's port.
	private static func address(
		_ file: String,
		on host: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: file)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure("The fixture's address is invalid") }

		parts.host = host
		parts.fragment = nil
		parts.query = nil
		guard let url = parts.url else { throw Failure("The fixture's address is invalid") }
		return url
	}

	private static func wait(
		_ message: @autoclosure () -> String,
		_ condition: () -> Bool
	) async throws {
		for _ in 0 ..< 300 {
			if condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		throw Failure(message())
	}

	internal struct Failure: Error, CustomStringConvertible {
		internal var description: String

		internal init(_ description: String) {
			self.description = description
		}
	}
}
#endif
