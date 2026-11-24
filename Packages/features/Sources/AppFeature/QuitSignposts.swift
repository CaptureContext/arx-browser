import os

/// The phases of a quit as signposts (subsystem `dev.capturecontext.arx`, category `Quit`), read by
/// `make quit-timing` and visible in Instruments (DEV-1359).
///
/// Events: `Requested` (⌘Q, before the Quit warning), `Confirmed` (the quit starts: saving, then
/// asking pages), `Decided` (every page agreed; the session is saved), `WindowsHidden`,
/// `EngineQuitRequested`, `EngineStopped` (Chromium's run returned) and `Exit`. Intervals:
/// `CheckingPages`, `Flushing` (history, chats and the MCP server, together), `ClosingPages` and
/// `WaitingForHelpers`. The engine marks `EngineStopping` when Chromium's teardown starts.
internal enum QuitSignposts {
	private static let signposter: OSSignposter = .init(subsystem: "dev.capturecontext.arx", category: "Quit")

	/// ⌘Q or the Quit menu item, before the Quit warning asks.
	internal static func requested() {
		signposter.emitEvent("Requested")
	}

	/// The quit itself starts: after the warning, or at once for a quit Apple event.
	internal static func confirmed() {
		signposter.emitEvent("Confirmed")
	}

	/// Pages agreed and nothing is unsaved: the quit can no longer be cancelled.
	internal static func decided() {
		signposter.emitEvent("Decided")
	}

	internal static func windowsHidden() {
		signposter.emitEvent("WindowsHidden")
	}

	internal static func engineQuitRequested() {
		signposter.emitEvent("EngineQuitRequested")
	}

	internal static func engineStopped() {
		signposter.emitEvent("EngineStopped")
	}

	internal static func exit() {
		signposter.emitEvent("Exit")
	}

	@MainActor
	internal static func checkingPages<T>(_ body: () async throws -> T) async rethrows -> T {
		let state: OSSignpostIntervalState = signposter.beginInterval("CheckingPages")
		defer { signposter.endInterval("CheckingPages", state) }
		return try await body()
	}

	@MainActor
	internal static func flushing<T>(_ body: () async throws -> T) async rethrows -> T {
		let state: OSSignpostIntervalState = signposter.beginInterval("Flushing")
		defer { signposter.endInterval("Flushing", state) }
		return try await body()
	}

	internal static func closingPages<T>(_ body: () throws -> T) rethrows -> T {
		let state: OSSignpostIntervalState = signposter.beginInterval("ClosingPages")
		defer { signposter.endInterval("ClosingPages", state) }
		return try body()
	}

	internal static func waitingForHelpers<T>(_ body: () throws -> T) rethrows -> T {
		let state: OSSignpostIntervalState = signposter.beginInterval("WaitingForHelpers")
		defer { signposter.endInterval("WaitingForHelpers", state) }
		return try body()
	}
}
