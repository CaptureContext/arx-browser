import Foundation

/// The clock a frame-by-frame recording runs a page on (DEV-870).
///
/// Chromium's virtual time (`Emulation.setVirtualTimePolicy`) can't do this in full Chromium: once
/// a renderer has it, it can't be turned off again; it belongs to the renderer process, so it
/// stops the timers of every page that shares it; and it doesn't move the animation clock, which
/// takes its time from the compositor's frames, so CSS transitions and Web Animations keep wall
/// time. `HeadlessExperimental.beginFrame`, which drives those frames, exists only in the headless
/// shell. So the engine installs this script in the page's main world through Arx's own DevTools
/// session (`Runtime.evaluate`, which the page's Content Security Policy doesn't apply to), and
/// steps it before each frame. Engine README: "Recording frame by frame".
///
/// While it runs, the main frame's `performance.now()`, `Date`, timers and animation frames run on
/// a clock that moves only in `step(ms)`; CSS animations and transitions and Web Animations on the
/// document timeline are paused and sought to the clock; playing media is paused and sought too.
/// `restore()` gives the page real time back: time goes on from where the clock left it, so it
/// never runs backwards; waiting timers and animation frames move to the real ones, and what it
/// paused plays again. Not covered: timers set before it was installed, workers, iframes, and
/// animations on scroll and view timelines.
public enum PageRecordingClock {
	/// The property the engine steps and restores: `globalThis[Symbol.for("arx.recordingClock")]`.
	public static let symbol: String = "arx.recordingClock"

	/// The most timer callbacks one step runs, so a page that keeps setting zero-delay timers can't
	/// hold a frame forever.
	public static let maximumTimersPerStep: Int = 10_000

