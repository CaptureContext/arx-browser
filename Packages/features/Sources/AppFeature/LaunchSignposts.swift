import os

/// Launch milestones as signpost events (subsystem `dev.capturecontext.arx`, category `Launch`),
/// read by `make benchmark` and visible in Instruments. The engine emits `FirstPagePainted` when
/// the first page paints something (DEV-939).
internal enum LaunchSignposts {
	private static let signposter: OSSignposter = .init(subsystem: "dev.capturecontext.arx", category: "Launch")

	@MainActor
	private static var windowWasShown: Bool = false

	@MainActor
	private static var contentWasInstalled: Bool = false

	/// The app's own code starts running, after dyld and before the engine loads.
	internal static func processStarted() {
		signposter.emitEvent("ProcessStart")
	}

	/// A window of Arx is on screen for the first time: the main window opened ahead of the engine,
	/// still empty, or the browser window itself when none opened ahead.
	@MainActor
	internal static func windowShown() {
		guard !windowWasShown else { return }
		windowWasShown = true
		signposter.emitEvent("WindowShown")
	}

	/// The main window has its browser content for the first time: the sidebar and the page area,
	/// once the engine is ready. Without a window opened ahead, it's the moment `WindowShown` is.
	@MainActor
	internal static func contentInstalled() {
		guard !contentWasInstalled else { return }
		contentWasInstalled = true
		signposter.emitEvent("ContentInstalled")
	}
}
