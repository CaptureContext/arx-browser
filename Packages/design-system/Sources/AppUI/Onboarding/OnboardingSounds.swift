import AVFAudio
import AppKit
import Observation

/// One sound switch per app session. Only a presented guide opts in. A preview
/// or an offscreen snapshot cannot start playback by mounting a page.
@MainActor
@Observable
public final class OnboardingSounds {
	public enum Cue: String, CaseIterable, Sendable {
		case arrival
		case land
		case transfer
		case lift
		case learned
		case issue
		case turn
		case ready
		case tick
		case pop
		case toggle
		case skip
		case valid
		case invalid

		internal var resourceURL: URL? {
			Bundle.module.url(forResource: rawValue, withExtension: "wav")
		}
	}

	public static let shared: OnboardingSounds = .init()

	private let output: Playback = .init()

	public private(set) var enabled: Bool = true

	@ObservationIgnored
	private weak var host: NSWindow?

	@ObservationIgnored
	private var pagesAreQuiet: () -> Bool = { false }

	private init() {}

	internal func attach(
		to window: NSWindow,
		pagesAreQuiet: @escaping () -> Bool
	) {
		if host !== window { output.stop() }
		host = window
		self.pagesAreQuiet = pagesAreQuiet
	}

	internal func detach(from window: NSWindow) {
		guard host === window else { return }
		host = nil
		pagesAreQuiet = { false }
		output.stop()
	}

	public func toggle() {
		enabled.toggle()
		if enabled {
			play(.toggle)
		} else {
			output.stop()
		}
	}

	public func endIntro() {
		if enabled { output.endIntro() }
	}

	public func play(_ cue: Cue) {
		guard
			enabled,
			let host,
			host.isVisible,
			NSApp.isActive,
			host.isKeyWindow || host.attachedSheet?.isKeyWindow == true,
			pagesAreQuiet()
		else { return }

		output.play(cue)
	}
}

extension OnboardingSounds {
	/// A fling can pass several browser icons per frame. Discard excess
	/// ticks while other feedback stays responsive.
	internal struct TickGate {
		private var earliest: DispatchTime?

		internal init() {}

		internal mutating func accepts(
			_ cue: Cue,
			at now: DispatchTime
		) -> Bool {
			guard cue == .tick else { return true }
			if let earliest, now < earliest { return false }

			earliest = now + .milliseconds(60)
			return true
		}
	}

	/// All player access, including decoding, runs on this single serial queue.
	/// Relative levels are baked into the samples. Leave system volume alone.
	private final class Playback: @unchecked Sendable {
		private let queue: DispatchQueue = .init(label: "arx.onboarding.cues", qos: .userInitiated)
		private var voices: [Cue: AVAudioPlayer] = [:]
		private var ticks: TickGate = .init()

		internal func play(_ cue: Cue) {
			let requested: DispatchTime = .now()
			let deadline: DispatchTime = requested + .milliseconds(cue == .tick ? 80 : 260)
			queue.async { [self] in
				guard ticks.accepts(cue, at: requested) else { return }
				if voices[cue] == nil, let url = cue.resourceURL {
					voices[cue] = try? AVAudioPlayer(contentsOf: url)
				}
				guard let player = voices[cue], DispatchTime.now() <= deadline else { return }
				if player.isPlaying && cue != .arrival { return }

				if cue == .arrival {
					player.stop()
					player.volume = 1
				}
				player.currentTime = 0
				player.play()
			}
		}

		internal func endIntro() {
			queue.async { [self] in
				guard let player = voices[.arrival], player.isPlaying else { return }
				player.setVolume(0, fadeDuration: 0.22)
				let fading = ObjectIdentifier(player)
				queue.asyncAfter(deadline: .now() + .milliseconds(240)) { [self] in
					guard
						let current = voices[.arrival],
						ObjectIdentifier(current) == fading,
						current.volume < 0.02
					else { return }

					current.stop()
				}
			}
		}

		internal func stop() {
			queue.async { [self] in
				for player in voices.values { player.stop() }
				voices.removeAll()
				ticks = .init()
			}
		}
	}
}
