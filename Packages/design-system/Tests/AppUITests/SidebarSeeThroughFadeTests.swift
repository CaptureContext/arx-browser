import AppKit
@testable import AppUI
import SwiftUI
import Testing

/// Over see-through chrome the sidebar's rows fade only where they are under its header
/// (DEV-1404). A list with a header as the sidebar's, a safe-area inset of the scroll view, is
/// drawn offscreen and read back, so the fade is measured where it lands on the scroll view and
/// not from its stops alone.
@MainActor
@Suite(.renderTurn)
internal struct SidebarSeeThroughFadeTests {
	private static let size: CGSize = .init(width: 200, height: 400)
	private static let headerHeight: CGFloat = 100

	/// At rest nothing is under the header. Rows run on below the list's bottom, so that edge
	/// is at full strength and takes its ramp, no more.
	@Test
	internal func atRestRowsFadeOnlyOverTheBottomRamp() throws {
		let list = try FadedList(scrolledBy: 0)
		defer { list.close() }

		#expect(list.edges.header == 0)
		#expect(list.edges.footer == 1)
		let rampTop: CGFloat = Self.size.height - SidebarScrollEdgeMetrics.ramp
		for y: CGFloat in [Self.headerHeight + 2, Self.headerHeight + 40, rampTop - 2] {
			#expect(try list.opacity(atY: y) > 0.98, "y \(y)")
		}
		#expect(try list.opacity(atY: Self.size.height - 2) < 0.1)
	}

	/// The scroll of the report: a small pull that brings the header's edge to full strength.
	@Test
	internal func aScrollFadesRowsOnlyUnderTheHeaderAndItsRamp() throws {
		let list = try FadedList(scrolledBy: 24)
		defer { list.close() }

		#expect(list.edges.header == 1)
		let ramp: CGFloat = SidebarScrollEdgeMetrics.ramp

		// Under the header rows are hidden, up to the scroll view's top.
		#expect(try list.opacity(atY: 2) < 0.02)
		#expect(try list.opacity(atY: Self.headerHeight - 2) < 0.02)

		// Below it they come back over the ramp, and nothing further down is faded.
		let middle: Double = try list.opacity(atY: Self.headerHeight + ramp / 2)
		#expect(middle > 0.2 && middle < 0.8)
		for y: CGFloat in [Self.headerHeight + ramp + 2, Self.headerHeight * 2, 300] {
			#expect(try list.opacity(atY: y) > 0.98, "y \(y)")
		}
	}

	/// A list of one red sheet under a clear header, over nothing, so a point's alpha is how much
	/// of the rows the fade lets through there.
	@MainActor
	private struct FadedList {
		internal let edges: SidebarScrollEdges
		private let window: NSWindow
		private let bitmap: NSBitmapImageRep

		internal init(scrolledBy offset: CGFloat) throws {
			let edges = SidebarScrollEdges()
			let size: CGSize = SidebarSeeThroughFadeTests.size
			let view = ScrollView {
				Color.red.frame(height: 2_000)
			}
			.scrollClipDisabled()
			.modifier(SidebarScrollEdgeTracking(edges: edges, isSeeThrough: true))
			.safeAreaInset(edge: .top, spacing: 0) {
				Color.clear.frame(height: SidebarSeeThroughFadeTests.headerHeight)
			}
			.frame(width: size.width, height: size.height)

			let window = NSWindow(
				contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
				styleMask: [.borderless],
				backing: .buffered,
				defer: false
			)
			window.isReleasedWhenClosed = false
			window.isOpaque = false
			window.backgroundColor = .clear
			let host = NSHostingView(rootView: view)
			host.safeAreaRegions = []
			host.frame = .init(origin: .zero, size: size)
			window.contentView = host
			SidebarChromeSnapshot.settle(host)
			if offset != 0 {
				try SidebarChromeSnapshot.scrollRows(in: host, by: offset)
			}

			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			self.edges = edges
			self.window = window
			self.bitmap = bitmap
		}

		/// The rows' opacity `y` points below the scroll view's top.
		internal func opacity(atY y: CGFloat) throws -> Double {
			let scale: CGFloat = CGFloat(bitmap.pixelsHigh) / SidebarSeeThroughFadeTests.size.height
			let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: Int(y * scale)))
			return Double(color.alphaComponent)
		}

		internal func close() {
			window.close()
		}
	}
}
