import Darwin

/// Prints the crashing thread's stack to the test log when this process dies of a bad access or
/// a trap. The features suite crashed on CI's runner with signal 11 and nothing else (5 Dec): Swift
/// Testing prints only the signal, the Swift runtime's backtracer won't attach to Xcode's signed
/// test helper, and the runner kept no crash report. The handler prints the frames with
/// `backtrace_symbols_fd`, which allocates nothing, then puts the default action back and raises
/// the signal again, so the process still ends as it would have and the system still reports it.
@MainActor
internal enum CrashBacktrace {
	private static let installed: Void = install()

	internal static func ensure() {
		_ = installed
	}

	private static func install() {
		// Room for the frames, set aside now: a signal handler mustn't allocate.
		frames = .allocate(capacity: Int(capacity))

		// A stack of its own on the main thread, where this installs, so the handler still runs
		// when the main thread overflows its stack.
		var stack = stack_t()
		stack.ss_size = 256 * 1_024
		stack.ss_sp = .allocate(byteCount: stack.ss_size, alignment: 16)
		stack.ss_flags = 0
		sigaltstack(&stack, nil)

		for signal in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] {
			var action = sigaction()
			action.__sigaction_u.__sa_handler = handle
			action.sa_flags = SA_RESETHAND | SA_ONSTACK
			sigemptyset(&action.sa_mask)
			sigaction(signal, &action, nil)
		}
	}
}

private let capacity: Int32 = 128
private nonisolated(unsafe) var frames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?

private func handle(_ signal: Int32) {
	let header: StaticString = "\n*** IntegrationFeatureTests crashed: the crashing thread's stack ***\n"
	_ = write(STDERR_FILENO, header.utf8Start, header.utf8CodeUnitCount)
	if let frames {
		let count = backtrace(frames, capacity)
		backtrace_symbols_fd(frames, count, STDERR_FILENO)
	}
	// SA_RESETHAND doesn't reset SIGILL and SIGTRAP, so put the default action back by hand: raised
	// again, the signal then ends the process instead of coming back here.
	Darwin.signal(signal, SIG_DFL)
	raise(signal)
}
