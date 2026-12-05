import BrowserCore
import Foundation

/// Runs an engine's recording into a video: asks for each frame once the last one is written,
/// and stops at the video's duration, the call's wall-time limit, or when the recording isn't
/// allowed any more (DEV-870).
public enum PageRecordingDriver {
	public enum Outcome: Equatable, Sendable {
		/// The video reached its duration.
		case completed

		/// The video reached its size limit.
		case sizeLimit

		/// `isAllowed` said no: a grant revoked, a client stopped. Nothing should be kept.
		case revoked

		/// The engine ended it first.
		case ended(PageRecordingEnd)

		/// The wall-time limit passed first.
		case timedOut
	}

	/// How often the recording checks whether it may go on, and whether its time is up.
	public static let checkInterval: Duration = .milliseconds(100)

	/// `afterFirstFrame` runs once the first frame is written and before the next is asked for:
	/// a frame-by-frame recording of a page that isn't shown makes it visible there, so what the
	/// page does on becoming visible lands on the second frame.
	public static func record(
		_ session: PageRecordingSession,
		into recorder: PageVideoRecorder,
		wallLimit: Duration = PageRecording.maximumWallTime,
		isAllowed: @escaping @MainActor @Sendable () -> Bool,
		afterFirstFrame: @escaping @MainActor @Sendable () async -> Void = {}
	) async throws -> (video: PageVideo, outcome: Outcome) {
		let clock = ContinuousClock()
		let start = clock.now
		let settings = recorder.settings
		let verdict = Verdict()

		// Real time ends with the clock even when the page sends nothing; every recording ends at
		// the wall-time limit or when it may not go on.
		let watch = Task { @MainActor in
			while !Task.isCancelled {
				do { try await Task.sleep(for: checkInterval) } catch { return }
				let elapsed = clock.now - start
				let stop: Outcome? = if !isAllowed() {
					.revoked
				} else if settings.timing == .realTime, elapsed >= settings.duration {
					.completed
				} else if elapsed >= wallLimit {
					.timedOut
				} else {
					nil
				}
				if let stop {
					await verdict.set(stop)
					session.stop()
					return
				}
			}
		}

		do {
			await session.requestFrame()
			var isFirst = true
			for await event in session.events {
				try Task.checkCancellation()
				switch event {
				case let .frame(frame):
					let progress = try await recorder.append(frame)
					if isFirst {
						isFirst = false
						await afterFirstFrame()
					}
					switch progress {
					case .more:
						await session.requestFrame()
					case .complete:
						await verdict.set(.completed)
						await session.stop()
					case .sizeLimit:
						await verdict.set(.sizeLimit)
						await session.stop()
					}

				case let .ended(reason):
					if reason != .stopped { await verdict.set(.ended(reason)) }
				}
			}
			watch.cancel()
			try Task.checkCancellation()
		} catch {
			watch.cancel()
			await session.stop()
			await recorder.cancel()
			throw error
		}

		let outcome = await verdict.value ?? .ended(.stopped)
		if outcome == .revoked {
			await recorder.cancel()
			throw AutomationFailure.denied
		}
		let elapsed = clock.now - start
		do {
			let video = try await recorder.finish(elapsed: settings.timing == .realTime ? min(elapsed, settings.duration) : nil)
			return (video, outcome)
		} catch {
			await recorder.cancel()
			throw error
		}
	}

	/// The first reason the recording stopped.
	private actor Verdict {
		var value: Outcome?

		func set(_ outcome: Outcome) {
			if value == nil { value = outcome }
		}
	}
}
