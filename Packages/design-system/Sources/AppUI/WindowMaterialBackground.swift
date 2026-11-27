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

/// The window material for the color scheme in effect (`browserWindowMaterial`): the system
/// material, drawn as chosen, with the chosen veil over it, black in dark appearance and white in
/// light. The color goes on top of it, as `BrowserChromeBackground` draws it.
public struct WindowMaterialBackground: View {
	private let blending: WindowMaterialBlending

	@Environment(\.browserWindowMaterial)
	private var material

	@Environment(\.colorScheme)
	private var colorScheme

	public init(blending: WindowMaterialBlending) {
		self.blending = blending
	}

	public var body: some View {
		ZStack {
			WindowMaterialEffect(material: material, blending: blending)
			if material.veil > 0 {
				(colorScheme == .dark ? Color.black : Color.white).opacity(material.veil)
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

private struct WindowMaterialEffect: NSViewRepresentable {
	fileprivate let material: WindowMaterial
	fileprivate let blending: WindowMaterialBlending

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
	}

	/// Never takes a click or a window drag, as the solid chrome it stands behind doesn't.
	fileprivate final class EffectView: NSVisualEffectView {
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
