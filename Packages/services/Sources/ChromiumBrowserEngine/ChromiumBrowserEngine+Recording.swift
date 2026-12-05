import BrowserCore
import ChromiumEngine
import Foundation
import PageRecorder

extension ChromiumBrowserEngine {
	/// Each deterministic frame's capture: the visible viewport at its scale, as a region capture.
	internal static let recordingFrameLimits = ChromiumWholePageLimits(
		maximumDimension: ChromiumWholePageLimits.largestDimension,
		maximumPixels: 67_108_864,
		maximumEncodedBytes: 67_108_864,
		timeoutMilliseconds: 10_000
	)

	/// Real time: the screencast's JPEG quality, out of 100.
	internal static let recordingJPEGQuality: Int = 85

	/// Starts recording an ordinary page (DEV-870). Real time takes Chromium's screencast; frame by
	/// frame runs the page on `PageRecordingClock` and captures its visible viewport for each frame.
	@MainActor
	internal func startRecording(_ source: PageRecordingSource) throws -> PageRecordingSession {
		guard
			let page = pages[source.tabID],
			!page.isPrivate,
			pageProfiles[source.tabID] == source.profileID
		else { throw PageRecordingFailure.notLoaded }

		let timing: ChromiumPageRecordingTiming = switch source.timing {
		case .realTime:
			.realTime(
				maximumWidth: source.maximumFrameWidth,
				maximumHeight: source.maximumFrameHeight,
				jpegQuality: Self.recordingJPEGQuality
			)
		case .deterministic:
			.deterministic(clockScript: PageRecordingClock.script, limits: Self.recordingFrameLimits)
		}

		let recording: (id: UInt64, events: AsyncStream<ChromiumPageRecordingEvent>)
		do throws(ChromiumPageRecordingFailure) {
			recording = try runtime.startPageRecording(
				page,
				options: .init(timing: timing, framesPerSecond: source.framesPerSecond)
			)
		} catch {
			throw Self.recordingFailure(error)
		}

		let (events, continuation) = AsyncStream<PageRecordingEvent>.makeStream(bufferingPolicy: .unbounded)
		let relay = Task {
			for await event in recording.events {
				switch event {
				case let .frame(frame):
					continuation.yield(.frame(.init(
						image: frame.image,
						width: frame.width,
						height: frame.height,
						timestamp: frame.timestamp,
						viewportWidth: frame.viewportWidth,
						viewportHeight: frame.viewportHeight
					)))

				case let .ended(reason):
					continuation.yield(.ended(Self.recordingEnd(reason)))
				}
			}
			continuation.finish()
		}
		continuation.onTermination = { _ in relay.cancel() }

		let id = recording.id
		return .init(
			events: events,
			requestFrame: { [runtime] in runtime.requestPageRecordingFrame(id) },
			stop: { [runtime] in runtime.stopPageRecording(id) }
		)
	}

	private static func recordingFailure(_ error: ChromiumPageRecordingFailure) -> PageRecordingFailure {
		switch error {
		case .unavailable: .unavailable
		case .notLoaded: .notLoaded
		case .invalidOptions: .invalidRequest
		case .busy: .busy
		case .devToolsOpen: .devToolsOpen
		}
	}

	private static func recordingEnd(_ end: ChromiumPageRecordingEnd) -> PageRecordingEnd {
		switch end {
		case .stopped: .stopped
		case .pageGone, .sessionClosed: .pageClosed
		case .navigated: .navigated
		case .devToolsOpen: .devToolsOpened
		case .clockFailed: .clockFailed
		case .captureFailed: .captureFailed
		}
	}
}
