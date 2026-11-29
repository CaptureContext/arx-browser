import BrowserCore
import Observation
import SwiftUI

/// What the Library button shows of downloads while they run (DEV-1391): a ring of their overall
/// progress around its icon, a small lift as one starts, and a check as the last one finishes.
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

		/// Received over total bytes of the running transfers whose size is known, `0 ... 1`; nil
		/// while none has a known size.
		public var fraction: Double?

		/// Grows by one as each transfer starts.
		public var started: Int

		/// Grows by one as each transfer completes.
		public var finished: Int

		public init(
			activeCount: Int = 0,
			fraction: Double? = nil,
			started: Int = 0,
			finished: Int = 0
		) {
			self.activeCount = activeCount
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

/// The ring, the lift and the check around the Library button's icon.
internal struct SidebarDownloadIndicator<Icon: View>: View {
	private let summary: SidebarDownloadActivity.Summary
	private let icon: Icon

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var lift: Bool = false

	@SwiftUI.State
	private var showsCheck: Bool = false

	@SwiftUI.State
	private var checkTask: Task<Void, Never>?

	private typealias Metrics = BrowserMetrics.DownloadIndicator

	internal init(
		summary: SidebarDownloadActivity.Summary,
		@ViewBuilder icon: () -> Icon
	) {
		self.summary = summary
		self.icon = icon()
	}

	internal var body: some View {
		icon
			.opacity(showsCheck ? 0 : 1)
			.overlay {
				if showsCheck {
					Image(systemName: "checkmark")
						.font(.system(size: Metrics.checkSize, weight: .semibold))
						.foregroundStyle(BrowserTheme.accent)
						.transition(.scale(scale: 0.6).combined(with: .opacity))
				}
			}
			.scaleEffect(lift && !reduceMotion ? Metrics.liftScale : 1)
			.offset(y: lift && !reduceMotion ? -Metrics.liftOffset : 0)
			.overlay { ring }
			.onChange(of: summary.started) { old, new in
				guard new > old else { return }
				started()
			}
			.onChange(of: summary.finished) { old, new in
				guard new > old, summary.activeCount == 0 else { return }
				finished()
			}
			.accessibilityValue(accessibilityValue)
	}

	@ViewBuilder
	private var ring: some View {
		let isActive = summary.activeCount > 0
		ZStack {
			Circle()
				.stroke(BrowserTheme.secondary.opacity(Metrics.trackOpacity), lineWidth: Metrics.lineWidth)
			if showsCheck {
				Circle().stroke(BrowserTheme.accent, lineWidth: Metrics.lineWidth)
			} else if let fraction = summary.fraction {
				Circle()
					.trim(from: 0, to: max(fraction, Metrics.minimumTrim))
					.stroke(BrowserTheme.accent, style: .init(lineWidth: Metrics.lineWidth, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.animation(.linear(duration: Metrics.progressEase), value: fraction)
			} else {
				SidebarDownloadSpinner(lineWidth: Metrics.lineWidth)
			}
		}
		.frame(width: Metrics.diameter, height: Metrics.diameter)
		.opacity(isActive || showsCheck ? 1 : 0)
		.animation(.easeOut(duration: 0.25), value: isActive)
		.allowsHitTesting(false)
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

	private func finished() {
		checkTask?.cancel()
		withAnimation(.spring(duration: 0.3, bounce: 0.3)) { showsCheck = true }
		checkTask = Task { @MainActor in
			try? await Task.sleep(for: Metrics.checkDuration)
			guard !Task.isCancelled else { return }
			withAnimation(.easeOut(duration: 0.3)) { showsCheck = false }
		}
	}
}

/// A quarter ring going round, while no running transfer knows its size.
private struct SidebarDownloadSpinner: View {
	let lineWidth: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	var body: some View {
		TimelineView(.animation(paused: reduceMotion)) { context in
			let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
			Circle()
				.trim(from: 0, to: 0.25)
				.stroke(BrowserTheme.accent, style: .init(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(turn * 360))
		}
	}
}
