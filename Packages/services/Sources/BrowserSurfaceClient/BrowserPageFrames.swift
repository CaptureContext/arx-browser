import AppKit
import BrowserCore
import QuartzCore

/// What a page's view draws, read from its layers, so a host can tell whether a page that came
/// into a window has drawn there yet.
///
/// A Chromium page that leaves its window gives up its compositor. Back in one, Chromium makes a
/// new compositor with a new Core Animation context (`BrowserCompositorMac::TransitionToState`),
/// while the page's view still holds a `CALayerHost` for the old context, which draws nothing:
/// the page shows only its background until the new compositor's first frame puts a
/// `CALayerHost` for the new context in its place (`DisplayCALayerTree::GotCALayerFrame`).
/// Software compositing draws into a layer's `contents` instead. So a page has drawn since it
/// came in once its signature holds something it didn't hold when it left.
///
/// That first frame may still be only the page's background, when Chromium dropped the page's
/// last frame while it was hidden and the page has to draw a new one: only the engine can tell
/// (see this target's README).
/// Whether changing a pane's page keeps the old page on screen until the new one has drawn
/// (`ARX_PAGE_SWAP_HOLD`, off by default until Max has tried it, 29 Nov 2026). On, a host keeps
/// its old page over the new one, the viewer's first pane keeps its host from space to space, and
/// the stage shows a landing space's page only once it has drawn. Off, each does as before.
public enum BrowserPageSwap {
	public static let featureFlag: String = FeatureFlag.pageSwapHold.name

	/// Read once, at launch, through the `FeatureFlag` registry.
	public static let isEnabled: Bool = FeatureFlag.pageSwapHold.isOn()
}

@MainActor
public enum BrowserPageFrames {
	/// How often a host looks: about once a frame at 120 Hz.
	public static let pollInterval: Duration = .milliseconds(8)

	/// The contexts and surfaces the view's and its descendants' layers draw.
	public static func signature(of view: NSView) -> Set<UInt64> {
		var signature: Set<UInt64> = []
		collect(view, into: &signature)
		return signature
	}

	/// Whether the view draws something it didn't draw when `baseline` was read.
	public static func hasDrawn(
		_ view: NSView,
		since baseline: Set<UInt64>
	) -> Bool {
		!signature(of: view).isSubset(of: baseline)
	}

	private static func collect(
		_ view: NSView,
		into signature: inout Set<UInt64>
	) {
		if let layer = view.layer { collect(layer, into: &signature) }
		for subview in view.subviews { collect(subview, into: &signature) }
	}

	private static func collect(
		_ layer: CALayer,
		into signature: inout Set<UInt64>
	) {
		if let context = contextID(of: layer) {
			signature.insert(UInt64(context))

		} else if let contents = layer.contents {
			// The high bit keeps a surface apart from a context with the same number.
			let address = UInt(bitPattern: Unmanaged.passUnretained(contents as AnyObject).toOpaque())
			signature.insert(UInt64(address) | 1 << 63)
		}
		for sublayer in layer.sublayers ?? [] { collect(sublayer, into: &signature) }
	}

	/// A `CALayerHost`'s context, which Chromium's GPU process draws into.
	private static func contextID(of layer: CALayer) -> UInt32? {
		guard
			NSStringFromClass(type(of: layer)) == "CALayerHost",
			let number = layer.value(forKey: "contextId") as? NSNumber,
			number.uint32Value != 0
		else { return nil }

		return number.uint32Value
	}
}

/// The page that was in a host, kept there over the page that took its place until that page has
/// drawn, so changing the page never shows an empty one between them.
///
/// It stays in the same window, so the page keeps its compositor and its last frame. It takes
/// no clicks and no drags, which reach the new page under it: AppKit gives a drag to the
/// front-most view registered for its type whatever its `hitTest` (DEV-1309).
public final class BrowserLeavingPage: NSView {
	private var takenDragTypes: [ObjectIdentifier: [NSPasteboard.PasteboardType]] = [:]

	public override init(frame: NSRect) {
		super.init(frame: frame)
		autoresizingMask = [.width, .height]
		setAccessibilityElement(false)
		setAccessibilityHidden(true)
	}

	public required init?(coder: NSCoder) { nil }

	public override func hitTest(_ point: NSPoint) -> NSView? { nil }

	public override func didAddSubview(_ subview: NSView) {
		super.didAddSubview(subview)
		take(from: subview)
	}

	public override func willRemoveSubview(_ subview: NSView) {
		super.willRemoveSubview(subview)
		giveBack(subview)
	}

	private func take(from view: NSView) {
		if !view.registeredDraggedTypes.isEmpty {
			takenDragTypes[ObjectIdentifier(view)] = view.registeredDraggedTypes
			view.unregisterDraggedTypes()
		}
		view.subviews.forEach(take(from:))
	}

	private func giveBack(_ view: NSView) {
		if let types = takenDragTypes.removeValue(forKey: ObjectIdentifier(view)) {
			view.registerForDraggedTypes(types)
		}
		view.subviews.forEach(giveBack(_:))
	}
}
