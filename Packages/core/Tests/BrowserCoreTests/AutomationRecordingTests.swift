import BrowserCore
import Foundation
import Testing

/// DEV-870: recordings are their own capability class, read tier, and validate their limits.
internal struct AutomationRecordingTests {
	private static let revision = String(repeating: "a", count: 64)

	@Test
	internal func recordingNeedsItsOwnClassAndOnlyReads() {
		let operation = AutomationOperation.record(recording())
		#expect(operation.requiredCapabilities == [.read, .recording])
		#expect(operation.riskTier == .read)
		#expect(!AutomationOperation.capture(.init(
			targetID: UUID(),
			expectedRevision: Self.revision,
			mode: .viewport
		)).requiredCapabilities.contains(.recording))
	}

	@Test
	internal func aTwoSecondTransitionAtSixtyFramesIsValid() throws {
		let request = recording()
		try request.validate()
		#expect(request.frameCount == 120)
	}

	@Test(arguments: [
		recording(framesPerSecond: 24),
		recording(duration: 0),
		recording(duration: 61, timing: .realTime),
		recording(duration: 30, timing: .deterministic),
		recording(scale: 2),
		recording(mode: .region),
		recording(region: .init(x: 0, y: 0, width: 10, height: 10)),
		recording(mode: .region, region: .init(x: 0, y: 0, width: 0, height: 10)),
		recording(viewport: .init(width: 10, height: 10)),
	])
	internal func outOfRangeRequestsAreRefused(_ request: AutomationRecordingRequest) {
		#expect(throws: AutomationFailure.invalidRequest) { try request.validate() }
	}

	@Test
	internal func aMinuteInRealTimeIsTheLongest() throws {
		try recording(framesPerSecond: 30, duration: 60, timing: .realTime).validate()
	}

	@Test
	internal func extensivePresetsRecordAndReadOnlyDoesNot() {
		#expect(AutomationPreset.extensive.capabilities(developerMode: false).contains(.recording))
		#expect(!AutomationPreset.standard.capabilities(developerMode: false).contains(.recording))
		#expect(!AutomationPreset.readOnly.capabilities(developerMode: true).contains(.recording))
	}
}

private func recording(
	mode: AutomationRecordingRequest.Mode = .viewport,
	region: PageCaptureRegion? = nil,
	framesPerSecond: Int = 60,
	duration: Double = 2,
	timing: PageRecordingTiming = .deterministic,
	scale: Double = 1,
	viewport: PageViewport? = nil
) -> AutomationRecordingRequest {
	.init(
		targetID: UUID(),
		expectedRevision: String(repeating: "a", count: 64),
		mode: mode,
		region: region,
		viewport: viewport,
		scale: scale,
		framesPerSecond: framesPerSecond,
		duration: duration,
		timing: timing
	)
}
