import ChromiumBridge
import Darwin
import Foundation

/// `ArxEngineStartPageRecording`, `ArxEngineRequestPageRecordingFrame` and
/// `ArxEngineStopPageRecording` (DEV-870): a page's frames for a video, one at a time as the app
/// asks for them. Outside the ABI table: engines built before it lack them, and
/// `supportsPageRecording` is false there.
internal struct ChromiumPageRecordingFunctions {
	internal var start: ArxEngineStartPageRecordingFunction
	internal var requestFrame: ArxEngineRequestPageRecordingFrameFunction
	internal var stop: ArxEngineStopPageRecordingFunction

	internal init(
		start: ArxEngineStartPageRecordingFunction,
		requestFrame: ArxEngineRequestPageRecordingFrameFunction,
		stop: ArxEngineStopPageRecordingFunction
	) {
		self.start = start
		self.requestFrame = requestFrame
		self.stop = stop
	}

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let start = dlsym(handle, "ArxEngineStartPageRecording"),
			let requestFrame = dlsym(handle, "ArxEngineRequestPageRecordingFrame"),
			let stop = dlsym(handle, "ArxEngineStopPageRecording")
		else { return nil }

		return .init(
			start: unsafeBitCast(start, to: ArxEngineStartPageRecordingFunction.self),
			requestFrame: unsafeBitCast(requestFrame, to: ArxEngineRequestPageRecordingFrameFunction.self),
			stop: unsafeBitCast(stop, to: ArxEngineStopPageRecordingFunction.self)
		)
	}
}

/// How a recording's frames follow time (DEV-870).
public enum ChromiumPageRecordingTiming: Equatable, Sendable {
	/// What the page draws, as it draws it, stamped with wall-clock time.
	case realTime(maximumWidth: Int, maximumHeight: Int, jpegQuality: Int)

	/// One frame per request, the page's clock moved a frame's time before each one after the
	/// first. `clockScript` defines `globalThis[Symbol.for("arx.recordingClock")]` in the page's
	/// main world, with `step(ms)` and `restore()`.
	case deterministic(clockScript: String, limits: ChromiumWholePageLimits)
}

public struct ChromiumPageRecordingOptions: Equatable, Sendable {
	public var timing: ChromiumPageRecordingTiming
	public var framesPerSecond: Int

	public init(
		timing: ChromiumPageRecordingTiming,
		framesPerSecond: Int
	) {
		self.timing = timing
		self.framesPerSecond = framesPerSecond
	}
}

/// One frame of a recording: an image of the page's visible viewport.
public struct ChromiumRecordedFrame: Equatable, Sendable {
	public var image: Data

	/// PNG, or JPEG.
	public var isPNG: Bool
	public var width: Int
	public var height: Int

	/// Wall-clock time since the recording started, or the page's clock since the first frame.
	public var timestamp: Duration

	/// The points of the visible viewport the image shows.
	public var viewportWidth: Double
	public var viewportHeight: Double
	public var index: Int

	public init(
		image: Data,
		isPNG: Bool,
		width: Int,
		height: Int,
		timestamp: Duration,
		viewportWidth: Double,
		viewportHeight: Double,
		index: Int
	) {
		self.image = image
		self.isPNG = isPNG
		self.width = width
		self.height = height
		self.timestamp = timestamp
		self.viewportWidth = viewportWidth
		self.viewportHeight = viewportHeight
		self.index = index
	}

	/// Nil for a frame the engine described wrongly.
	internal init?(native: ArxPageRecordingFrame) {
		guard
			let bytes = native.image,
			native.image_size > 0,
			native.width > 0,
			native.height > 0,
			native.timestamp_ms.isFinite,
			native.viewport_width.isFinite,
			native.viewport_height.isFinite,
			native.viewport_width > 0,
			native.viewport_height > 0
		else { return nil }

		self.init(
			image: Data(bytes: bytes, count: native.image_size),
			isPNG: native.png,
			width: Int(native.width),
			height: Int(native.height),
			timestamp: .microseconds(Int64((max(0, native.timestamp_ms) * 1000).rounded())),
			viewportWidth: native.viewport_width,
			viewportHeight: native.viewport_height,
			index: Int(native.index)
		)
	}
}

