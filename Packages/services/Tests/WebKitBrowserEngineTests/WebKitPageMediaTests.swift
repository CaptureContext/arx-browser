import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page reports what it plays to Arx, and takes play, pause and seek from it (DEV-1366),
/// so the sidebar's player and the Media list show it as a Chromium page's media session.
@Suite(.serialized)
@MainActor
internal struct WebKitPageMediaTests {
	/// Four seconds of silence, 8 kHz mono, as a WAV file.
	private static let clip: Data = {
		let samples = 8_000 * 4
		var data = Data()
		func append(_ value: UInt32, _ bytes: Int) {
			for index in 0 ..< bytes { data.append(UInt8((value >> (8 * UInt32(index))) & 0xFF)) }
		}
		data.append(contentsOf: Array("RIFF".utf8))
		append(UInt32(36 + samples), 4)
		data.append(contentsOf: Array("WAVEfmt ".utf8))
		append(16, 4)
		append(1, 2)
		append(1, 2)
		append(8_000, 4)
		append(8_000, 4)
		append(1, 2)
		append(8, 2)
		data.append(contentsOf: Array("data".utf8))
		append(UInt32(samples), 4)
		data.append(Data(repeating: 128, count: samples))
		return data
	}()

	private static let html: String = """
	<title>Clip page</title>
	<audio id="clip" src="/clip.wav" preload="auto" muted></audio>
	<script>
	navigator.mediaSession.metadata = new MediaMetadata({ title: 'Quiet track', artist: 'Nobody' });
	</script>
	"""

	/// A page on a loopback server with the clip beside it, as a site serves its media.
	private func loadedPage() async throws -> (WebKitPage, LoopbackPageServer) {
		let server = try LoopbackPageServer(
			pages: ["/": Self.html],
			files: ["/clip.wav": .init(type: "audio/wav", data: Self.clip)]
		)
		let base = try await server.start()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		page.load(base.appending(path: "/"))

		// The title reaches the page's navigation a moment after loading ends, and a media report
		// without a title of its own takes the page's: a test that runs first, on a cold WebKit,
		// read it too early (29 Nov 2026).
		for _ in 0 ..< 300
		where page.webView.isLoading || page.webView.url == nil || (page.navigation.title ?? "").isEmpty {
			try await Task.sleep(for: .milliseconds(20))
		}
		return (page, server)
	}

	private func wait(
		_ seconds: Double = 5,
		until condition: () -> Bool
	) async throws {
		for _ in 0 ..< Int(seconds * 50) where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	@Test
	internal func aPageThatPlaysNothingReportsNothing() async throws {
		let (page, server) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		try await Task.sleep(for: .milliseconds(400))
		#expect(page.media == nil)
		#expect(!page.control(.play))
	}

	@Test
	internal func itReportsPlayingAndTakesPauseAndSeek() async throws {
		let (page, server) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}
		var reports: [WebKitPageMedia?] = []
		page.onMedia = { reports.append($0) }

		// Playing it from the page's own script, as its player's button would.
		_ = try await page.webView.callAsyncJavaScript(
			"document.getElementById('clip').play().catch(() => {}); return true;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		// A test process loads no media, so the clip has no length here; the app smoke plays one.
		try await wait { page.media?.isPlaying == true }
		let playing = try #require(page.media)
		#expect(playing.title == "Quiet track")
		#expect(playing.artist == "Nobody")
		#expect(!playing.hasVideo)
		#expect(playing.actions == [.pause])
		#expect(reports.last == playing)

		#expect(page.control(.pause))
		try await wait { page.media?.isPlaying == false }
		#expect(page.media?.track == playing.track)
		#expect(page.media?.actions == [.play])

		#expect(page.control(.seek(2)))
		try await wait { (page.mediaPosition?.position ?? 0) >= 1.9 }

		#expect(page.control(.play))
		try await wait { page.media?.isPlaying == true }

		// An agent's mute (DEV-1375) mutes the page's media and its report says so.
		#expect(page.control(.setMuted(true)))
		try await wait { page.mediaPosition?.isMuted == true }
		#expect(page.control(.setMuted(false)))
		try await wait { page.mediaPosition?.isMuted == false }
	}

	@Test
	internal func aNewDocumentDropsTheMedia() async throws {
		let (page, server) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}
		_ = try await page.webView.callAsyncJavaScript(
			"document.getElementById('clip').play().catch(() => {}); return true;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		try await wait { page.media != nil }
		let first = try #require(page.media)
		#expect(first.track >> 24 == page.mediaDocument)

		page.load(try #require(URL(string: "data:text/html,<title>Next</title>")))
		_ = server
		try await wait { page.media == nil }
		#expect(page.mediaDocument > first.track >> 24)
	}

	@Test
	internal func thePositionRunsOnWhilePlaying() {
		let start = ContinuousClock.now
		let position = WebKitPageMediaPosition(position: 10, duration: 12, playbackRate: 2, isMuted: false, reportedAt: start)

		#expect(position.position(at: start.advanced(by: .milliseconds(500)), isPlaying: true) == 11)
		#expect(position.position(at: start.advanced(by: .seconds(5)), isPlaying: true) == 12)
		#expect(position.position(at: start.advanced(by: .seconds(5)), isPlaying: false) == 10)
	}

	@Test
	internal func pictureInPictureComesOnlyWithAVideoThatTakesIt() {
		var media = WebKitPageMedia(track: 1, title: "Film", isPlaying: true, hasVideo: true, isSeekable: true)
		#expect(media.actions == [.pause, .seek, .enterPictureInPicture])

		media.isInPictureInPicture = true
		#expect(media.actions == [.pause, .seek, .exitPictureInPicture])

		media.allowsPictureInPicture = false
		#expect(media.actions == [.pause, .seek])

		media.hasVideo = false
		media.allowsPictureInPicture = true
		#expect(media.actions == [.pause, .seek])
	}

	/// A report from the script, as WebKit sends it for a loaded video.
	@Test
	internal func aReportWithALengthCanBeSoughtAndHasAPosition() async throws {
		let (page, server) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		page.receiveMedia([
			"active": true, "element": 4, "playing": true, "video": true, "pip": false, "pipAllowed": true,
			"seekable": true, "title": "", "artist": "", "position": 12.5, "duration": 60, "rate": 1, "muted": false,
		] as [String: Any])
		let media = try #require(page.media)
		#expect(media.title == "Clip page", "Without a Media Session title it's the page's")
		#expect(media.hasVideo)
		#expect(media.actions == [.pause, .seek, .enterPictureInPicture])
		#expect(media.track & 0xFF_FFFF == 4)
		#expect(page.mediaPosition?.position == 12.5)
		#expect(page.mediaPosition?.duration == 60)

		page.receiveMedia(["active": false] as [String: Any])
		#expect(page.media == nil)
		#expect(page.mediaPosition == nil)
	}
}
