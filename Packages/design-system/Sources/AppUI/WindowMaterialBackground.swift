import AppKit
import BrowserCore
import SwiftUI

extension EnvironmentValues {
	/// The app-wide window materials (25 Nov 2026), for light and for dark.
	@Entry
	public var browserWindowMaterials: WindowMaterials = .default

	/// Whether the chrome under this is see-through: the browser window's docked sidebar and the
	/// window around the page with `TranslucentChrome` on. Things that blend into the chrome, such
	/// as the scroll edge's veil, match it.
	@Entry
	public var browserChromeIsSeeThrough: Bool = false

	/// The window material for the color scheme in effect here.
	public var browserWindowMaterial: WindowMaterial {
		browserWindowMaterials[isDark: colorScheme == .dark]
	}
}

extension View {
	/// Sets the app-wide window materials that see-through surfaces draw behind their color.
	public func browserWindowMaterials(_ materials: WindowMaterials) -> some View {
		environment(\.browserWindowMaterials, materials)
	}
}

/// What a see-through surface samples: the desktop behind its window, or what its own window
/// draws under it.
public enum WindowMaterialBlending: Sendable {
	/// A window's own background, over the desktop.
	case behindWindow

	/// A surface floating over a window's content, such as the command bar or the find bar.
	case withinWindow
}

/// How a copy of the window's background fades out over its height, as a soft edge over
/// scrolling content does: each stop's opacity at its location, from `edge`.
public struct WindowMaterialFade: Equatable, Sendable {
	public var stops: [Stop]
	public var edge: VerticalEdge

	public struct Stop: Equatable, Sendable {
		public var location: CGFloat
		public var opacity: CGFloat

		public init(
			location: CGFloat,
			opacity: CGFloat
		) {
			self.location = location
			self.opacity = opacity
		}
	}

	public init(
		stops: [Stop],
		edge: VerticalEdge
	) {
		self.stops = stops
		self.edge = edge
	}

	internal var gradient: LinearGradient {
		LinearGradient(
			stops: stops.map { .init(color: .white.opacity($0.opacity), location: $0.location) },
			startPoint: edge == .top ? .top : .bottom,
			endPoint: edge == .top ? .bottom : .top
		)
	}

	/// A one-point-wide image of the stops for AppKit's mask, rows from the top, stretched to
	/// the view's size.
	fileprivate var maskImage: NSImage {
		let rows = 64
		let image = NSImage(size: .init(width: 1, height: rows), flipped: true) { [stops, edge] _ in
			for row in 0 ..< rows {
				let fromEdge = CGFloat(edge == .top ? row : rows - 1 - row) / CGFloat(rows - 1)
				NSColor.black.withAlphaComponent(Self.opacity(at: fromEdge, stops: stops)).setFill()
				NSRect(x: 0, y: row, width: 1, height: 1).fill()
			}
			return true
		}
		image.resizingMode = .stretch
		return image
	}

	internal static func opacity(
		at location: CGFloat,
		stops: [Stop]
	) -> CGFloat {
		guard let first = stops.first, let last = stops.last else { return 1 }
		if location <= first.location { return first.opacity }
		if location >= last.location { return last.opacity }
		for (lower, upper) in zip(stops, stops.dropFirst()) where location <= upper.location {
			let span = upper.location - lower.location
			guard span > 0 else { return upper.opacity }
			return lower.opacity + (upper.opacity - lower.opacity) * (location - lower.location) / span
		}
		return last.opacity
	}
}

/// The window material for the color scheme in effect (`browserWindowMaterial`): the system
/// material, drawn as chosen, with the chosen veil over it, black in dark appearance and white in
/// light. The color goes on top of it, as `BrowserChromeBackground` draws it. With a `fade` it's a
/// copy of the window's background for a soft edge, which covers content scrolling under it
/// with the window itself.
public struct WindowMaterialBackground: View {
	private let blending: WindowMaterialBlending
	private let fade: WindowMaterialFade?

	@Environment(\.browserWindowMaterial)
	private var material

	@Environment(\.colorScheme)
	private var colorScheme

	public init(
		blending: WindowMaterialBlending,
		fade: WindowMaterialFade? = nil
	) {
		self.blending = blending
		self.fade = fade
	}

	public var body: some View {
		ZStack {
			WindowMaterialEffect(material: material, blending: blending, fade: fade)
			if material.veil > 0 {
				veil
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	@ViewBuilder
	private var veil: some View {
		let color: Color = (colorScheme == .dark ? Color.black : Color.white).opacity(material.veil)
		if let fade {
			color.mask(fade.gradient)
		} else {
			color
		}
	}
}

private struct WindowMaterialEffect: NSViewRepresentable {
	fileprivate let material: WindowMaterial
	fileprivate let blending: WindowMaterialBlending
	fileprivate let fade: WindowMaterialFade?

	fileprivate func makeNSView(context: Context) -> EffectView {
		let view = EffectView()
		apply(to: view)
		return view
	}

	fileprivate func updateNSView(
		_ view: EffectView,
		context: Context
	) {
		apply(to: view)
	}

	private func apply(to view: EffectView) {
		let blendingMode: NSVisualEffectView.BlendingMode = switch blending {
		case .behindWindow: .behindWindow
		case .withinWindow: .withinWindow
		}
		if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
		if view.material != material.material.effectMaterial { view.material = material.material.effectMaterial }
		if view.state != material.state.effectState { view.state = material.state.effectState }
		if view.isEmphasized != material.isEmphasized { view.isEmphasized = material.isEmphasized }
		if view.fade != fade {
			view.fade = fade
			view.maskImage = fade?.maskImage
		}
	}

	/// Never takes a click or a window drag, as the solid chrome it stands behind doesn't.
	fileprivate final class EffectView: NSVisualEffectView {
		fileprivate var fade: WindowMaterialFade?

		fileprivate override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}

extension WindowMaterial.Material {
	public var effectMaterial: NSVisualEffectView.Material {
		switch self {
		case .underWindowBackground: .underWindowBackground
		case .windowBackground: .windowBackground
		case .sidebar: .sidebar
		case .headerView: .headerView
		case .contentBackground: .contentBackground
		case .underPageBackground: .underPageBackground
		case .titlebar: .titlebar
		case .menu: .menu
		case .popover: .popover
		case .sheet: .sheet
		case .hudWindow: .hudWindow
		case .fullScreenUI: .fullScreenUI
		case .toolTip: .toolTip
		}
	}
}

extension WindowMaterial.State {
	public var effectState: NSVisualEffectView.State {
		switch self {
		case .followsWindow: .followsWindowActiveState
		case .active: .active
		case .inactive: .inactive
		}
	}
}
