import BrowserCore
import Observation
import SwiftUI

/// What the Library button shows of downloads while they run (DEV-1391): it turns into a downloads
/// button whose tile fills with water as they progress, lifts a little as another starts, and shows
/// a check as the last one finishes.
/// The app keeps it current from the download queue outside the store, so a transfer's progress
/// redraws only the button.
@MainActor
@Observable
public final class SidebarDownloadActivity {
	/// The downloads a window shows: its profile's, or a private window's transfers.
	public enum Scope: Hashable, Sendable {
		case profile(UUID)
		case privateTransfers
	}

	public struct Summary: Equatable, Sendable {
		/// Transfers running now, paused ones included.
		public var activeCount: Int

		/// The running transfers that are paused.
		public var pausedCount: Int

		/// Received over total bytes of the running transfers whose size is known, `0 ... 1`; nil
		/// while none has a known size.
		public var fraction: Double?

		/// Grows by one as each transfer starts.
		public var started: Int

		/// Grows by one as each transfer completes.
		public var finished: Int

		public init(
			activeCount: Int = 0,
			pausedCount: Int = 0,
			fraction: Double? = nil,
			started: Int = 0,
			finished: Int = 0
		) {
			self.activeCount = activeCount
			self.pausedCount = pausedCount
			self.fraction = fraction
			self.started = started
			self.finished = finished
		}
	}

	public private(set) var summaries: [Scope: Summary] = [:]

	public init() {}

	public func summary(for scope: Scope) -> Summary {
		summaries[scope] ?? .init()
	}

	public func update(_ summaries: [Scope: Summary]) {
		guard summaries != self.summaries else { return }
		self.summaries = summaries
	}
}

/// The last transfer's finish as the downloads button plays it: the tile fills with the downloads
/// symbol over it, then shows a check. Every finish plays it, a file that arrived at once too.
internal enum SidebarDownloadCompletion: Equatable, Sendable {
	case filling
	case check
}

/// The Library button's icon, or the downloads button that takes its place while downloads run:
/// water in a tile behind the downloads symbol, a lift as another transfer starts, and a full tile
/// with a check as the last one finishes.
internal struct SidebarDownloadIndicator<Icon: View>: View {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	private let summary: SidebarDownloadActivity.Summary
	private let completion: SidebarDownloadCompletion?
	private let icon: Icon

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var lift: Bool

	/// - Parameter completion: Where the last transfer's finish is, while the button plays it
	///   before the icon comes back.
	internal init(
		summary: SidebarDownloadActivity.Summary,
		completion: SidebarDownloadCompletion?,
		@ViewBuilder icon: () -> Icon
	) {
		self.summary = summary
		self.completion = completion
		self.icon = icon()
		self._lift = .init(initialValue: false)
	}

	internal var body: some View {
		ZStack {
			if let face = SidebarDownloadFace(summary: summary, completion: completion) {
				SidebarDownloadFaceView(face: face)
					.transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
			} else {
				icon
					.transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
			}
		}
		.frame(width: Metrics.tileSize, height: Metrics.tileSize)
		.scaleEffect(lift && !reduceMotion ? Metrics.liftScale : 1)
		.offset(y: lift && !reduceMotion ? -Metrics.liftOffset : 0)
		.animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.3, bounce: 0.25), value: isShowingDownloads)
		.onChange(of: summary.started) { old, new in
			guard new > old, summary.activeCount > 1 else { return }

			// The first transfer's water is its own start; later ones nudge the tile.
			started()
		}
		.accessibilityValue(accessibilityValue)
	}

	private var isShowingDownloads: Bool {
		SidebarDownloadFace(summary: summary, completion: completion) != nil
	}

	private var accessibilityValue: String {
		guard summary.activeCount > 0 else { return "" }
		guard let fraction = summary.fraction else { return String.localized(.appUI.downloads.indicatorActive) }

		return fraction.formatted(.percent.precision(.fractionLength(0)))
	}

	private func started() {
		guard !reduceMotion else { return }

		withAnimation(.spring(duration: 0.25, bounce: 0.4)) { lift = true }
		Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(220))
			withAnimation(.spring(duration: 0.35, bounce: 0.3)) { lift = false }
		}
	}
}

/// What the downloads button shows: how full its tile is, the water's mood and the symbol on top.
internal struct SidebarDownloadFace: Equatable {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	internal var level: Double
	internal var mood: DownloadProgressMood
	internal var symbol: String

	internal init(
		level: Double,
		mood: DownloadProgressMood,
		symbol: String
	) {
		self.level = level
		self.mood = mood
		self.symbol = symbol
	}

	/// Nil while nothing runs and no completion shows: the button is the Library's again.
	internal init?(
		summary: SidebarDownloadActivity.Summary,
		completion: SidebarDownloadCompletion?
	) {
		if summary.activeCount > 0 {
			let isPaused: Bool = summary.pausedCount >= summary.activeCount
			self.init(
				level: summary.fraction.map { max($0, Metrics.minimumLevel) } ?? Metrics.unknownLevel,
				mood: isPaused ? .paused : .running,
				symbol: isPaused ? "pause.circle" : BrowserCommand.downloads.symbol
			)
		} else {
			switch completion {
			case .filling: self.init(level: 1, mood: .running, symbol: BrowserCommand.downloads.symbol)
			case .check: self.init(level: 1, mood: .complete, symbol: "checkmark.circle")
			case nil: return nil
			}
		}
	}
}

/// The water tile and the symbol over it.
internal struct SidebarDownloadFaceView: View {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	private let face: SidebarDownloadFace

	/// A frame to draw instead of the moving water, for snapshots.
	private let stillFrame: DownloadWaterSimulation.Frame?

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		face: SidebarDownloadFace,
		stillFrame: DownloadWaterSimulation.Frame? = nil
	) {
		self.face = face
		self.stillFrame = stillFrame
	}

	internal var body: some View {
		ZStack {
			if let stillFrame {
				DownloadWaterSurface(frame: stillFrame, mood: face.mood)
					.clipShape(.rect(cornerRadius: Metrics.tileCornerRadius, style: .continuous))
			} else {
				DownloadWaterFill(level: face.level, mood: face.mood, cornerRadius: Metrics.tileCornerRadius)
			}
			Image(systemName: face.symbol)
				.font(.system(size: Metrics.symbolSize, weight: .medium))
				.foregroundStyle(BrowserTheme.text)
				.contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
				.animation(.snappy, value: face.symbol)
		}
	}
}
