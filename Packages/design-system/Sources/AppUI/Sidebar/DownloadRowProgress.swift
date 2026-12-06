import SwiftUI

/// What a download row's transfer is doing.
public enum DownloadRowPhase: Equatable, Sendable {
	/// Running, with its fraction, or nil while its size is unknown.
	case running(Double?)
	case paused(Double?)
	case complete

	/// Cancelled, interrupted, or anything else that shows the plain icon.
	case idle
}

/// A download row's file icon, which shrinks into a ring of the transfer's progress while it runs
/// (taken from Chrome's download ring). A paused transfer greys its ring and shows a pause badge;
/// one that finishes fills its ring and shows a check for a moment before the plain icon comes back.
public struct DownloadRowProgress<Icon: View>: View {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	private let phase: DownloadRowPhase
	private let icon: Icon

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var showsDone: Bool

	public init(
		phase: DownloadRowPhase,
		@ViewBuilder icon: () -> Icon
	) {
		self.phase = phase
		self.icon = icon()
		self._showsDone = .init(initialValue: false)
	}

	public var body: some View {
		let ring: DownloadRowRing? = DownloadRowRing(phase: phase, showsDone: showsDone)
		ZStack {
			icon
				.frame(
					width: ring == nil ? Metrics.ringDiameter : Metrics.ringIconSize,
					height: ring == nil ? Metrics.ringDiameter : Metrics.ringIconSize
				)
			if let ring {
				DownloadRowRingView(ring: ring)
					.transition(.opacity)
			}
		}
		.frame(width: Metrics.ringDiameter, height: Metrics.ringDiameter)
		.animation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.3), value: ring == nil)
		.task(id: showsDone) {
			guard showsDone else { return }

			try? await Task.sleep(for: Metrics.rowDoneDuration)
			guard !Task.isCancelled else { return }

			showsDone = false
		}
		// Only a transfer seen running gets the check: a row of an old download stays plain.
		.onChange(of: phase) { old, new in
			switch (old, new) {
			case (.running, .complete), (.paused, .complete):
				showsDone = true
			case (_, .running), (_, .paused):
				showsDone = false
			default:
				break
			}
		}
	}
}

/// How a row's ring looks for a phase; nil shows the plain icon.
internal struct DownloadRowRing: Equatable {
	internal enum Badge: Equatable {
		case pause
		case check
	}

	/// Nil while the size is unknown: a quarter ring goes round instead.
	internal var fraction: Double?
	internal var mood: DownloadProgressMood
	internal var badge: Badge?

	internal init(
		fraction: Double?,
		mood: DownloadProgressMood,
		badge: Badge?
	) {
		self.fraction = fraction
		self.mood = mood
		self.badge = badge
	}

	internal init?(
		phase: DownloadRowPhase,
		showsDone: Bool
	) {
		switch phase {
		case let .running(fraction):
			self.init(fraction: fraction, mood: .running, badge: nil)
		case let .paused(fraction):
			self.init(fraction: fraction ?? 0, mood: .paused, badge: .pause)
		case .complete where showsDone:
			self.init(fraction: 1, mood: .complete, badge: .check)
		case .complete, .idle:
			return nil
		}
	}
}

internal struct DownloadRowRingView: View {
	private typealias Metrics = BrowserMetrics.DownloadIndicator

	private let ring: DownloadRowRing

	internal init(ring: DownloadRowRing) {
		self.ring = ring
	}

	internal var body: some View {
		ZStack {
			Circle()
				.stroke(BrowserTheme.secondary.opacity(Metrics.trackOpacity), lineWidth: Metrics.ringLineWidth)
			if let fraction = ring.fraction {
				Circle()
					.trim(from: 0, to: max(fraction, Metrics.minimumTrim))
					.stroke(tint, style: .init(lineWidth: Metrics.ringLineWidth, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.animation(.linear(duration: Metrics.progressEase), value: fraction)
			} else {
				DownloadRingSpinner(lineWidth: Metrics.ringLineWidth)
			}
		}
		.overlay(alignment: .bottomTrailing) {
			if let badge = ring.badge {
				Circle()
					.fill(tint)
					.frame(width: Metrics.badgeSize, height: Metrics.badgeSize)
					.overlay {
						Image(systemName: badge == .pause ? "pause.fill" : "checkmark")
							.font(.system(size: Metrics.badgeSymbolSize, weight: .bold))
							.foregroundStyle(BrowserTheme.onAccent)
					}
					.offset(x: 2, y: 2)
					.transition(.scale(scale: 0.5).combined(with: .opacity))
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private var tint: AnyShapeStyle {
		ring.mood == .paused ? AnyShapeStyle(BrowserTheme.secondary) : AnyShapeStyle(BrowserTheme.accent)
	}
}

/// A quarter ring going round, while a running transfer doesn't know its size. Reduce Motion
/// holds it still.
private struct DownloadRingSpinner: View {
	private let lineWidth: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(lineWidth: CGFloat) {
		self.lineWidth = lineWidth
	}

	internal var body: some View {
		TimelineView(.animation(paused: reduceMotion)) { context in
			let turn: Double = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
			Circle()
				.trim(from: 0, to: 0.25)
				.stroke(BrowserTheme.accent, style: .init(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(turn * 360))
		}
	}
}
