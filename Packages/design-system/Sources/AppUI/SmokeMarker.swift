import AppKit
import SwiftUI

extension View {
	/// Puts an empty AppKit view named `identifier` behind this view in debug builds, so a smoke
	/// finds where it is in the window from the view tree. Accessibility can't tell it: SwiftUI
	/// builds a view's accessibility elements only while an assistive client is asking the app.
	/// The marker takes no clicks, and release builds add nothing.
	public func smokeMarker(_ identifier: String) -> some View {
		#if DEBUG
		background(SmokeMarker(identifier: identifier))
		#else
		self
		#endif
	}
}

#if DEBUG
private struct SmokeMarker: NSViewRepresentable {
	fileprivate let identifier: String

	fileprivate func makeNSView(context: Context) -> MarkerView {
		let view = MarkerView()
		view.identifier = .init(identifier)
		return view
	}

	fileprivate func updateNSView(
		_ view: MarkerView,
		context: Context
	) {
		view.identifier = .init(identifier)
	}

	fileprivate final class MarkerView: NSView {
		fileprivate override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}
#endif
