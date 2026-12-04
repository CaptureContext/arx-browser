@testable import AppUI
import Foundation
import SwiftUI
import Testing

/// The downloads button that takes the Library button's place while downloads run, and a
/// download row's ring.
@MainActor
internal struct SidebarDownloadWaterTests {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	@Test
	internal func theLibraryIconShowsWhileNothingRuns() {
		#expect(SidebarDownloadFace(summary: .init(), showsCompletion: false) == nil)
		#expect(SidebarDownloadFace(summary: .init(finished: 3), showsCompletion: false) == nil)
	}

	@Test
	internal func aRunningTransferFillsTheTileAndAJustStartedOneShowsALittle() throws {
		let running = try #require(SidebarDownloadFace(summary: .init(activeCount: 1, fraction: 0.6), showsCompletion: false))
		#expect(running == .init(level: 0.6, mood: .running, symbol: "arrow.down.circle"))

		let started = try #require(SidebarDownloadFace(summary: .init(activeCount: 1, fraction: 0), showsCompletion: false))
		#expect(started.level == Metrics.minimumLevel)

		let unknown = try #require(SidebarDownloadFace(summary: .init(activeCount: 1), showsCompletion: false))
		#expect(unknown.level == Metrics.unknownLevel)
	}

	@Test
	internal func theTileGreysOnlyWhileEveryTransferIsPaused() throws {
		let all = try #require(
			SidebarDownloadFace(summary: .init(activeCount: 2, pausedCount: 2, fraction: 0.3), showsCompletion: false)
		)
		#expect(all.mood == .paused)
		#expect(all.symbol == "pause.circle")

		let some = try #require(
			SidebarDownloadFace(summary: .init(activeCount: 2, pausedCount: 1, fraction: 0.3), showsCompletion: false)
		)
		#expect(some.mood == .running)
	}

	@Test
	internal func theLastFinishFillsTheTileWithACheck() {
		let done = SidebarDownloadFace(summary: .init(finished: 1), showsCompletion: true)
		#expect(done == .init(level: 1, mood: .complete, symbol: "checkmark.circle"))
	}

	@Test
	internal func aRowRingFollowsItsTransfer() {
		#expect(DownloadRowRing(phase: DownloadRowPhase.running(0.4), showsDone: false) == .init(fraction: 0.4, mood: .running, badge: nil))
		#expect(DownloadRowRing(phase: DownloadRowPhase.running(nil), showsDone: false) == .init(fraction: nil, mood: .running, badge: nil))
		#expect(DownloadRowRing(phase: DownloadRowPhase.paused(0.4), showsDone: false) == .init(fraction: 0.4, mood: .paused, badge: .pause))
		#expect(DownloadRowRing(phase: DownloadRowPhase.complete, showsDone: true) == .init(fraction: 1, mood: .complete, badge: .check))

		// An old finished download, or a cancelled one, keeps its plain icon.
		#expect(DownloadRowRing(phase: DownloadRowPhase.complete, showsDone: false) == nil)
		#expect(DownloadRowRing(phase: DownloadRowPhase.idle, showsDone: false) == nil)
	}

	@Test
	internal func theWaterSettlesOnItsTarget() {
		let simulation = DownloadWaterSimulation()
		var date: Date = .init(timeIntervalSinceReferenceDate: 0)
		var frame = simulation.advance(to: date, target: 0.5, mood: .running, reduceMotion: false)
		for _ in 0..<180 {
			date += 1 / 60
			frame = simulation.advance(to: date, target: 0.5, mood: .running, reduceMotion: false)
		}
		#expect(abs(frame.level - 0.5) < 0.01)
		#expect(frame.opacity > 0.99)
		#expect(frame.bubbles > 0.9)
	}

	@Test
	internal func reduceMotionKeepsTheWaterFlatAndStill() {
		let simulation = DownloadWaterSimulation()
		var date: Date = .init(timeIntervalSinceReferenceDate: 0)
		var frame = simulation.advance(to: date, target: 0.2, mood: .running, reduceMotion: true)
		for step in 0..<120 {
			date += 1 / 12
			frame = simulation.advance(to: date, target: step < 60 ? 0.2 : 0.7, mood: .running, reduceMotion: true)
		}
		#expect(frame.amplitude == 0)
		#expect(frame.bubbles == 0)
		#expect(frame.phase == 0)
		#expect(abs(frame.level - 0.7) < 0.01)
	}
}
