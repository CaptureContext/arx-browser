import AppKit
import AppUI
import SwiftUI
import Testing

@testable import AppFeature

/// Little Arx's launcher opens from its top edge (5 Dec): measured in the real panel, fitted and
/// shown as the app does, the search field's place on screen never moves while the results come
/// out, even when they arrive a moment after the field.
@MainActor
@Suite(.serialized)
internal struct LauncherPanelOpeningTests {
	@Observable
	@MainActor
	fileprivate final class Model {
		var results: [CommandBarResult] = []
	}

	/// The launcher as LittleArxView lays it out.
	fileprivate struct Launcher: View {
		let model: Model
		let onHeight: (CGFloat) -> Void

		var body: some View {
			Group {
				CommandBar(
					query: .constant(""),
					selectedID: .constant(nil),
					results: model.results,
					style: .launcher,
					profilePicker: .init(title: "Personal", key: "⌘I", onToggle: {}),
					onSelect: { _ in },
					onDismiss: {}
				)
				.environment(\.commandBarIsStatic, true)
				.mask { Rectangle().padding(-BrowserMetrics.LittleArx.Launcher.panelPadding) }
				.padding(BrowserMetrics.LittleArx.Launcher.panelPadding)
				.background(Color.black.opacity(0.001))
				.fixedSize(horizontal: false, vertical: true)
				.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
				.frame(maxHeight: .infinity, alignment: .top)
			}
			.ignoresSafeArea()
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

	/// The first row of the view's picture that isn't clear, in points from its top.
	private static func topEdge(of view: NSView) -> CGFloat? {
		guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
		view.cacheDisplay(in: view.bounds, to: bitmap)
		let scale = CGFloat(bitmap.pixelsHigh) / max(view.bounds.height, 1)
		for y in 0..<bitmap.pixelsHigh {
			for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
				if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.2 { return CGFloat(y) / scale }
			}
		}
		return nil
	}

	@Test(arguments: [false, true])
	internal func theFieldStaysPutWhileTheResultsComeOut(lateResults: Bool) async throws {
		let model = Model()
		if !lateResults { model.results = Self.results }
		let panel = LittleArxPanel(commandOnly: true, launcherPosition: .topRight)
		panel.alphaValue = 0
		panel.contentView = BrowserHostingView(
			rootView: LittleArxLauncherEntranceReader(
				entrance: panel.launcherEntrance,
				content: Launcher(model: model) { [weak panel] in panel?.fitCommandBar(height: $0) }
			),
			minimumSize: panel.minimumBrowserContentSize
		)
		panel.present { [weak panel] in panel?.orderFrontRegardless() }

		var tops: [CGFloat] = []
		var log: [String] = []
		for step in 0..<40 {
			if lateResults, step == 8 { model.results = Self.results }
			try await Task.sleep(for: .milliseconds(16))
			guard panel.isVisible, let view = panel.contentView, let edge = Self.topEdge(of: view) else { continue }
			let top = panel.frame.maxY - edge
			tops.append(top)
			log.append("\(step): frame \(panel.frame) edge \(edge)")
		}
		panel.close()

		let first = try #require(tops.first)
		#expect(tops.allSatisfy { abs($0 - first) <= 2 }, "the field moved:\n\(log.joined(separator: "\n"))")
	}
}
