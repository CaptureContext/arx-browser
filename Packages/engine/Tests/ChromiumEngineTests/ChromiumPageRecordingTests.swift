import AppKit
import ChromiumBridge
import CustomDump
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-870: page recordings are optional exports outside the ABI table.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct ChromiumPageRecordingTests {
	private static let realTime = ChromiumPageRecordingOptions(
		timing: .realTime(maximumWidth: 1280, maximumHeight: 800, jpegQuality: 80),
		framesPerSecond: 30
	)

	@Test
	internal func olderEnginesDoNotOfferThem() throws {
		let fixture = RecordingFixture(exports: false)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(!fixture.runtime.supportsPageRecording)
		#expect(throws: ChromiumPageRecordingFailure.unavailable) {
			try fixture.runtime.startPageRecording(page, options: Self.realTime)
		}
	}

	@Test
	internal func deterministicOptionsCarryTheClockAndLimits() throws {
		let fixture = RecordingFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let options = ChromiumPageRecordingOptions(
			timing: .deterministic(clockScript: "true", limits: .init(timeoutMilliseconds: 5_000)),
			framesPerSecond: 60
		)
		let recording = try fixture.runtime.startPageRecording(page, options: options)
		let started = try #require(RecordingFixture.started.last)
		#expect(started.request == recording.id)
		#expect(started.timing == ARX_PAGE_RECORDING_DETERMINISTIC)
		#expect(started.framesPerSecond == 60)
		#expect(started.clockScript == "true")
		#expect(started.timeout == 5_000)
		#expect(fixture.runtime.requestPageRecordingFrame(recording.id))
		#expect(RecordingFixture.requested == [recording.id])
	}

	@Test
	internal func framesAndTheEndReachTheStream() async throws {
		let fixture = RecordingFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let recording = try fixture.runtime.startPageRecording(page, options: Self.realTime)
		fixture.deliver(recording.id, index: 0, milliseconds: 0)
		fixture.deliver(recording.id, index: 1, milliseconds: 40.5)
		fixture.runtime.stopPageRecording(recording.id)
		#expect(RecordingFixture.stopped == [recording.id])
		fixture.runtime.endPageRecording(recording.id, reason: .init(native: ARX_PAGE_RECORDING_ENDED_STOPPED))

		var events: [ChromiumPageRecordingEvent] = []
		for await event in recording.events { events.append(event) }
		#expect(events.count == 3)
		guard case let .frame(first) = events[0], case let .frame(second) = events[1] else {
			Issue.record("Expected two frames, got \(events)")
			return
		}
		expectNoDifference(first.image, Data([1, 2, 3]))
		#expect(!first.isPNG && first.width == 6 && first.height == 4)
		#expect(first.viewportWidth == 3 && first.viewportHeight == 2)
		#expect(second.index == 1 && second.timestamp == .microseconds(40_500))
		#expect(events[2] == .ended(.stopped))

		// Ended: nothing more reaches the engine.
		#expect(!fixture.runtime.requestPageRecordingFrame(recording.id))
	}

	@Test(arguments: [
		(ARX_PAGE_RECORDING_UNKNOWN_PAGE, ChromiumPageRecordingFailure.notLoaded),
		(ARX_PAGE_RECORDING_INVALID, .invalidOptions),
		(ARX_PAGE_RECORDING_BUSY, .busy),
		(ARX_PAGE_RECORDING_DEVTOOLS, .devToolsOpen),
		(ARX_PAGE_RECORDING_FAILED, .unavailable),
	])
	internal func theEnginesRefusalsComeThrough(
		_ status: ArxPageRecordingStartStatus,
		_ failure: ChromiumPageRecordingFailure
	) throws {
		let fixture = RecordingFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		RecordingFixture.status = status

		#expect(throws: failure) {
			try fixture.runtime.startPageRecording(page, options: Self.realTime)
		}
		#expect(fixture.runtime.pageRecordings.isEmpty)
	}

	@Test
	internal func framesPerSecondOutOfRangeNeverReachTheEngine() throws {
		let fixture = RecordingFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		for fps in [0, 61, -1] {
			#expect(throws: ChromiumPageRecordingFailure.invalidOptions) {
				try fixture.runtime.startPageRecording(
					page,
					options: .init(timing: Self.realTime.timing, framesPerSecond: fps)
				)
			}
		}
		#expect(RecordingFixture.started.isEmpty)
	}

	@Test
	internal func stoppingTheEngineEndsEveryRecording() async throws {
		let fixture = RecordingFixture(exports: true)
		let page = try fixture.runtime.makePage()

		let recording = try fixture.runtime.startPageRecording(page, options: Self.realTime)
		fixture.runtime.finish()

		var events: [ChromiumPageRecordingEvent] = []
		for await event in recording.events { events.append(event) }
		#expect(events == [.ended(.pageGone)])
	}
}

@MainActor
private struct RecordingFixture {
	fileprivate struct Started {
		var request: UInt64
		var timing: ArxPageRecordingTiming
		var framesPerSecond: UInt32
		var clockScript: String?
		var timeout: UInt32
	}

	fileprivate static let view: NSView = .init()
	fileprivate static var status: ArxPageRecordingStartStatus = ARX_PAGE_RECORDING_OK
	fileprivate static var started: [Started] = []
	fileprivate static var requested: [UInt64] = []
	fileprivate static var stopped: [UInt64] = []
	fileprivate let runtime: ChromiumRuntime

	fileprivate init(exports: Bool) {
		Self.status = ARX_PAGE_RECORDING_OK
		Self.started = []
		Self.requested = []
		Self.stopped = []
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { RecordingFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		if exports {
			runtime.optionalExports.pageRecording = .init(
				start: { _, request, options, _, _, _ in
					MainActor.assumeIsolated {
						guard RecordingFixture.status == ARX_PAGE_RECORDING_OK
						else { return RecordingFixture.status }
						guard let options = options?.pointee else { return ARX_PAGE_RECORDING_INVALID }

						RecordingFixture.started.append(.init(
							request: request,
							timing: options.timing,
							framesPerSecond: options.frames_per_second,
							clockScript: options.clock_script.map { String(cString: $0) },
							timeout: options.limits.timeout_ms
						))
						return ARX_PAGE_RECORDING_OK
					}
				},
				requestFrame: { request in
					MainActor.assumeIsolated {
						RecordingFixture.requested.append(request)
						return true
					}
				},
				stop: { request in
					MainActor.assumeIsolated { RecordingFixture.stopped.append(request) }
				}
			)
		}
		runtime.didBecomeReady()
	}

	/// A 6 × 4 pixel JPEG of a 3 × 2 point viewport.
	fileprivate func deliver(_ request: UInt64, index: UInt64, milliseconds: Double) {
		[UInt8(1), 2, 3].withUnsafeBufferPointer { bytes in
			runtime.receivePageRecordingFrame(request, frame: .init(
				image: bytes.baseAddress,
				image_size: bytes.count,
				png: false,
				width: 6,
				height: 4,
				timestamp_ms: milliseconds,
				viewport_width: 3,
				viewport_height: 2,
				index: index
			))
		}
	}
}
