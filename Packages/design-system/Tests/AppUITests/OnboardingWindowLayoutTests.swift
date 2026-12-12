import AppKit
import SwiftUI
import Testing

@testable import AppUI

/// Production keeps the native close button over the onboarding background.
/// A borderless snapshot misses AppKit's inset above the SwiftUI root.
@MainActor
@Suite(.renderTurn)
internal struct OnboardingWindowLayoutTests {
	@Test(arguments: [CGSize(width: 760, height: 540), CGSize(width: 1200, height: 800)])
	internal func titleBarAndBackdropFitInsideThePageClip(size: CGSize) throws {
		let window = OnboardingWindow(size: size)
		defer { window.close() }

		let frames = Frames()
		let root = Color.clear
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background(OnboardingBackground())
			.overlay(alignment: .top) {
				OnboardingTopBar(welcome: false)
					.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.bar = $0 }
					.ignoresSafeArea(edges: .top)
			}
			.clipped()
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.clip = $0 }

		let host = OnboardingWindow.hostingView(for: root)
		window.contentView = host
		for _ in 0..<6 {
			host.layoutSubtreeIfNeeded()
			if frames.clip != nil, frames.bar != nil { break }
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}

		let clip = try #require(frames.clip)
		let bar = try #require(frames.bar)
		#expect(host.safeAreaInsets.top > 0)
		#expect(clip == CGRect(origin: .zero, size: size))
		#expect(bar.minY == 0)
		#expect(bar.height == OnboardingPageMetrics.top)
		#expect(clip.contains(bar))
	}

	private final class Frames {
		internal var bar: CGRect?
		internal var clip: CGRect?
	}
}
