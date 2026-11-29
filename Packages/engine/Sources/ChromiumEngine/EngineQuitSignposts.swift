import os

/// The engine's part of a quit's signposts (subsystem `dev.capturecontext.arx`, category `Quit`,
/// DEV-1359): Chromium left its message loop and starts its teardown.
internal enum EngineQuitSignposts {
	private static let signposter: OSSignposter = .init(subsystem: "dev.capturecontext.arx", category: "Quit")

	internal static func stopping() {
		signposter.emitEvent("EngineStopping")
	}
}
