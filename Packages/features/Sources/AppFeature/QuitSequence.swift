/// What a decided quit does, in order (DEV-1359). It starts once the session is saved and every
/// page agreed to close, so nothing it does can ask a question any more.
///
/// 1. Every window leaves the screen and the Dock icon goes, so the quit looks done at once.
/// 2. Helpers Arx started itself are told to end, so the wait for helpers at exit doesn't wait
///    for one that only ends with the process.
/// 3. The independent flushes and stops (history, ephemeral chats, the MCP server) run together.
/// 4. Every page closes, which also writes each tab's navigation.
/// 5. The engine is asked to quit; Chromium's teardown and its child processes follow behind.
@MainActor
internal struct QuitSequence {
	internal var hideApplication: @MainActor () -> Void
	internal var stopHelpers: @MainActor () -> Void
	internal var flushes: [@MainActor @Sendable () async -> Void]
	internal var closePages: @MainActor () -> Void
	internal var quitEngine: @MainActor () -> Void

	internal init(
		hideApplication: @escaping @MainActor () -> Void,
		stopHelpers: @escaping @MainActor () -> Void,
		flushes: [@MainActor @Sendable () async -> Void],
		closePages: @escaping @MainActor () -> Void,
		quitEngine: @escaping @MainActor () -> Void
	) {
		self.hideApplication = hideApplication
		self.stopHelpers = stopHelpers
		self.flushes = flushes
		self.closePages = closePages
		self.quitEngine = quitEngine
	}

	internal func run() async {
		hideApplication()
		QuitSignposts.windowsHidden()
		stopHelpers()

		// Each flush starts before any is awaited, so one waiting on disk or a socket doesn't hold
		// the others back.
		let running: [Task<Void, Never>] = flushes.map { flush in
			Task { @MainActor in await flush() }
		}
		await QuitSignposts.flushing {
			for task in running { await task.value }
		}

		QuitSignposts.closingPages { closePages() }
		quitEngine()
		QuitSignposts.engineQuitRequested()
	}
}
