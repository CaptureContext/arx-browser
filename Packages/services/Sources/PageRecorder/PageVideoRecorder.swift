@preconcurrency import AVFoundation
import BrowserCore
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// What a recording draws over the page for the agent that made it: its own clicks and pointer
/// moves, in viewport points (DEV-870).
public struct PageRecordingMarker: Equatable, Sendable {
	public var kind: Kind
	public var x: Double
	public var y: Double

	/// When, on the video's timeline.
	public var time: Duration

	public init(
		kind: Kind,
		x: Double,
		y: Double,
		time: Duration
	) {
		self.kind = kind
		self.x = x
		self.y = y
		self.time = time
	}

	public enum Kind: Equatable, Sendable {
		case click
		case pointer
	}

	/// How long a marker shows.
	public static let lifetime: Duration = .milliseconds(500)
}

/// How a recording turns frames into a video.
public struct PageVideoSettings: Equatable, Sendable {
	public var timing: PageRecordingTiming
	public var framesPerSecond: Int

	/// How long the video is.
	public var duration: Duration

	/// The viewport points to keep, or the whole viewport.
	public var crop: PageCaptureRegion?

	/// Downscales the page's pixels; 1 keeps them.
	public var scale: Double
	public var maximumFileBytes: Int
	public var keyFrameCount: Int

	public init(
		timing: PageRecordingTiming,
		framesPerSecond: Int,
		duration: Duration,
		crop: PageCaptureRegion? = nil,
		scale: Double = 1,
		maximumFileBytes: Int = PageRecording.maximumFileBytes,
		keyFrameCount: Int = 8
	) {
		self.timing = timing
		self.framesPerSecond = framesPerSecond
		self.duration = duration
		self.crop = crop
		self.scale = scale
		self.maximumFileBytes = maximumFileBytes
		self.keyFrameCount = keyFrameCount
	}

	/// The video's frames.
	public var frameCount: Int {
		max(1, Int((duration / .seconds(1) * Double(framesPerSecond)).rounded(.up)))
	}
}

/// A finished video.
public struct PageVideo: Equatable, Sendable {
	public var url: URL
	public var bytes: Int
	public var width: Int
	public var height: Int
	public var frameCount: Int
	public var distinctFrameCount: Int
	public var duration: Duration

	/// The viewport points recorded, and the page's pixels per point.
	public var viewportWidth: Double
	public var viewportHeight: Double
	public var deviceScale: Double

	/// A JPEG grid of key frames, and their times in seconds.
	public var contactSheet: Data
	public var contactSheetWidth: Int
	public var contactSheetHeight: Int
	public var keyFrameTimes: [Double]
	public var markerCount: Int

	/// Whether it stopped at its size limit before its duration.
	public var reachedSizeLimit: Bool
}

public enum PageVideoFailure: Error, Equatable, Sendable {
	/// No frame came.
	case noFrames

	/// A frame wasn't an image ImageIO reads.
	case invalidFrame

	/// The crop lies outside the page's viewport.
	case cropOutsideViewport

	/// AVAssetWriter refused.
	case writerFailed
}

