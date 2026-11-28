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

	/// - Parameters:
	///   - veil: None unless given; an appearance's own default is `defaultVeil(isDark:)`.
	public init(
		material: Material = .hudWindow,
		state: State = .active,
		isEmphasized: Bool = false,
		veil: Double = 0,
		emptyPage: Double? = nil
	) {
		self.material = material
		self.state = state
		self.isEmphasized = isEmphasized
		self.veil = veil
		self.emptyPage = emptyPage
	}

	/// The veil an appearance starts with (DEV-1408): none in light, a trace of black in dark.
	public static func defaultVeil(isDark: Bool) -> Double {
		isDark ? 0.05 : 0
	}

	/// An empty pane in light appearance: the page's color, about a third solid. In dark: the
	/// window, a touch darker (DEV-1408; they were 0.55 and 0.16).
	public static func defaultEmptyPage(isDark: Bool) -> Double {
		isDark ? 0.08 : 0.3
	}

	/// `emptyPage`, or the appearance's default.
	public func emptyPageStrength(isDark: Bool) -> Double {
		emptyPage ?? Self.defaultEmptyPage(isDark: isDark)
	}

	/// What an appearance starts with and Reset to Default returns to (DEV-1408): the HUD
	/// material, always active, not emphasized, under the appearance's own veil, with the
	/// appearance's own empty page.
	public static func `default`(isDark: Bool) -> Self {
		.init(veil: defaultVeil(isDark: isDark))
	}

	/// Whether it draws as the appearance's default does: an empty page set to the default's
	/// strength counts as the default.
	public func isDefault(isDark: Bool) -> Bool {
		var resolved = self
		resolved.emptyPage = nil
		return resolved == .default(isDark: isDark)
			&& emptyPageStrength(isDark: isDark) == Self.defaultEmptyPage(isDark: isDark)
	}

	/// In range, or the appearance's default where a number isn't one.
	public func normalized(isDark: Bool) -> Self {
		var copy = self
		copy.veil = veil.isFinite ? min(max(veil, 0), 1) : Self.defaultVeil(isDark: isDark)
		copy.emptyPage = emptyPage.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
		return copy
	}

	/// Reads a material on its own with light appearance's defaults. ``WindowMaterials`` reads
	/// each of its two with its own appearance's.
	public init(from decoder: any Decoder) throws {
		try self.init(from: decoder, isDark: false)
	}

	/// What was saved, as saved: a value a person chose is kept, the old default's included, and
	/// only a field that was never saved takes the appearance's default.
	public init(
		from decoder: any Decoder,
		isDark: Bool
	) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		let standard = Self.default(isDark: isDark)

		// A material or state a later Arx added reads as the default here.
		self.init(
			material: (try? values.decodeIfPresent(Material.self, forKey: .material)) ?? standard.material,
			state: (try? values.decodeIfPresent(State.self, forKey: .state)) ?? standard.state,
			isEmphasized: (try? values.decodeIfPresent(Bool.self, forKey: .isEmphasized)) ?? standard.isEmphasized,
			veil: (try? values.decodeIfPresent(Double.self, forKey: .veil)) ?? standard.veil,
			emptyPage: try? values.decodeIfPresent(Double.self, forKey: .emptyPage)
		)
		self = normalized(isDark: isDark)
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
		light: WindowMaterial = .default(isDark: false),
		dark: WindowMaterial = .default(isDark: true),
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
			light: Self.material(in: values, isDark: false),
			dark: Self.material(in: values, isDark: true),
			siteColorOpacity: (try? values.decodeIfPresent(Double.self, forKey: .siteColorOpacity))
				?? Self.defaultSiteColorOpacity
		)
	}

	/// The saved material for an appearance, or the appearance's default where none was saved
	/// or it can't be read.
	private static func material(
		in values: KeyedDecodingContainer<CodingKeys>,
		isDark: Bool
	) -> WindowMaterial {
		let key: CodingKeys = isDark ? .dark : .light
		guard
			values.contains(key),
			let decoder = try? values.superDecoder(forKey: key),
			let material = try? WindowMaterial(from: decoder, isDark: isDark)
		else { return .default(isDark: isDark) }

		return material
	}

	private enum CodingKeys: String, CodingKey {
		case light
		case dark
		case siteColorOpacity
	}
}
