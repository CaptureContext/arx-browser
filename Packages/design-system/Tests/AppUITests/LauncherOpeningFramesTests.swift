import AppKit
@testable import AppUI
import SwiftUI
import Testing

/// The launcher opens from its top edge (5 Dec): its search field never moves while the results
/// come out from under it, even when the results or the profile picker arrive a moment after
/// the field, in a window fitted to the bar as Little Arx fits its launcher.
@MainActor
@Suite(.serialized)
internal struct LauncherOpeningFramesTests {
	@Observable
	@MainActor
	fileprivate final class Model {
		var results: [CommandBarResult] = []
		var hasPicker = false
	}

	fileprivate struct Launcher: View {
		let model: Model
		let onHeight: (CGFloat) -> Void

		var body: some View {
			CommandBar(
				query: .constant(""),
				selectedID: .constant(nil),
				results: model.results,
				style: .launcher,
				profilePicker: model.hasPicker ? .init(title: "Personal", key: "⌘I", onToggle: {}) : nil,
				onSelect: { _ in },
				onDismiss: {}
			)
			.frame(width: BrowserMetrics.LittleArx.Launcher.width)
			.environment(\.commandBarIsStatic, true)
			.environment(\.commandBarEntrance, .revealed)
			.fixedSize(horizontal: false, vertical: true)
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
			.frame(maxHeight: .infinity, alignment: .top)
		}
	}

	private static let results: [CommandBarResult] = (0..<5).map { index in
		.init(
			id: "row-\(index)",
			title: "Result \(index)",
			subtitle: "https://example.com",
			actionTitle: "Open URL",
			symbol: "clock.arrow.circlepath"
		)
	}

	/// The first row of the window's picture that isn't clear, from its top.
	private static func topEdge(of view: NSView) -> Int? {
		guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
		view.cacheDisplay(in: view.bounds, to: bitmap)
		for y in 0..<bitmap.pixelsHigh {
			for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
				if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.2 { return y }
			}
		}
		return nil
	}

	/// What arrives a moment after the field: nothing, the results and the picker, or the results
	/// alone, as the launcher's recent pages do.
	internal enum Late: CaseIterable, Sendable {
		case nothing
		case everything
		case results
	}

	@Test(arguments: Late.allCases)
	internal func theFieldStaysAtTheTopWhileTheResultsComeOut(late: Late) async throws {
		let model = Model()
		model.hasPicker = late != .everything
		if late == .nothing { model.results = Self.results }
		let window = NSWindow(
			contentRect: .init(x: -6_000, y: -6_000, width: BrowserMetrics.LittleArx.Launcher.width, height: 138),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.backgroundColor = .clear
		window.isOpaque = false
		let top = window.frame.maxY
		let host = NSHostingView(rootView: Launcher(model: model) { [weak window] height in
			guard let window, height > 0 else { return }
			// As LittleArxPanel fits its launcher: the top edge stays.
			window.setFrame(.init(x: window.frame.minX, y: top - height, width: window.frame.width, height: height), display: true)
		})
		host.sizingOptions = []
		window.contentView = host
		window.orderFrontRegardless()

		var edges: [Int] = []
		for step in 0..<40 {
			if late != .nothing, step == 6 {
				model.results = Self.results
				model.hasPicker = true
			}
			try await Task.sleep(for: .milliseconds(16))
			if let edge = Self.topEdge(of: host) { edges.append(edge) }
		}
		window.close()

		// The bar's top stays where it was first drawn, a few points of bezel at most.
		let first = try #require(edges.first)
		#expect(edges.allSatisfy { abs($0 - first) <= 4 }, "the bar's top moved: \(edges)")
	}
}
