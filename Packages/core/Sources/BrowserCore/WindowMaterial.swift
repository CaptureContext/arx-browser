import Foundation

/// What Arx's see-through surfaces draw behind their color (25 Nov 2026): the system material,
/// how it's drawn, and a veil over it, black in dark appearance and white in light. One for light
/// and one for dark (``WindowMaterials``), app-wide. Windows, the command bar, floating glass and
/// the soft edges content scrolls under all follow it.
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

	/// Over the material, under the color, `0 ... 1`: black in dark appearance, white in light.
	public var veil: Double

	/// How strongly an empty pane covers the window, `0 ... 1`, or nil for the appearance's
	/// default (`defaultEmptyPage(isDark:)`): in light appearance how solid the page's color is,
	/// in dark how far it shades the window toward black.
	public var emptyPage: Double?

	public init(
		material: Material = .hudWindow,
		state: State = .active,
		isEmphasized: Bool = false,
		veil: Double = 0.45,
		emptyPage: Double? = nil
	) {
		self.material = material
		self.state = state
		self.isEmphasized = isEmphasized
		self.veil = veil
		self.emptyPage = emptyPage
	}

	/// An empty pane in light appearance: the page's color, a little more than half solid. In
	/// dark: the window, a step darker.
	public static func defaultEmptyPage(isDark: Bool) -> Double {
		isDark ? 0.16 : 0.55
	}

	/// `emptyPage`, or the appearance's default.
	public func emptyPageStrength(isDark: Bool) -> Double {
		emptyPage ?? Self.defaultEmptyPage(isDark: isDark)
	}

	public static let `default`: Self = .init()

	/// In range, or the default's value where a number isn't one.
	public var normalized: Self {
		var copy = self
		copy.veil = veil.isFinite ? min(max(veil, 0), 1) : Self.default.veil
		copy.emptyPage = emptyPage.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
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
			emptyPage: try? values.decodeIfPresent(Double.self, forKey: .emptyPage)
		)
		self = normalized
	}

	private enum CodingKeys: String, CodingKey {
		case material
		case state
		case isEmphasized
		case veil
		case emptyPage
	}
}

/// The window material for light and for dark appearance, and how strongly a matched site's
/// color lies over it.
public struct WindowMaterials: Codable, Hashable, Sendable {
	public var light: WindowMaterial
	public var dark: WindowMaterial

	/// The site's color over the material while the chrome matches the site (DEV-1101), `0 ... 1`.
	public var siteColorOpacity: Double

	public static let defaultSiteColorOpacity: Double = 0.1

	public init(
		light: WindowMaterial = .default,
		dark: WindowMaterial = .default,
		siteColorOpacity: Double = Self.defaultSiteColorOpacity
	) {
		self.light = light
		self.dark = dark
		self.siteColorOpacity = siteColorOpacity.isFinite
			? min(max(siteColorOpacity, 0), 1)
			: Self.defaultSiteColorOpacity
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
			dark: (try? values.decodeIfPresent(WindowMaterial.self, forKey: .dark)) ?? .default,
			siteColorOpacity: (try? values.decodeIfPresent(Double.self, forKey: .siteColorOpacity))
				?? Self.defaultSiteColorOpacity
		)
	}

	private enum CodingKeys: String, CodingKey {
		case light
		case dark
		case siteColorOpacity
	}
}
