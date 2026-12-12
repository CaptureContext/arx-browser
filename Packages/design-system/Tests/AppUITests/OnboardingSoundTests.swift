import AVFAudio
import Foundation
import Testing

@testable import AppUI

internal struct OnboardingSoundTests {
	@Test(arguments: OnboardingSounds.Cue.allCases)
	internal func eachCueDecodesFromTheAppUIBundle(_ cue: OnboardingSounds.Cue) throws {
		let url = try #require(cue.resourceURL)
		let file = try AVAudioFile(forReading: url)
		let seconds = Double(file.length) / file.fileFormat.sampleRate

		#expect(file.fileFormat.sampleRate == 44_100)
		#expect(file.fileFormat.channelCount == 2)
		#expect(seconds > 0)

		switch cue {
		case .arrival:
			#expect(abs(seconds - 2.84) < 0.001)

		case .tick, .pop, .toggle, .skip, .valid, .invalid:
			#expect(seconds <= 0.17)

		case .lift, .land, .transfer, .learned, .issue, .turn, .ready:
			#expect(seconds <= 1.4)
		}
	}

	@Test
	internal func scrollingGatesOnlyTicksWithoutExtendingTheDeadline() {
		var gate = OnboardingSounds.TickGate()
		let start = DispatchTime(uptimeNanoseconds: 1_000_000_000)
		let accepted: [Bool] = [
			gate.accepts(.tick, at: start),
			gate.accepts(.tick, at: start + .milliseconds(5)),
			gate.accepts(.pop, at: start + .milliseconds(30)),
			gate.accepts(.tick, at: start + .milliseconds(59)),
			gate.accepts(.tick, at: start + .milliseconds(60)),
			gate.accepts(.tick, at: start + .milliseconds(119)),
			gate.accepts(.tick, at: start + .milliseconds(120)),
		]
		#expect(accepted == [true, false, true, false, true, false, true])
	}
}
