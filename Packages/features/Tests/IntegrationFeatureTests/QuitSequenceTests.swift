import Testing

@testable import AppFeature

/// A decided quit takes Arx off the screen before anything slow runs, ends its own helpers, runs
/// the independent flushes together, and only then closes pages and stops the engine (DEV-1359).
@Suite(.timeLimit(.minutes(10)))
@MainActor
internal struct QuitSequenceTests {
	@Test
	internal func windowsGoFirstAndTheEngineStopsLast() async {
		let log: Log = .init()
		let sequence: QuitSequence = .init(
			hideApplication: { log.append("hide") },
			stopHelpers: { log.append("helpers") },
			flushes: [
				{ log.append("history") },
				{ log.append("chats") },
				{ log.append("mcp") },
			],
			closePages: { log.append("pages") },
			quitEngine: { log.append("engine") }
		)

		await sequence.run()

		#expect(Array(log.entries.prefix(2)) == ["hide", "helpers"])
		#expect(Set(log.entries.dropFirst(2).prefix(3)) == ["history", "chats", "mcp"])
		#expect(Array(log.entries.suffix(2)) == ["pages", "engine"])
		#expect(log.entries.count == 7)
	}

	/// The first flush can only finish once the second has started: run one after the other, the
	/// sequence would never get past it.
	@Test
	internal func flushesRunTogether() async {
		let log: Log = .init()
		let gate: Gate = .init()
		let sequence: QuitSequence = .init(
			hideApplication: {},
			stopHelpers: {},
			flushes: [
				{
					log.append("history started")
					await gate.wait()
					log.append("history flushed")
				},
				{
					log.append("chats started")
					gate.open()
				},
			],
			closePages: { log.append("pages") },
			quitEngine: { log.append("engine") }
		)

		await sequence.run()

		#expect(log.entries.contains("history started"))
		#expect(log.entries.contains("chats started"))
		#expect(Array(log.entries.suffix(3)) == ["history flushed", "pages", "engine"])
	}

	/// Pages close only after every flush is done, so history and chats are written while the
	/// pages they describe still exist.
	@Test
	internal func pagesCloseAfterEveryFlush() async {
		let log: Log = .init()
		let sequence: QuitSequence = .init(
			hideApplication: {},
			stopHelpers: {},
			flushes: [
				{
					await Task.yield()
					await Task.yield()
					log.append("slow flush")
				},
			],
			closePages: { log.append("pages") },
			quitEngine: { log.append("engine") }
		)

		await sequence.run()

		#expect(log.entries == ["slow flush", "pages", "engine"])
	}
}

@MainActor
private final class Log: Sendable {
	private(set) var entries: [String] = []

	func append(_ entry: String) {
		entries.append(entry)
	}
}

@MainActor
private final class Gate: Sendable {
	private var isOpen: Bool = false
	private var waiters: [CheckedContinuation<Void, Never>] = []

	func wait() async {
		guard !isOpen else { return }
		await withCheckedContinuation { waiters.append($0) }
	}

	func open() {
		isOpen = true
		let waiting = waiters
		waiters.removeAll()
		for waiter in waiting { waiter.resume() }
	}
}
