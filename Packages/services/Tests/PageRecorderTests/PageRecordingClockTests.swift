import Foundation
import JavaScriptCore
import Testing

@testable import PageRecorder

/// `PageRecordingClock.script` in JavaScriptCore, with stand-ins for what a page has.
internal struct PageRecordingClockTests {
	private static let page = """
	var realTime = 1000;
	var log = [];
	var nativeTimers = [];
	var nativeFrames = [];
	globalThis.performance = { now: () => realTime };
	globalThis.setTimeout = (handler, delay) => { nativeTimers.push({ handler, delay }); return nativeTimers.length; };
	globalThis.setInterval = (handler, delay) => { nativeTimers.push({ handler, delay, repeats: true }); return nativeTimers.length; };
	globalThis.clearTimeout = () => {};
	globalThis.clearInterval = () => {};
	globalThis.requestAnimationFrame = callback => { nativeFrames.push(callback); return nativeFrames.length; };
	globalThis.cancelAnimationFrame = () => {};
	var timeline = {};
	function Animation(time) {
		this.timeline = timeline;
		this.playState = "running";
		this.pending = false;
		this.currentTime = time;
		this.playbackRate = 1;
		this.pause = function () { this.playState = "paused"; };
		this.play = function () { this.playState = "running"; };
	}
	var animations = [];
	globalThis.document = { timeline, getAnimations: () => animations, querySelectorAll: () => [] };
	"""

	private static let clock = "globalThis[Symbol.for(\"\(PageRecordingClock.symbol)\")]"

	private func makePage() throws -> JSContext {
		let context = try #require(JSContext())
		context.exceptionHandler = { _, exception in
			Issue.record("JavaScript threw: \(exception?.toString() ?? "?")")
		}
		context.evaluateScript(Self.page)
		#expect(context.evaluateScript(PageRecordingClock.script).toBool())
		return context
	}

	private func step(_ context: JSContext, _ milliseconds: Double) {
		#expect(context.evaluateScript("\(Self.clock).step(\(milliseconds))").toBool())
	}

	@Test
	internal func timersRunInTheOrderOfTheirTimeOnlyWhenTheClockSteps() throws {
		let page = try makePage()
		page.evaluateScript("""
		setTimeout(() => log.push("a50"), 50);
		setTimeout(() => log.push("b10"), 10);
		setInterval(() => log.push("c" + performance.now() % 1000), 20);
		""")
		#expect(page.evaluateScript("log.length").toInt32() == 0)
		#expect(page.evaluateScript("nativeTimers.length").toInt32() == 0)

		step(page, 16)
		#expect(page.evaluateScript("log.join()").toString() == "b10")
		step(page, 16)
		step(page, 32)
		#expect(page.evaluateScript("log.join()").toString() == "b10,c20,c40,a50,c60")
	}

	@Test
	internal func timeMovesOnlyWithTheClockAndNeverBack() throws {
		let page = try makePage()
		let epoch = page.evaluateScript("Date.now()").toDouble()
		page.evaluateScript("realTime = 5000")
		#expect(page.evaluateScript("performance.now()").toDouble() == 1000)
		#expect(page.evaluateScript("Date.now()").toDouble() == epoch)

		step(page, 16.5)
		#expect(page.evaluateScript("performance.now()").toDouble() == 1016.5)
		#expect(page.evaluateScript("new Date().getTime()").toDouble() == (epoch + 16.5).rounded(.down))
		#expect(page.evaluateScript("new Date(0).getTime()").toDouble() == 0)
		#expect(page.evaluateScript("new Date() instanceof Date").toBool())

		// Back to real time, from where the clock left off: real time is earlier now.
		page.evaluateScript("realTime = 10")
		#expect(page.evaluateScript("\(Self.clock).restore()").toBool())
		#expect(page.evaluateScript("performance.now()").toDouble() == 1016.5)
		page.evaluateScript("realTime = 20")
		#expect(page.evaluateScript("performance.now()").toDouble() == 1026.5)
	}

	@Test
	internal func animationFramesRunOncePerStepAtTheClocksTime() throws {
		let page = try makePage()
		page.evaluateScript("""
		function tick(time) { log.push(time); if (log.length < 3) requestAnimationFrame(tick); }
		requestAnimationFrame(tick);
		""")
		#expect(page.evaluateScript("nativeFrames.length").toInt32() == 0)
		step(page, 10)
		step(page, 10)
		step(page, 10)
		step(page, 10)
		#expect(page.evaluateScript("log.join()").toString() == "1010,1020,1030")
	}

	@Test
	internal func runningAnimationsArePausedAndSoughtToTheClock() throws {
		let page = try makePage()
		page.evaluateScript("""
		var running = new Animation(100);
		var paused = new Animation(7);
		paused.playState = "paused";
		animations.push(running, paused);
		""")
		step(page, 16)
		#expect(page.evaluateScript("running.playState").toString() == "paused")
		#expect(page.evaluateScript("running.currentTime").toDouble() == 100)
		step(page, 16)
		step(page, 16)
		#expect(page.evaluateScript("running.currentTime").toDouble() == 132)

		// One the page paused itself is left alone.
		#expect(page.evaluateScript("paused.currentTime").toDouble() == 7)

		// A transition the page starts mid-recording begins at the step it appears in.
		page.evaluateScript("var started = new Animation(0); animations.push(started);")
		step(page, 16)
		step(page, 16)
		#expect(page.evaluateScript("started.currentTime").toDouble() == 16)

		#expect(page.evaluateScript("\(Self.clock).restore()").toBool())
		#expect(page.evaluateScript("running.playState").toString() == "running")
		#expect(page.evaluateScript("paused.playState").toString() == "paused")
	}

	@Test
	internal func restoringMovesWaitingTimersToRealOnesAndArmingAgainWorks() throws {
		let page = try makePage()
		page.evaluateScript("setTimeout(() => log.push('later'), 100)")
		step(page, 40)
		page.evaluateScript("requestAnimationFrame(() => log.push('frame'))")
		#expect(page.evaluateScript("\(Self.clock).restore()").toBool())
		#expect(page.evaluateScript("nativeTimers.length").toInt32() == 1)
		#expect(page.evaluateScript("nativeTimers[0].delay").toInt32() == 60)
		#expect(page.evaluateScript("nativeFrames.length").toInt32() == 1)

		// After restoring, timers are real ones.
		page.evaluateScript("setTimeout(() => {}, 5)")
		#expect(page.evaluateScript("nativeTimers.length").toInt32() == 2)

		// Installing again arms the same clock from where time is.
		#expect(page.evaluateScript(PageRecordingClock.script).toBool())
		page.evaluateScript("setTimeout(() => log.push('armed'), 10)")
		#expect(page.evaluateScript("nativeTimers.length").toInt32() == 2)
		step(page, 10)
		#expect(page.evaluateScript("log.join()").toString() == "armed")
	}
}