/// Why a recording ended.
public enum ChromiumPageRecordingEnd: Equatable, Sendable {
	case stopped
	case pageGone
	case navigated
	case devToolsOpen
	case clockFailed
	case captureFailed
	case sessionClosed

	internal init(native: ArxPageRecordingEnd) {
		self = switch native {
		case ARX_PAGE_RECORDING_ENDED_STOPPED: .stopped
		case ARX_PAGE_RECORDING_ENDED_PAGE_GONE: .pageGone
		case ARX_PAGE_RECORDING_ENDED_NAVIGATED: .navigated
		case ARX_PAGE_RECORDING_ENDED_DEVTOOLS: .devToolsOpen
		case ARX_PAGE_RECORDING_ENDED_CLOCK_FAILED: .clockFailed
		case ARX_PAGE_RECORDING_ENDED_SESSION_CLOSED: .sessionClosed
		default: .captureFailed
		}
	}
}

public enum ChromiumPageRecordingEvent: Equatable, Sendable {
	case frame(ChromiumRecordedFrame)

	/// The last event.
	case ended(ChromiumPageRecordingEnd)
}

public enum ChromiumPageRecordingFailure: Error, Equatable, Sendable {
	/// The engine isn't running, or was built before DEV-870.
	case unavailable

	/// The page isn't an Arx page any more, or its renderer crashed.
	case notLoaded

	/// Out of range: frames per second, a frame's size or quality, the clock script or limits.
	case invalidOptions

	/// The page is already recording, or the engine records as many pages as it allows.
	case busy

	/// DevTools is open on the page, whose screenshots would reset its device toolbar.
	case devToolsOpen

	internal init(status: ArxPageRecordingStartStatus) {
		self = switch status {
		case ARX_PAGE_RECORDING_UNKNOWN_PAGE: .notLoaded
		case ARX_PAGE_RECORDING_INVALID: .invalidOptions
		case ARX_PAGE_RECORDING_BUSY: .busy
		case ARX_PAGE_RECORDING_DEVTOOLS: .devToolsOpen
		default: .unavailable
		}
	}
}

/// A recording in flight: its page and where its events go.
internal struct PageRecordingSink {
	internal var page: UInt64
	internal var continuation: AsyncStream<ChromiumPageRecordingEvent>.Continuation
}

extension ChromiumRuntime {
	/// Whether pages can be recorded (DEV-870).
	public var supportsPageRecording: Bool {
		state == .running && optionalExports.pageRecording != nil
	}

