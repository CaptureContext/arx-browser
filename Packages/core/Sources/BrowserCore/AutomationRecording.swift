import Foundation

/// An MCP client's recording of one granted page to an MP4 (DEV-870). It reads the page and
/// changes nothing on it but its clock, frame by frame, and only while it records.
public struct AutomationRecordingRequest: Codable, Equatable, Sendable {
	public var targetID: UUID
	public var expectedRevision: String
	public var mode: Mode

	/// For `.region`: top-left viewport points.
	public var region: PageCaptureRegion?

	/// For `.element`: a reference from this connection's latest snapshot read with bounds. Its
	/// bounds when the recording starts are the region.
	public var element: AutomationCaptureRequest.Element?

	/// The size and pixel density a page that isn't shown renders at while it records. Without
	/// one, such a page records at its own viewport, or 1280 × 800 at 2×.
	public var viewport: PageViewport?

	/// Downscales the video; 1 keeps the page's pixels.
	public var scale: Double
	public var framesPerSecond: Int

	/// Seconds of the page's time.
	public var duration: Double
	public var timing: PageRecordingTiming

	/// Always refused for now: recordings have no sound.
	public var audio: Bool

	/// Draws this client's own clicks and pointer moves on the page during the recording.
	public var markers: Bool
	public var destination: Destination

	public init(
		targetID: UUID,
		expectedRevision: String,
		mode: Mode = .viewport,
		region: PageCaptureRegion? = nil,
		element: AutomationCaptureRequest.Element? = nil,
		viewport: PageViewport? = nil,
		scale: Double = 1,
		framesPerSecond: Int = 30,
		duration: Double,
		timing: PageRecordingTiming = .realTime,
		audio: Bool = false,
		markers: Bool = false,
		destination: Destination = .downloads
	) {
		self.targetID = targetID
		self.expectedRevision = expectedRevision
		self.mode = mode
		self.region = region
		self.element = element
		self.viewport = viewport
		self.scale = scale
		self.framesPerSecond = framesPerSecond
		self.duration = duration
		self.timing = timing
		self.audio = audio
		self.markers = markers
		self.destination = destination
	}

	public enum Mode: String, Codable, CaseIterable, Sendable {
		case viewport
		case region
		case element
	}

	/// Where the MP4 goes. An agent never names a path.
	public enum Destination: String, Codable, CaseIterable, Sendable {
		/// `Arx Recordings` in the Downloads folder, or a headless run's `--recordings` folder.
		case downloads

		/// A folder the person picks in a save panel once the recording is done. Needs a person.
		case ask
	}

	/// How many frames the recording has.
	public var frameCount: Int { max(1, Int((duration * Double(framesPerSecond)).rounded(.up))) }

	public func validate() throws {
		guard
			expectedRevision.utf8.count == 64,
			expectedRevision.allSatisfy(\.isHexDigit),
			(mode == .region) == (region != nil),
			(mode == .element) == (element != nil),
			element.map({ !$0.snapshotID.isEmpty && $0.snapshotID.utf8.count <= 128 }) ?? true,
			element.map({ !$0.reference.isEmpty && $0.reference.utf8.count <= 128 }) ?? true,
			scale.isFinite,
			(0.1...1).contains(scale),
			PageRecording.framesPerSecond.contains(framesPerSecond),
			duration.isFinite,
			duration > 0,
			duration <= PageRecording.maximumDuration,
			timing == .realTime || frameCount <= PageRecording.maximumDeterministicFrames
		else { throw AutomationFailure.invalidRequest }

		if let viewport {
			do {
				try viewport.validate()
			} catch {
				throw AutomationFailure.invalidRequest
			}
		}
		if let region {
			guard
				region.x.isFinite,
				region.y.isFinite,
				region.width.isFinite,
				region.height.isFinite,
				region.x >= 0,
				region.y >= 0,
				region.width >= 1,
				region.height >= 1,
				region.x + region.width <= 8_192,
				region.y + region.height <= 8_192
			else { throw AutomationFailure.invalidRequest }
		}
	}
}

/// A finished recording: where its MP4 went, what it holds, and a contact sheet of key frames.
public struct AutomationRecordingResult: Codable, Equatable, Sendable {
	/// The contact sheet leaves room for metadata within the image transport frame.
	public static let maximumContactSheetBytes: Int = 2_097_152

	public var request: AutomationRecordingRequest
	public var profileID: Profile.ID
	public var documentRevision: UInt64
	public var recordingID: UUID
	public var file: File?

	/// The video's size in pixels.
	public var width: Int
	public var height: Int
	public var frameCount: Int

	/// Frames that differ from the frame before them, the first included.
	public var distinctFrameCount: Int

	/// Seconds of video.
	public var duration: Double

	/// The viewport points recorded and the page's pixels per point.
	public var viewportWidth: Double
	public var viewportHeight: Double
	public var deviceScale: Double

	/// The viewport region an element recording used.
	public var elementRegion: PageCaptureRegion?
	public var ending: Ending

	/// The key frames' times in seconds, in the contact sheet's order.
	public var keyFrameTimes: [Double]
	public var contactSheet: AutomationCaptureImage
	public var markerCount: Int

	public init(
		request: AutomationRecordingRequest,
		profileID: Profile.ID,
		documentRevision: UInt64,
		recordingID: UUID,
		file: File?,
		width: Int,
		height: Int,
		frameCount: Int,
		distinctFrameCount: Int,
		duration: Double,
		viewportWidth: Double,
		viewportHeight: Double,
		deviceScale: Double,
		elementRegion: PageCaptureRegion? = nil,
		ending: Ending,
		keyFrameTimes: [Double],
		contactSheet: AutomationCaptureImage,
		markerCount: Int = 0
	) {
		self.request = request
		self.profileID = profileID
		self.documentRevision = documentRevision
		self.recordingID = recordingID
		self.file = file
		self.width = width
		self.height = height
		self.frameCount = frameCount
		self.distinctFrameCount = distinctFrameCount
		self.duration = duration
		self.viewportWidth = viewportWidth
		self.viewportHeight = viewportHeight
		self.deviceScale = deviceScale
		self.elementRegion = elementRegion
		self.ending = ending
		self.keyFrameTimes = keyFrameTimes
		self.contactSheet = contactSheet
		self.markerCount = markerCount
	}

	/// The MP4 Arx wrote.
	public struct File: Codable, Equatable, Sendable {
		/// The file's name.
		public var name: String

		/// The whole path, for `downloads`; a folder the person picked stays private, so `ask`
		/// gives the name only.
		public var path: String?
		public var bytes: Int

		public init(
			name: String,
			path: String?,
			bytes: Int
		) {
			self.name = name
			self.path = path
			self.bytes = bytes
		}
	}

	/// How the recording ended.
	public enum Ending: String, Codable, Sendable {
		/// It reached its duration.
		case completed

		/// The video reached its size limit first; it holds what was recorded until then.
		case sizeLimit

		/// The page closed first; the video holds what was recorded until then.
		case pageClosed

		/// Frame by frame, the page went to another document first.
		case navigated

		/// The person declined to choose a folder, so no file was written.
		case declined
	}

	public func validate() throws {
		guard
			width > 0,
			height > 0,
			width <= PageRecording.maximumFrameSide,
			height <= PageRecording.maximumFrameSide,
			frameCount > 0,
			distinctFrameCount <= frameCount,
			duration.isFinite,
			duration >= 0,
			keyFrameTimes.count <= 16,
			contactSheet.data.count <= Self.maximumContactSheetBytes,
			(file == nil) == (ending == .declined)
		else { throw AutomationFailure.limitExceeded }
	}
}
