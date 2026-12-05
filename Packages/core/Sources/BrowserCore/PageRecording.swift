import Foundation

/// Recording a page to a video (DEV-870): its limits, and the frames an engine delivers.
public enum PageRecording {
	/// 30 or 60 frames a second; the engine takes 1 to 60.
	public static let framesPerSecond: Set<Int> = [30, 60]
	public static let maximumFramesPerSecond: Int = 60

	/// The longest recording, in seconds of the page's time: wall-clock time in real time, the
	/// page's clock frame by frame.
	public static let maximumDuration: Double = 60

	/// Frame by frame, at most this many frames (20 seconds at 60 fps), so one recording can't
	/// keep a page busy for long however slow its frames are.
	public static let maximumDeterministicFrames: Int = 1_200

	/// The largest side of a frame and of the video, in pixels.
	public static let maximumFrameSide: Int = 3_840

	/// At most 8.3 million pixels a frame: 3840 × 2160.
	public static let maximumFramePixels: Int = 8_294_400

	/// The largest video file; a recording that reaches it ends there.
	public static let maximumFileBytes: Int = 536_870_912

	/// Pages recording at once in the engine.
	public static let maximumRecordings: Int = 4

	/// The longest a whole recording call may take, encoding included, whatever its timing.
	public static let maximumWallTime: Duration = .seconds(300)
}

/// How a recording's frames follow time.
public enum PageRecordingTiming: String, Codable, CaseIterable, Sendable {
	/// Wall-clock time at the frame rate, as a person would see it: jank and slow loads included.
	case realTime

	/// The page's clock (timers, `Date`, `performance.now`, animation frames, CSS and Web
	/// Animations, media) moves one frame at a time, only when the recorder asks for the next
	/// frame, so every frame is drawn however slow the machine is.
	case deterministic
}

/// What an engine records: a page, at a rate, real time or frame by frame.
public struct PageRecordingSource: Equatable, Sendable {
	public var tabID: Tab.ID
	public var profileID: Profile.ID
	public var timing: PageRecordingTiming
	public var framesPerSecond: Int

	/// Real time: the largest frame the engine sends, in pixels.
	public var maximumFrameWidth: Int
	public var maximumFrameHeight: Int

	public init(
		tabID: Tab.ID,
		profileID: Profile.ID,
		timing: PageRecordingTiming,
		framesPerSecond: Int,
		maximumFrameWidth: Int = PageRecording.maximumFrameSide,
		maximumFrameHeight: Int = PageRecording.maximumFrameSide
	) {
		self.tabID = tabID
		self.profileID = profileID
		self.timing = timing
		self.framesPerSecond = framesPerSecond
		self.maximumFrameWidth = maximumFrameWidth
		self.maximumFrameHeight = maximumFrameHeight
	}
}

/// One frame from the engine: an encoded image of the page's visible viewport.
public struct PageRecordingFrame: Equatable, Sendable {
	/// PNG or JPEG.
	public var image: Data
	public var width: Int
	public var height: Int

	/// Since the first frame: wall-clock time, or the page's clock frame by frame.
	public var timestamp: Duration

	/// The viewport points the image shows.
	public var viewportWidth: Double
	public var viewportHeight: Double

	public init(
		image: Data,
		width: Int,
		height: Int,
		timestamp: Duration,
		viewportWidth: Double,
		viewportHeight: Double
	) {
		self.image = image
		self.width = width
		self.height = height
		self.timestamp = timestamp
		self.viewportWidth = viewportWidth
		self.viewportHeight = viewportHeight
	}

	/// Image pixels per viewport point.
	public var scale: Double { viewportWidth > 0 ? Double(width) / viewportWidth : 1 }
}

/// Why an engine's recording ended before the recorder stopped it.
public enum PageRecordingEnd: String, Codable, Equatable, Sendable {
	/// The recorder stopped it.
	case stopped

	/// The page closed, crashed or was replaced.
	case pageClosed

	/// Frame by frame: the page went to another document, whose clock isn't Arx's.
	case navigated

	/// Frame by frame: DevTools opened on the page.
	case devToolsOpened

	/// Frame by frame: the page's clock didn't install or didn't move.
	case clockFailed

	/// A frame couldn't be captured.
	case captureFailed
}

/// One event of a recording, in order; `.ended` is the last.
public enum PageRecordingEvent: Equatable, Sendable {
	case frame(PageRecordingFrame)
	case ended(PageRecordingEnd)
}

/// A recording an engine runs: its events, and how the recorder drives it.
public struct PageRecordingSession: Sendable {
	public var events: AsyncStream<PageRecordingEvent>

	/// Done with the last frame: the next, please. Frame by frame, this moves the page's clock.
	public var requestFrame: @MainActor @Sendable () -> Void

	/// Ends the recording; `events` gets `.ended(.stopped)` once the engine let go.
	public var stop: @MainActor @Sendable () -> Void

	public init(
		events: AsyncStream<PageRecordingEvent>,
		requestFrame: @escaping @MainActor @Sendable () -> Void,
		stop: @escaping @MainActor @Sendable () -> Void
	) {
		self.events = events
		self.requestFrame = requestFrame
		self.stop = stop
	}
}

public enum PageRecordingFailure: Error, Equatable, Sendable {
	/// The engine can't record pages (an engine built before DEV-870, or a WebKit page).
	case unavailable

	/// The page isn't loaded, or closed.
	case notLoaded

	/// The page records already, or as many pages as the engine allows do.
	case busy

	/// DevTools is open on the page.
	case devToolsOpen

	/// Out of range.
	case invalidRequest
}
