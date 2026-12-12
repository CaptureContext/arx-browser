import AppKit
import AudioToolbox
import Observation
import SwiftUI

/// A session-local switch for onboarding. The real window opts in, so mounting a page
/// in a preview or a design snapshot never starts audio.
@MainActor
@Observable
public final class OnboardingSounds {
	public enum Cue {
		case arrival
		case tick
		case pop
		case skip
		case toggle
		case valid
		case invalid
		case ready
		case learned
		case issue
		case transfer
		case turn

		fileprivate var effect: String {
			switch self {
			case .arrival, .ready: "Blow"
			case .tick, .toggle, .valid, .learned: "Tink"
			case .pop, .skip, .issue, .transfer, .turn: "Pop"
			case .invalid: "Funk"
			}
		}
	}

	public static let shared: OnboardingSounds = .init()

	@ObservationIgnored
	private weak var host: NSWindow?

	@ObservationIgnored
	private var pagesAreQuiet: () -> Bool = { false }

	@ObservationIgnored
	private var sounds: [String: SystemSoundID] = [:]

	@ObservationIgnored
	private var lastPlayed: ContinuousClock.Instant?

	public private(set) var enabled: Bool = true

	private init() {}

	internal func attach(
		to window: NSWindow,
		pagesAreQuiet: @escaping () -> Bool
	) {
		self.host = window
		self.pagesAreQuiet = pagesAreQuiet
	}

	public func toggle() {
		enabled.toggle()
		if enabled { play(.toggle) }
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

		// A control and the resulting page change can land in the same event.
		let now: ContinuousClock.Instant = .now
		if let lastPlayed, lastPlayed.duration(to: now) < .milliseconds(50) { return }
		guard let sound = soundID(named: cue.effect) else { return }

		lastPlayed = now
		AudioServicesPlaySystemSoundWithCompletion(sound, nil)
	}

	/// Audio Services plays these as interface sounds, respecting the Mac's mute,
	/// sound-effects device, alert volume and interface sound preference.
	private func soundID(named name: String) -> SystemSoundID? {
		if let sound = sounds[name] { return sound }

		guard let library = FileManager.default.urls(for: .libraryDirectory, in: .systemDomainMask).first
		else { return nil }

		let url: URL = library.appending(path: "Sounds/\(name).aiff")
		var sound: SystemSoundID = 0
		guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == noErr
		else { return nil }

		sounds[name] = sound
		return sound
	}
}