	/// Starts recording a page. The page draws only while something keeps it drawing: shown, or
	/// with a virtual viewport. Ask for each frame with `requestPageRecordingFrame(_:)`, once the
	/// last one is handled; the stream ends after `.ended`.
	public func startPageRecording(
		_ page: ChromiumPage,
		options: ChromiumPageRecordingOptions
	) throws(ChromiumPageRecordingFailure) -> (id: UInt64, events: AsyncStream<ChromiumPageRecordingEvent>) {
		guard
			state == .running,
			let functions = optionalExports.pageRecording
		else { throw .unavailable }
		guard pages[page.id] === page
		else { throw .notLoaded }
		guard
			let framesPerSecond = UInt32(exactly: options.framesPerSecond),
			(1...60).contains(framesPerSecond)
		else { throw .invalidOptions }

		let request = nextRequest
		nextRequest += 1
		let (events, continuation) = AsyncStream<ChromiumPageRecordingEvent>.makeStream(
			bufferingPolicy: .unbounded
		)
		pageRecordings[request] = .init(page: page.id, continuation: continuation)
		let context = Unmanaged.passUnretained(self).toOpaque()

		let frame: ArxPageRecordingFrameCallback = { context, request, frame in
			guard let context, let frame else { return }

			MainActor.assumeIsolated {
				Unmanaged<ChromiumRuntime>.fromOpaque(context)
					.takeUnretainedValue()
					.receivePageRecordingFrame(request, frame: frame.pointee)
			}
		}
		let ended: ArxPageRecordingEndCallback = { context, request, reason in
			guard let context else { return }

			MainActor.assumeIsolated {
				Unmanaged<ChromiumRuntime>.fromOpaque(context)
					.takeUnretainedValue()
					.endPageRecording(request, reason: .init(native: reason))
			}
		}

		let status: ArxPageRecordingStartStatus
		do {
			status = try withNativeOptions(options, framesPerSecond: framesPerSecond) { native in
				functions.start(page.id, request, native, frame, ended, context)
			}
		} catch {
			pageRecordings[request] = nil
			continuation.finish()
			throw .invalidOptions
		}
		guard status == ARX_PAGE_RECORDING_OK else {
			pageRecordings[request] = nil
			continuation.finish()
			throw ChromiumPageRecordingFailure(status: status)
		}
		return (request, events)
	}

	/// The app is done with the last frame and wants the next. False once the recording ended, or
	/// while a deterministic frame asked for is still coming.
	@discardableResult
	public func requestPageRecordingFrame(_ id: UInt64) -> Bool {
		guard
			state == .running,
			pageRecordings[id] != nil,
			let functions = optionalExports.pageRecording
		else { return false }

		return functions.requestFrame(id)
	}

	/// Ends a recording; its stream gets `.ended(.stopped)` once the engine has let go.
	public func stopPageRecording(_ id: UInt64) {
		guard pageRecordings[id] != nil else { return }
		guard state == .running, let functions = optionalExports.pageRecording else {
			endPageRecording(id, reason: .stopped)
			return
		}
		functions.stop(id)
	}

	internal func receivePageRecordingFrame(
		_ request: UInt64,
		frame: ArxPageRecordingFrame
	) {
		guard let sink = pageRecordings[request] else { return }
		guard let frame = ChromiumRecordedFrame(native: frame) else {
			stopPageRecording(request)
			return
		}
		sink.continuation.yield(.frame(frame))
	}

	internal func endPageRecording(
		_ request: UInt64,
		reason: ChromiumPageRecordingEnd
	) {
		guard let sink = pageRecordings.removeValue(forKey: request) else { return }
		sink.continuation.yield(.ended(reason))
		sink.continuation.finish()
	}

	/// The engine stopped: every recording ended with its page.
	internal func endAllPageRecordings() {
		for request in Array(pageRecordings.keys) {
			endPageRecording(request, reason: .pageGone)
		}
	}

	private func withNativeOptions<Result>(
		_ options: ChromiumPageRecordingOptions,
		framesPerSecond: UInt32,
		_ body: (UnsafePointer<ArxPageRecordingOptions>) -> Result
	) throws -> Result {
		var native = ArxPageRecordingOptions()
		native.frames_per_second = framesPerSecond
		switch options.timing {
		case let .realTime(maximumWidth, maximumHeight, jpegQuality):
			guard
				let width = UInt32(exactly: maximumWidth),
				let height = UInt32(exactly: maximumHeight),
				let quality = UInt32(exactly: jpegQuality)
			else { throw ChromiumPageRecordingFailure.invalidOptions }

			native.timing = ARX_PAGE_RECORDING_REAL_TIME
			native.maximum_width = width
			native.maximum_height = height
			native.jpeg_quality = quality
			return withUnsafePointer(to: native, body)

		case let .deterministic(clockScript, limits):
			native.timing = ARX_PAGE_RECORDING_DETERMINISTIC
			native.limits = try limits.native()
			return clockScript.withCString { script in
				native.clock_script = script
				return withUnsafePointer(to: native, body)
			}
		}
	}
}