	/// Evaluates to `true` once the clock is installed, or armed again on a page it was installed
	/// in before.
	public static let script: String = #"""
	(() => {
		"use strict";
		const key = Symbol.for("arx.recordingClock");
		if (globalThis[key]) return globalThis[key].arm();

		const realPerformanceNow = performance.now.bind(performance);
		const RealDate = Date;
		const realEpochNow = Date.now;
		const real = {
			setTimeout: globalThis.setTimeout.bind(globalThis),
			setInterval: globalThis.setInterval.bind(globalThis),
			clearTimeout: globalThis.clearTimeout.bind(globalThis),
			clearInterval: globalThis.clearInterval.bind(globalThis),
			requestAnimationFrame: globalThis.requestAnimationFrame
				? globalThis.requestAnimationFrame.bind(globalThis) : null,
			cancelAnimationFrame: globalThis.cancelAnimationFrame
				? globalThis.cancelAnimationFrame.bind(globalThis) : null,
		};
		const epochAtStart = realEpochNow();
		const performanceAtStart = realPerformanceNow();

		// While active, `now` is the page's time; afterwards real time plus `offset`, so time
		// goes on from where the clock left it.
		let active = true;
		let now = performanceAtStart;
		let offset = 0;
		let nextID = 0x40000000;
		let sequence = 0;
		const timers = new Map();
		const frames = new Map();
		// Virtual IDs moved to real timers and frames by restore().
		const moved = new Map();
		const animations = new WeakMap();
		const pausedAnimations = new Set();
		const pausedMedia = new Map();

		const currentTime = () => active ? now : realPerformanceNow() + offset;
		const epochNow = () => Math.floor(epochAtStart + (currentTime() - performanceAtStart));
		const report = error => real.setTimeout(() => { throw error; }, 0);
		const callable = (handler) => typeof handler === "function"
			? handler : () => (0, eval)(String(handler));

		performance.now = function now() { return currentTime(); };

		function ClockDate(...values) {
			if (!new.target) return new RealDate(epochNow()).toString();
			return values.length ? new RealDate(...values) : new RealDate(epochNow());
		}
		ClockDate.prototype = RealDate.prototype;
		ClockDate.now = epochNow;
		ClockDate.parse = RealDate.parse;
		ClockDate.UTC = RealDate.UTC;
		globalThis.Date = ClockDate;

		function schedule(handler, delay, values, repeats) {
			const wait = Math.max(0, Number(delay) || 0);
			if (!active) {
				return repeats
					? real.setInterval(handler, delay, ...values)
					: real.setTimeout(handler, delay, ...values);
			}
			const id = nextID++;
			timers.set(id, {
				run: callable(handler),
				values,
				at: now + wait,
				interval: repeats ? Math.max(1, wait) : null,
				order: sequence++,
			});
			return id;
		}
		function cancel(id, realCancel) {
			if (timers.delete(id)) return;
			if (moved.has(id)) { realCancel(moved.get(id)); moved.delete(id); return; }
			realCancel(id);
		}
		globalThis.setTimeout = (handler, delay, ...values) => schedule(handler, delay, values, false);
		globalThis.setInterval = (handler, delay, ...values) => schedule(handler, delay, values, true);
		globalThis.clearTimeout = id => cancel(id, real.clearTimeout);
		globalThis.clearInterval = id => cancel(id, real.clearInterval);
		if (real.requestAnimationFrame) {
			globalThis.requestAnimationFrame = callback => {
				if (!active) return real.requestAnimationFrame(callback);
				const id = nextID++;
				frames.set(id, callback);
				return id;
			};
			globalThis.cancelAnimationFrame = id => {
				if (frames.delete(id)) return;
				if (moved.has(id)) { real.cancelAnimationFrame(moved.get(id)); moved.delete(id); return; }
				real.cancelAnimationFrame(id);
			};
		}

		function runTimers(target) {
			for (let runs = 0; runs < __MAXIMUM_TIMERS__; runs++) {
				let due = null;
				let dueID = 0;
				for (const [id, timer] of timers) {
					if (timer.at > target) continue;
					if (!due || timer.at < due.at || (timer.at === due.at && timer.order < due.order)) {
						due = timer;
						dueID = id;
					}
				}
				if (!due) return;
				now = Math.max(now, due.at);
				if (due.interval === null) {
					timers.delete(dueID);
				} else {
					due.at += due.interval;
					due.order = sequence++;
				}
				try { due.run(...due.values); } catch (error) { report(error); }
			}
		}

		function runFrames() {
			const callbacks = Array.from(frames.values());
			frames.clear();
			for (const callback of callbacks) {
				try { callback(now); } catch (error) { report(error); }
			}
		}

		// Animations on the document timeline that were running when first seen are paused and
		// sought; ones the page paused itself are left alone.
		function seekAnimations() {
			let list = [];
			try { list = document.getAnimations(); } catch (error) { return; }
			for (const animation of list) {
				let state = animations.get(animation);
				if (!state) {
					const controllable = animation.timeline === document.timeline
						&& (animation.playState === "running" || animation.pending);
					state = controllable
						? { start: now, base: Number(animation.currentTime) || 0 }
						: { ignored: true };
					animations.set(animation, state);
					if (state.ignored) continue;
					animation.pause();
					pausedAnimations.add(animation);
				}
				if (state.ignored) continue;
				// The page played it again: it goes on from where it is.
				if (animation.playState !== "paused") {
					state.base = Number(animation.currentTime) || 0;
					state.start = now;
					animation.pause();
					pausedAnimations.add(animation);
				}
				try {
					animation.currentTime = state.base + (now - state.start) * animation.playbackRate;
				} catch (error) {}
			}
		}

		function seekMedia() {
			let elements = [];
			try { elements = document.querySelectorAll("video, audio"); } catch (error) { return; }
			for (const element of elements) {
				let state = pausedMedia.get(element);
				if (!state) {
					if (element.paused || element.ended) continue;
					state = { start: now, base: element.currentTime };
					pausedMedia.set(element, state);
					element.pause();
				}
				try {
					element.currentTime = state.base + (now - state.start) / 1000 * element.playbackRate;
				} catch (error) {}
			}
		}

		const clock = {
			step(milliseconds) {
				if (!active) return false;
				const target = now + Math.max(0, Number(milliseconds) || 0);
				runTimers(target);
				now = target;
				runFrames();
				seekAnimations();
				seekMedia();
				return true;
			},
			restore() {
				if (!active) return true;
				offset = now - realPerformanceNow();
				active = false;
				for (const [id, timer] of timers) {
					const wait = Math.max(0, timer.at - now);
					moved.set(id, timer.interval === null
						? real.setTimeout(() => { moved.delete(id); timer.run(...timer.values); }, wait)
						: real.setInterval(() => timer.run(...timer.values), timer.interval));
				}
				timers.clear();
				if (real.requestAnimationFrame) {
					for (const [id, callback] of frames) {
						moved.set(id, real.requestAnimationFrame(time => { moved.delete(id); callback(time); }));
					}
				}
				frames.clear();
				for (const animation of pausedAnimations) {
					try { if (animation.playState === "paused") animation.play(); } catch (error) {}
				}
				pausedAnimations.clear();
				for (const element of pausedMedia.keys()) {
					try { element.play().catch(() => {}); } catch (error) {}
				}
				pausedMedia.clear();
				return true;
			},
			arm() {
				if (active) return true;
				now = realPerformanceNow() + offset;
				active = true;
				return true;
			},
		};
		Object.defineProperty(globalThis, key, { value: clock, configurable: false, enumerable: false });
		return true;
	})()
	"""#.replacingOccurrences(of: "__MAXIMUM_TIMERS__", with: String(maximumTimersPerStep))
}
