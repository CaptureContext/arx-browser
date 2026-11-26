import Foundation

/// What Arx's see-through surfaces draw behind their color (25 Nov 2026): the system material,
/// how it's drawn, a black veil over it, and how much of the tint's color lies over that at
/// intensity 0. One for light and one for dark (``WindowMaterials``), app-wide. Windows, the
/// command bar, raised controls and the scroll edge's veil all follow it.
public struct WindowMaterial: Codable, Hashable, Sendable {
	/// The system materials, by AppKit's names.
	public enum Material: String, CaseIterable, Codable, Sendable {
		case underWindowBackground
		case windowBackground
		case sidebar
		case headerView
		case contentBackground
		case underPageBackground
		case titlebar
		case menu
		case popover
		case sheet
		case hudWindow
		case fullScreenUI
		case toolTip
	}

	/// Whether the material shows the window as active, as inactive, or as it is.
	public enum State: String, CaseIterable, Codable, Sendable {
		case followsWindow
		case active
		case inactive
	}

	public var material: Material
	public var state: State
	public var isEmphasized: Bool

	/// Black over the material, under the color, `0 ... 1`.
	public var veil: Double

	/// The tint's color over the material at intensity 0, `0 ... 1`; it grows to the usual
	/// opacity at the default intensity (`TranslucentChrome`).
	public var colorFloor: Double

	public init(
		material: Material = .underWindowBackground,
		state: State = .followsWindow,
		isEmphasized: Bool = false,
		veil: Double = 0,
		colorFloor: Double = TranslucentChrome.minimumOpacity
	) {
		self.material = material
		self.state = state
		self.isEmphasized = isEmphasized
		self.veil = veil
		self.colorFloor = colorFloor
	}

	public static let `default`: Self = .init()

	/// In range, or the default's value where a number isn't one.
	public var normalized: Self {
		var copy = self
		copy.veil = veil.isFinite ? min(max(veil, 0), 1) : Self.default.veil
		copy.colorFloor = colorFloor.isFinite ? min(max(colorFloor, 0), 1) : Self.default.colorFloor
		return copy
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		let standard = Self.default

		// A material or state a later Arx added reads as the default here.
		self.init(
			material: (try? values.decodeIfPresent(Material.self, forKey: .material)) ?? standard.material,
			state: (try? values.decodeIfPresent(State.self, forKey: .state)) ?? standard.state,
			isEmphasized: (try? values.decodeIfPresent(Bool.self, forKey: .isEmphasized)) ?? standard.isEmphasized,
			veil: (try? values.decodeIfPresent(Double.self, forKey: .veil)) ?? standard.veil,
			colorFloor: (try? values.decodeIfPresent(Double.self, forKey: .colorFloor)) ?? standard.colorFloor
		)
		self = normalized
	}

	private enum CodingKeys: String, CodingKey {
		case material
		case state
		case isEmphasized
		case veil
		case colorFloor
	}
}

/// The window material for light and for dark appearance.
public struct WindowMaterials: Codable, Hashable, Sendable {
	public var light: WindowMaterial
	public var dark: WindowMaterial

	public init(
		light: WindowMaterial = .default,
		dark: WindowMaterial = .default
	) {
		self.light = light
		self.dark = dark
	}

	public static let `default`: Self = .init()

	public subscript(isDark isDark: Bool) -> WindowMaterial {
		get { isDark ? dark : light }
		set {
			if isDark { dark = newValue } else { light = newValue }
		}
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.init(
			light: (try? values.decodeIfPresent(WindowMaterial.self, forKey: .light)) ?? .default,
			dark: (try? values.decodeIfPresent(WindowMaterial.self, forKey: .dark)) ?? .default
		)
	}

	private enum CodingKeys: String, CodingKey {
		case light
		case dark
	}
}