/// Writes a page's frames to an H.264 MP4 through VideoToolbox (AVAssetWriter), at a constant
/// frame rate (DEV-870). Real time: each frame lands at its wall-clock time and the last one holds
/// until the next comes, so a page that doesn't change still makes a whole video. Frame by frame:
/// frame `n` is at `n / fps` seconds.
public actor PageVideoRecorder {
	/// Whether the video wants more frames.
	public enum Progress: Equatable, Sendable {
		case more
		case complete
		case sizeLimit
	}

	public let url: URL
	public let settings: PageVideoSettings

	private var writer: AVAssetWriter?
	private var input: AVAssetWriterInput?
	private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
	private var width: Int = 0
	private var height: Int = 0
	private var viewport: (width: Double, height: Double, scale: Double) = (0, 0, 1)

	/// The frame held for the slots until the next one, and its pixels' digest.
	private var held: CVPixelBuffer?
	private var heldSource: CGImage?
	private var heldDigest: Int?

	/// Whether the held frame was drawn with markers on it.
	private var heldMarked: Bool = false
	private var nextSlot: Int = 0
	private var distinct: Int = 0
	private var lastDigest: Int?
	private var keyFrames: [(slot: Int, image: CGImage)] = []
	private var markers: [PageRecordingMarker] = []
	private var reachedSizeLimit: Bool = false

	public init(
		url: URL,
		settings: PageVideoSettings
	) {
		self.url = url
		self.settings = settings
	}

	/// The video's time of the latest frame: where a marker made now lands.
	public var currentTime: Duration {
		.seconds(Double(max(0, nextSlot - 1)) / Double(settings.framesPerSecond))
	}

	/// Draws a marker on the frames from its time on.
	public func mark(_ kind: PageRecordingMarker.Kind, x: Double, y: Double) {
		guard x.isFinite, y.isFinite else { return }
		markers.append(.init(kind: kind, x: x, y: y, time: currentTime))
	}

	/// Adds a frame. Real time: at its timestamp; frame by frame: next.
	public func append(_ frame: PageRecordingFrame) throws -> Progress {
		guard !reachedSizeLimit else { return .sizeLimit }
		guard nextSlot < settings.frameCount else { return .complete }

		let image = try Self.decode(frame.image)
		if writer == nil { try start(with: frame, image: image) }

		let slot: Int = switch settings.timing {
		case .deterministic:
			nextSlot
		case .realTime:
			Int((frame.timestamp / .seconds(1) * Double(settings.framesPerSecond)).rounded(.down))
		}

		// Real time: the frame before holds every slot until this one.
		if settings.timing == .realTime, slot > nextSlot {
			try fill(through: min(slot, settings.frameCount))
		}
		guard nextSlot < settings.frameCount else { return .complete }

		let buffer = try render(image, frame: frame)
		held = buffer
		heldSource = image
		heldDigest = Self.digest(buffer)
		try appendHeld()
		if reachedSizeLimit { return .sizeLimit }
		return nextSlot >= settings.frameCount ? .complete : .more
	}

	/// Finishes the file. Real time: the last frame holds until `elapsed`, or the whole duration.
	public func finish(elapsed: Duration? = nil) async throws -> PageVideo {
		guard let writer, let input else { throw PageVideoFailure.noFrames }

		if settings.timing == .realTime, !reachedSizeLimit {
			let end = elapsed.map {
				Int(($0 / .seconds(1) * Double(settings.framesPerSecond)).rounded(.up))
			} ?? settings.frameCount
			try fill(through: min(max(end, nextSlot), settings.frameCount))
		}
		input.markAsFinished()
		await writer.finishWriting()
		guard writer.status == .completed else { throw PageVideoFailure.writerFailed }

		let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
		let times = keyFrames.map { Double($0.slot) / Double(settings.framesPerSecond) }
		let sheet = try PageRecordingContactSheet.make(keyFrames.map(\.image), times: times)
		return .init(
			url: url,
			bytes: bytes,
			width: width,
			height: height,
			frameCount: nextSlot,
			distinctFrameCount: distinct,
			duration: .seconds(Double(nextSlot) / Double(settings.framesPerSecond)),
			viewportWidth: viewport.width,
			viewportHeight: viewport.height,
			deviceScale: viewport.scale,
			contactSheet: sheet.data,
			contactSheetWidth: sheet.width,
			contactSheetHeight: sheet.height,
			keyFrameTimes: times,
			markerCount: markers.count,
			reachedSizeLimit: reachedSizeLimit
		)
	}

	/// Gives up: the file goes.
	public func cancel() {
		writer?.cancelWriting()
		try? FileManager.default.removeItem(at: url)
	}

	// MARK: - Frames

	private func start(with frame: PageRecordingFrame, image: CGImage) throws {
		let scale = frame.scale
		viewport = (frame.viewportWidth, frame.viewportHeight, scale)
		let region = settings.crop ?? .init(x: 0, y: 0, width: frame.viewportWidth, height: frame.viewportHeight)
		guard
			region.x < frame.viewportWidth,
			region.y < frame.viewportHeight,
			region.width > 0,
			region.height > 0
		else { throw PageVideoFailure.cropOutsideViewport }

		let size = Self.videoSize(
			width: min(region.width, frame.viewportWidth - region.x) * scale * settings.scale,
			height: min(region.height, frame.viewportHeight - region.y) * scale * settings.scale
		)
		width = size.width
		height = size.height

		try? FileManager.default.removeItem(at: url)
		let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
		let bitRate = min(50_000_000, max(1_000_000, width * height * settings.framesPerSecond / 8))
		let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
			AVVideoCodecKey: AVVideoCodecType.h264,
			AVVideoWidthKey: width,
			AVVideoHeightKey: height,
			AVVideoCompressionPropertiesKey: [
				AVVideoAverageBitRateKey: bitRate,
				AVVideoMaxKeyFrameIntervalKey: settings.framesPerSecond,
				AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
				AVVideoExpectedSourceFrameRateKey: settings.framesPerSecond,
			],
		])
		input.expectsMediaDataInRealTime = false
		let adaptor = AVAssetWriterInputPixelBufferAdaptor(
			assetWriterInput: input,
			sourcePixelBufferAttributes: [
				kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
				kCVPixelBufferWidthKey as String: width,
				kCVPixelBufferHeightKey as String: height,
			]
		)
		guard writer.canAdd(input) else { throw PageVideoFailure.writerFailed }

		writer.add(input)
		guard writer.startWriting() else { throw PageVideoFailure.writerFailed }

		writer.startSession(atSourceTime: .zero)
		self.writer = writer
		self.input = input
		self.adaptor = adaptor
	}

	/// The held frame fills every slot before `slot`.
	private func fill(through slot: Int) throws {
		guard held != nil else {
			// Nothing came yet: the first frame starts the video.
			return
		}
		while nextSlot < slot, !reachedSizeLimit {
			// A marker's frames redraw the held page with it.
			if let source = heldSource, heldMarked || markersShow(at: nextSlot) {
				let redrawn = try draw(source)
				held = redrawn
				heldDigest = Self.digest(redrawn)
				heldMarked = markersShow(at: nextSlot)
			}
			try appendHeld()
		}
	}

	private func appendHeld() throws {
		guard let held, let adaptor, let input, let writer else { throw PageVideoFailure.writerFailed }

		var waited = 0
		while !input.isReadyForMoreMediaData {
			guard writer.status == .writing, waited < 5_000 else { throw PageVideoFailure.writerFailed }

			Thread.sleep(forTimeInterval: 0.001)
			waited += 1
		}
		let time = CMTime(value: CMTimeValue(nextSlot), timescale: CMTimeScale(settings.framesPerSecond))
		guard adaptor.append(held, withPresentationTime: time) else { throw PageVideoFailure.writerFailed }

		if heldDigest != lastDigest { distinct += 1 }
		lastDigest = heldDigest
		if isKeySlot(nextSlot), let image = thumbnail(held) { keyFrames.append((nextSlot, image)) }
		nextSlot += 1

		// The file is checked now and then: one that reached its limit ends the video there.
		if nextSlot % settings.framesPerSecond == 0, let bytes = try? FileManager.default
			.attributesOfItem(atPath: url.path)[.size] as? Int, bytes >= settings.maximumFileBytes {
			reachedSizeLimit = true
		}
	}

	private func isKeySlot(_ slot: Int) -> Bool {
		let total = settings.frameCount
		let count = max(1, min(settings.keyFrameCount, total))
		guard count > 1 else { return slot == 0 }

		return (0..<count).contains { Int((Double($0) * Double(total - 1) / Double(count - 1)).rounded()) == slot }
	}

	private func render(_ image: CGImage, frame: PageRecordingFrame) throws -> CVPixelBuffer {
		let scale = frame.scale
		viewport = (frame.viewportWidth, frame.viewportHeight, scale)
		heldMarked = markersShow(at: nextSlot)
		return try draw(image)
	}

	/// The frame's crop, scaled to the video, with the markers showing now.
	private func draw(_ image: CGImage) throws -> CVPixelBuffer {
		guard let pool = adaptor?.pixelBufferPool else { throw PageVideoFailure.writerFailed }

		var created: CVPixelBuffer?
		guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess, let buffer = created
		else { throw PageVideoFailure.writerFailed }

		CVPixelBufferLockBaseAddress(buffer, [])
		defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
		guard let context = CGContext(
			data: CVPixelBufferGetBaseAddress(buffer),
			width: width,
			height: height,
			bitsPerComponent: 8,
			bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
			space: CGColorSpace(name: CGColorSpace.sRGB)!,
			bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
		) else { throw PageVideoFailure.writerFailed }

		// The image's pixels per point, and the crop in them; drawn into the whole video.
		let pixels = Double(image.width) / max(1, viewport.width)
		let region = settings.crop ?? .init(x: 0, y: 0, width: viewport.width, height: viewport.height)
		let crop = CGRect(
			x: region.x * pixels,
			y: region.y * pixels,
			width: min(region.width, viewport.width - region.x) * pixels,
			height: min(region.height, viewport.height - region.y) * pixels
		).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
		guard !crop.isEmpty, let cropped = image.cropping(to: crop) else { throw PageVideoFailure.cropOutsideViewport }

		context.interpolationQuality = .high
		context.setFillColor(CGColor(gray: 0, alpha: 1))
		context.fill(CGRect(x: 0, y: 0, width: width, height: height))
		context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
		drawMarkers(in: context, region: region, at: nextSlot)
		return buffer
	}

	private func markersShow(at slot: Int) -> Bool {
		let time = Duration.seconds(Double(slot) / Double(settings.framesPerSecond))
		return markers.contains { time >= $0.time && time < $0.time + PageRecordingMarker.lifetime }
	}

	private func drawMarkers(in context: CGContext, region: PageCaptureRegion, at slot: Int) {
		let time = Duration.seconds(Double(slot) / Double(settings.framesPerSecond))
		let pointsToVideo = Double(width) / max(1, min(region.width, viewport.width - region.x))
		for marker in markers where time >= marker.time && time < marker.time + PageRecordingMarker.lifetime {
			let progress = (time - marker.time) / PageRecordingMarker.lifetime
			let x = (marker.x - region.x) * pointsToVideo

			// CoreGraphics counts up from the bottom.
			let y = Double(height) - (marker.y - region.y) * pointsToVideo
			let alpha = 1 - progress
			switch marker.kind {
			case .click:
				let radius = (8 + 22 * progress) * pointsToVideo
				context.setStrokeColor(CGColor(red: 1, green: 0.23, blue: 0.19, alpha: alpha))
				context.setLineWidth(3 * pointsToVideo)
				context.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))

			case .pointer:
				let radius = 6 * pointsToVideo
				context.setFillColor(CGColor(red: 1, green: 0.23, blue: 0.19, alpha: alpha * 0.8))
				context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
			}
		}
	}

	private func thumbnail(_ buffer: CVPixelBuffer) -> CGImage? {
		CVPixelBufferLockBaseAddress(buffer, .readOnly)
		defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
		let longest = 480.0
		let factor = min(1, longest / Double(max(width, height)))
		let thumbnailWidth = max(1, Int(Double(width) * factor))
		let thumbnailHeight = max(1, Int(Double(height) * factor))
		guard
			let source = CGContext(
				data: CVPixelBufferGetBaseAddress(buffer),
				width: width,
				height: height,
				bitsPerComponent: 8,
				bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
				space: CGColorSpace(name: CGColorSpace.sRGB)!,
				bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
			),
			let image = source.makeImage(),
			let context = CGContext(
				data: nil,
				width: thumbnailWidth,
				height: thumbnailHeight,
				bitsPerComponent: 8,
				bytesPerRow: 0,
				space: CGColorSpace(name: CGColorSpace.sRGB)!,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
		else { return nil }

		context.interpolationQuality = .high
		context.draw(image, in: CGRect(x: 0, y: 0, width: thumbnailWidth, height: thumbnailHeight))
		return context.makeImage()
	}

	// MARK: - Helpers

	internal static func decode(_ data: Data) throws -> CGImage {
		guard
			let source = CGImageSourceCreateWithData(data as CFData, nil),
			let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
		else { throw PageVideoFailure.invalidFrame }

		return image
	}

	/// Even sides H.264 takes, within the frame limits.
	internal static func videoSize(width: Double, height: Double) -> (width: Int, height: Int) {
		var width = max(2, width.isFinite ? width : 2)
		var height = max(2, height.isFinite ? height : 2)
		let side = Double(PageRecording.maximumFrameSide)
		let fit = min(1, side / width, side / height, (Double(PageRecording.maximumFramePixels) / (width * height)).squareRoot())
		width *= fit
		height *= fit
		let even = { (value: Double) in max(2, Int(value.rounded(.down)) & ~1) }
		return (even(width), even(height))
	}

	/// A digest of a frame's pixels, to count the frames that differ.
	private static func digest(_ buffer: CVPixelBuffer) -> Int {
		CVPixelBufferLockBaseAddress(buffer, .readOnly)
		defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
		guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }

		var hasher = Hasher()
		hasher.combine(bytes: UnsafeRawBufferPointer(
			start: base,
			count: CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer)
		))
		return hasher.finalize()
	}
}
