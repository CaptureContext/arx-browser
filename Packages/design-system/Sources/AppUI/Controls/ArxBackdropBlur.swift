import AppKit
import SwiftUI

/// A uniform blur of whatever the window draws under it, AppKit views included: a page's
/// Chromium or WebKit view, which SwiftUI's `blur` doesn't reach. The page behind an open Peek
/// is blurred with it (25 Nov 2026).
///
/// It's a backdrop layer with Core Animation's `gaussianBlur` filter, both private, as
/// ``ArxVariableBlur`` is. Where either is missing, as on a future macOS, it draws nothing and
/// the page stays sharp. It takes no clicks.
public struct ArxBackdropBlur: NSViewRepresentable {
	private let radius: CGFloat

	public init(radius: CGFloat) {
		self.radius = radius
	}

	public func makeNSView(context: Context) -> BlurView {
		BlurView(radius: radius)
	}

	public func updateNSView(
		_ view: BlurView,
		context: Context
	) {
		view.update(radius: radius)
	}

	public final class BlurView: NSView {
		private var radius: CGFloat
		private var filter: NSObject?

		fileprivate init(radius: CGFloat) {
			self.radius = radius
			super.init(frame: .zero)
			wantsLayer = true
		}

		@available(*, unavailable)
		public required init?(coder: NSCoder) {
			fatalError("init(coder:) is not supported")
		}

		fileprivate func update(radius: CGFloat) {
			guard radius != self.radius else { return }
			self.radius = radius
			filter?.setValue(radius, forKey: "inputRadius")
			if let filter { layer?.filters = [filter] }
		}

		public override func makeBackingLayer() -> CALayer {
			guard
				let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type,
				let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
				filterClass.responds(to: NSSelectorFromString("filterWithType:")),
				let filter = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?
					.takeUnretainedValue() as? NSObject
			else { return CALayer() }

			let layer = backdropClass.init()

			// A group of its own, so it captures the content under it (see ArxScrollPocketSeparator).
			layer.setValue("ArxBackdropBlur-\(UInt(bitPattern: ObjectIdentifier(self).hashValue))", forKey: "groupName")
			filter.setValue(radius, forKey: "inputRadius")
			filter.setValue(true, forKey: "inputNormalizeEdges")
			layer.filters = [filter]
			self.filter = filter
			return layer
		}

		public override func hitTest(_ point: NSPoint) -> NSView? { nil }

		public override func isAccessibilityElement() -> Bool { false }
	}
}
