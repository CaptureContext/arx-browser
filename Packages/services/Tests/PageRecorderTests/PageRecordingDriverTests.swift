import BrowserCore
import Foundation
import Synchronization
import Testing

@testable import PageRecorder

@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct PageRecordingDriverTests {
	@Test
	internal func frameByFrameAsksForEachFrameAndStopsAtTheEnd() async throws {
		let engine = FakeEngine()
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 60,
			duration: .milliseconds(200)
		))

		let (video, outcome) = try await PageRecordingDriver.record(engine.session, into: recorder) { true }
		#expect(outcome == .completed)
		#expect(video.frameCount == 12)
		#expect(video.distinctFrameCount == 12)

		// One request per frame, and one stop once the video was whole.
		#expect(engine.requests == 12)
		#expect(engine.stops == 1)
	}

	@Test
	internal func theFirstFrameHookRunsOnceBeforeTheSecondRequest() async throws {
		let engine = FakeEngine()
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 60,
			duration: .milliseconds(100)
		))

		var requestsAtHook: [Int] = []
		_ = try await PageRecordingDriver.record(engine.session, into: recorder, isAllowed: { true }) {
			requestsAtHook.append(engine.requests)
		}
		#expect(requestsAtHook == [1])
	}

	@Test
	internal func anEngineThatEndsEarlyKeepsWhatCame() async throws {
		let engine = FakeEngine(endAfter: 5, reason: .pageClosed)
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 60,
			duration: .seconds(1)
		))

		let (video, outcome) = try await PageRecordingDriver.record(engine.session, into: recorder) { true }
		#expect(outcome == .ended(.pageClosed))
		#expect(video.frameCount == 5)
	}

	@Test
	internal func aRevokedGrantKeepsNoFile() async throws {
		let engine = FakeEngine(stall: true)
		let url = temporaryVideo()
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .realTime,
			framesPerSecond: 30,
			duration: .seconds(30)
		))
		let allowed = Mutex(true)
		Task {
			try await Task.sleep(for: .milliseconds(300))
			allowed.withLock { $0 = false }
		}

		await #expect(throws: AutomationFailure.denied) {
			try await PageRecordingDriver.record(engine.session, into: recorder) { allowed.withLock { $0 } }
		}
		#expect(!FileManager.default.fileExists(atPath: url.path))
	}

	@Test
	internal func realTimeEndsOnTheClockWhenThePageSendsNothingMore() async throws {
		let engine = FakeEngine(stall: true)
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .realTime,
			framesPerSecond: 30,
			duration: .milliseconds(500)
		))

		let (video, outcome) = try await PageRecordingDriver.record(engine.session, into: recorder) { true }
		#expect(outcome == .completed)
		#expect(video.frameCount == 15)
		#expect(video.distinctFrameCount == 1)
	}
}

/// An engine session that sends a frame for each request, with a wider bar each time.
@MainActor
private final class FakeEngine {
	private(set) var requests = 0
	private(set) var stops = 0
	private let endAfter: Int?
	private let reason: PageRecordingEnd
	private let stall: Bool
	private let continuation: AsyncStream<PageRecordingEvent>.Continuation
	private let events: AsyncStream<PageRecordingEvent>

	init(
		endAfter: Int? = nil,
		reason: PageRecordingEnd = .stopped,
		stall: Bool = false
	) {
		self.endAfter = endAfter
		self.reason = reason
		self.stall = stall
		(events, continuation) = AsyncStream.makeStream()
	}

	var session: PageRecordingSession {
		.init(
			events: events,
			requestFrame: { [self] in request() },
			stop: { [self] in stop() }
		)
	}

	private func request() {
		// A stalled page sends its first frame, then nothing.
		if stall, requests > 0 { return }
		if let endAfter, requests >= endAfter {
			continuation.yield(.ended(reason))
			continuation.finish()
			return
		}
		continuation.yield(.frame(frame(bar: requests * 5, at: .milliseconds(requests * 16))))
		requests += 1
	}

	private func stop() {
		stops += 1
		continuation.yield(.ended(.stopped))
		continuation.finish()
	}
}
