import AppKit
@testable import AppUI
import SwiftUI
import Testing

/// Where a header bar puts Back and Close (Max, 29 Nov 2026; `.agents/DESIGN.md` › Headers): Back
/// first on the leading edge, Close last on the trailing edge and on its own, a full bar gap after
/// the trailing controls' group rather than inside it, and both keeping their size while the
/// title truncates.
@MainActor
@Suite(.renderTurn)
internal struct ArxHeaderBarLayoutTests {
	private static let side = ArxHeaderBarMetrics.controlHeight
	private static let inset = ArxHeaderBarMetrics.horizontalPadding
	private static let gap = ArxHeaderBarMetrics.spacing

	@Test
	internal func closeIsLastAndOutsideTheTrailingGroup() throws {
		let bar = try Host(width: 760) {
			ArxHeaderBar(title: "Extensions", subtitle: "Work", close: {}) {
				ArxIconActionGroup([
					ArxIconAction("Load Unpacked", systemImage: "folder.badge.plus") {},
					ArxIconAction("Refresh", systemImage: "arrow.clockwise") {},
				])
			}
		}
		defer { bar.close() }

		let title = try #require(bar.frames[.title])
		let controls = try #require(bar.frames[.controls])
		let close = try #require(bar.frames[.close])
		#expect(bar.frames[.back] == nil)
		#expect(abs(title.minX - Self.inset) <= 0.5)
		#expect(abs(close.minX - controls.maxX - Self.gap) <= 0.5)
		#expect(abs(bar.width - Self.inset - close.maxX) <= 0.5)
		#expect(close.width == Self.side)
	}

	@Test
	internal func closeEndsABarWithNoControlsOfItsOwn() throws {
		let bar = try Host(width: 520) {
			ArxHeaderBar(
				icon: ArxHeaderBarIcon(systemImage: "gearshape.fill", tint: .gray),
				title: "Preview Settings",
				subtitle: "General",
				close: {}
			)
		}
		defer { bar.close() }

		let title = try #require(bar.frames[.title])
		let close = try #require(bar.frames[.close])
		#expect(bar.frames[.controls] == nil)
		#expect(abs(title.minX - Self.inset) <= 0.5)
		#expect(title.maxX <= close.minX - Self.gap + 0.5)
		#expect(abs(bar.width - Self.inset - close.maxX) <= 0.5)
	}

	@Test
	internal func backLeadsAndCloseIsAbsent() throws {
		let bar = try Host(width: 520) {
			ArxHeaderBar(back: {}, title: "AI Commands", subtitle: "Assistant") {
				Button("Add") {}
					.buttonStyle(.arxRaised(.capsule))
			}
		}
		defer { bar.close() }

		let back = try #require(bar.frames[.back])
		let title = try #require(bar.frames[.title])
		let controls = try #require(bar.frames[.controls])
		#expect(bar.frames[.close] == nil)
		#expect(abs(back.minX - Self.inset) <= 0.5)
		#expect(abs(title.minX - back.maxX - Self.gap) <= 0.5)
		#expect(abs(bar.width - Self.inset - controls.maxX) <= 0.5)
	}

	/// Too narrow for everything: the title truncates, and the controls and Close keep their size.
	@Test
	internal func aNarrowBarKeepsCloseWhole() throws {
		let bar = try Host(width: 300) {
			ArxHeaderBar(title: "A Very Long Modal Title That Cannot Fit", subtitle: "Profiles › Work", close: {}) {
				Button("Import") {}
					.buttonStyle(.arxRaised(.capsule))
			}
		}
		defer { bar.close() }

		let title = try #require(bar.frames[.title])
		let controls = try #require(bar.frames[.controls])
		let close = try #require(bar.frames[.close])
		#expect(close.width == Self.side)
		#expect(abs(bar.width - Self.inset - close.maxX) <= 0.5)
		#expect(abs(close.minX - controls.maxX - Self.gap) <= 0.5)
		#expect(title.maxX <= controls.minX - Self.gap + 0.5)
	}
}

/// A bar in an offscreen window, with each slot's frame from the bar's top-left corner.
@MainActor
private final class Host {
	private let window: NSWindow
	private let box: Box
	internal let width: CGFloat

	internal var frames: [ArxHeaderBarSlot: CGRect] {
		box.frames
	}

	internal init(
		width: CGFloat,
		@ViewBuilder bar: () -> some View
	) throws {
		let box = Box()
		self.box = box
		self.width = width
		let content = bar()
			.frame(width: width)
			.environment(\.arxHeaderBarSlotFrame) { slot, frame in box.frames[slot] = frame }
		self.window = NSWindow(
			contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: ArxHeaderBarMetrics.height),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = NSHostingView(rootView: content)
		window.orderFrontRegardless()
		for _ in 0..<6 {
			window.contentView?.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.03))
		}
	}

	internal func close() {
		window.close()
	}

	@MainActor
	private final class Box {
		internal var frames: [ArxHeaderBarSlot: CGRect] = [:]
	}
}
