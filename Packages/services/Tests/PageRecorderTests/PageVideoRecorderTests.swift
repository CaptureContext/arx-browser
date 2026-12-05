@preconcurrency import AVFoundation
import BrowserCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PageRecorder

@Suite(.serialized, .timeLimit(.minutes(1)))
internal struct PageVideoRecorderTests {
	@Test
	internal func frameByFrameEveryFrameIsItsOwn() async throws {
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 60,
			duration: .milliseconds(500)
		))

		var progress: PageVideoRecorder.Progress = .more
		var index = 0
		while progress == .more {
			progress = try await recorder.append(frame(bar: index * 5, at: .zero))
			index += 1
		}
		#expect(progress == .complete)
		#expect(index == 30)

		let video = try await recorder.finish()
		#expect(video.frameCount == 30)
		#expect(video.distinctFrameCount == 30)
		#expect(video.width == 320 && video.height == 100)
		#expect(video.viewportWidth == 160 && video.deviceScale == 2)
		#expect(video.keyFrameTimes.count == 8)
		#expect(video.keyFrameTimes.first == 0)
		#expect(abs((video.keyFrameTimes.last ?? 0) - 29.0 / 60) < 0.001)

		let read = try await readBack(url)
		#expect(read.frames == 30)
		#expect(abs(read.seconds - 0.5) < 0.02)
		#expect(read.width == 320 && read.height == 100)

		let sheet = try #require(CGImageSourceCreateWithData(video.contactSheet as CFData, nil))
		#expect(CGImageSourceGetType(sheet) as String? == UTType.jpeg.identifier)
		#expect(video.contactSheetWidth > 4 * 320)
	}

	@Test
	internal func realTimeHoldsAFrameUntilTheNextOne() async throws {
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .realTime,
			framesPerSecond: 30,
			duration: .seconds(1)
		))

		// Two changes in a second: the first holds for 0.5 s, the second until the end.
		#expect(try await recorder.append(frame(bar: 0, at: .milliseconds(40))) == .more)
		#expect(try await recorder.append(frame(bar: 100, at: .milliseconds(500))) == .more)
		let video = try await recorder.finish()

		#expect(video.frameCount == 30)
		#expect(video.distinctFrameCount == 2)
		let read = try await readBack(url)
		#expect(read.frames == 30)
	}

	@Test
	internal func realTimeEndsWhereTheRecordingStopped() async throws {
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .realTime,
			framesPerSecond: 30,
			duration: .seconds(10)
		))

		_ = try await recorder.append(frame(bar: 0, at: .zero))
		let video = try await recorder.finish(elapsed: .seconds(1))
		#expect(video.frameCount == 30)
		#expect(video.duration == .seconds(1))
	}

	@Test
	internal func aRegionIsCroppedAndScaled() async throws {
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 30,
			duration: .milliseconds(100),
			crop: .init(x: 10, y: 5, width: 100, height: 40),
			scale: 0.5
		))
		while try await recorder.append(frame(bar: 0, at: .zero)) == .more {}
		let video = try await recorder.finish()

		// 100 × 40 points at 2×, halved.
		#expect(video.width == 100 && video.height == 40)
		#expect(video.frameCount == 3)
	}

	@Test
	internal func markersShowOnTheFramesAfterThem() async throws {
		let url = temporaryVideo()
		defer { try? FileManager.default.removeItem(at: url) }
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .realTime,
			framesPerSecond: 30,
			duration: .seconds(1)
		))

		_ = try await recorder.append(frame(bar: 0, at: .zero))
		await recorder.mark(.click, x: 80, y: 25)
		let video = try await recorder.finish()

		// The same page, with a ring growing for half a second, then without it.
		#expect(video.markerCount == 1)
		#expect(video.distinctFrameCount > 2)
		#expect(video.distinctFrameCount < 30)
	}

	@Test
	internal func aFrameThatIsNoImageFails() async throws {
		let url = temporaryVideo()
		let recorder = PageVideoRecorder(url: url, settings: .init(
			timing: .deterministic,
			framesPerSecond: 30,
			duration: .seconds(1)
		))
		await #expect(throws: PageVideoFailure.invalidFrame) {
			try await recorder.append(.init(
				image: Data([1, 2, 3]),
				width: 1,
				height: 1,
				timestamp: .zero,
				viewportWidth: 1,
				viewportHeight: 1
			))
		}
		await #expect(throws: PageVideoFailure.noFrames) { try await recorder.finish() }
	}

	@Test
	internal func videoSidesAreEvenAndWithinTheLimits() {
		#expect(PageVideoRecorder.videoSize(width: 321, height: 99) == (320, 98))
		let large = PageVideoRecorder.videoSize(width: 7680, height: 4320)
		#expect(large.width <= 3840 && large.height <= 2160)
		#expect(large.width * large.height <= PageRecording.maximumFramePixels)
	}
}

// MARK: - Fixtures

/// A 160 × 50 point viewport at 2×: white, with a blue bar `bar` points wide.
internal func frame(bar: Int, at time: Duration) -> PageRecordingFrame {
	let context = CGContext(
		data: nil,
		width: 320,
		height: 100,
		bitsPerComponent: 8,
		bytesPerRow: 0,
		space: CGColorSpace(name: CGColorSpace.sRGB)!,
		bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
	)!
	context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
	context.fill(CGRect(x: 0, y: 0, width: 320, height: 100))
	context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
	context.fill(CGRect(x: 0, y: 0, width: bar * 2, height: 100))
	let data = NSMutableData()
	let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
	CGImageDestinationAddImage(destination, context.makeImage()!, nil)
	CGImageDestinationFinalize(destination)
	return .init(
		image: data as Data,
		width: 320,
		height: 100,
		timestamp: time,
		viewportWidth: 160,
		viewportHeight: 50
	)
}

internal func temporaryVideo() -> URL {
	FileManager.default.temporaryDirectory.appending(path: "page-recorder-\(UUID().uuidString).mp4")
}

/// The video track's frames, length and size, as a player reads them.
internal func readBack(_ url: URL) async throws -> (frames: Int, seconds: Double, width: Int, height: Int) {
	let asset = AVURLAsset(url: url)
	let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
	let size = try await track.load(.naturalSize)
	let seconds = try await asset.load(.duration).seconds
	let reader = try AVAssetReader(asset: asset)
	let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
	reader.add(output)
	reader.startReading()
	var frames = 0
	while let sample = output.copyNextSampleBuffer() {
		if CMSampleBufferGetNumSamples(sample) > 0 { frames += 1 }
	}
	return (frames, seconds, Int(size.width), Int(size.height))
}
