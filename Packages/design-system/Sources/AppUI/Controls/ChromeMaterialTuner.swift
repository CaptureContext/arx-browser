import AppKit
import BrowserCore
import SwiftUI

/// What the translucent chrome (DEV-1286) draws behind its color, changed live by
/// ``ChromeMaterialTuner``: the system material behind the window and how it's drawn, a black
/// veil over it, and the color layer's opacity at intensity 0. A tool for choosing them, not a
/// setting (25 Nov 2026). It keeps what the tuner sets in Arx's defaults, under
/// `ARX_CHROME_MATERIAL_TUNING`, read only while the tuner is on.
@MainActor
@Observable
internal final class ChromeMaterialTuning {
	internal static let shared: ChromeMaterialTuning = .init()

	/// `ARX_CHROME_MATERIAL_TUNER=1` at launch, from the environment or Arx's defaults.
	internal static let isEnabled: Bool = {
		let name = "ARX_CHROME_MATERIAL_TUNER"
		let value = ProcessInfo.processInfo.environment[name] ?? UserDefaults.standard.string(forKey: name)
		return value == "1"
	}()

	private static let defaultsKey: String = "ARX_CHROME_MATERIAL_TUNING"

	internal enum State: String, CaseIterable, Identifiable {
		case followsWindow
		case active
		case inactive

		internal var id: Self { self }

		internal var effectState: NSVisualEffectView.State {
			switch self {
			case .followsWindow: .followsWindowActiveState
			case .active: .active
			case .inactive: .inactive
			}
		}
	}

	internal var material: NSVisualEffectView.Material = .underWindowBackground { didSet { save() } }
	internal var state: State = .followsWindow { didSet { save() } }
	internal var isEmphasized: Bool = false { didSet { save() } }

	/// Black over the material, under the color.
	internal var veil: Double = 0 { didSet { save() } }

	/// The color layer's opacity at intensity 0 (`TranslucentChrome.minimumOpacity`).
	internal var colorFloor: Double = TranslucentChrome.minimumOpacity { didSet { save() } }

	private var isLoading: Bool = false

	internal init() {}

	internal static let materials: [(String, NSVisualEffectView.Material)] = [
		("Under Window Background", .underWindowBackground),
		("Window Background", .windowBackground),
		("Sidebar", .sidebar),
		("Header View", .headerView),
		("Content Background", .contentBackground),
		("Under Page Background", .underPageBackground),
		("Titlebar", .titlebar),
		("Menu", .menu),
		("Popover", .popover),
		("Sheet", .sheet),
		("HUD Window", .hudWindow),
		("Full Screen UI", .fullScreenUI),
		("Tool Tip", .toolTip),
		("Selection", .selection),
	]

	internal static func name(of material: NSVisualEffectView.Material) -> String {
		materials.first { $0.1 == material }?.0 ?? "Material \(material.rawValue)"
	}

	/// The values, one per line, to paste back.
	internal var summary: String {
		[
			"material: \(Self.name(of: material))",
			"state: \(state.rawValue)",
			"emphasized: \(isEmphasized)",
			"veil: \(String(format: "%.2f", veil))",
			"colorFloor: \(String(format: "%.2f", colorFloor))",
		].joined(separator: "\n")
	}

	/// Starts from the values the tuner kept last time.
	internal func load() {
		guard let saved = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) else { return }

		isLoading = true
		defer { isLoading = false }
		if let raw = saved["material"] as? Int, let material = NSVisualEffectView.Material(rawValue: raw) {
			self.material = material
		}
		if let raw = saved["state"] as? String, let state = State(rawValue: raw) { self.state = state }
		if let emphasized = saved["emphasized"] as? Bool { isEmphasized = emphasized }
		if let veil = saved["veil"] as? Double { self.veil = veil }
		if let floor = saved["colorFloor"] as? Double { colorFloor = floor }
	}

	/// Back to the built-in values.
	internal func reset() {
		let standard = Self()
		material = standard.material
		state = standard.state
		isEmphasized = standard.isEmphasized
		veil = standard.veil
		colorFloor = standard.colorFloor
	}

	private func save() {
		guard !isLoading, self === Self.shared else { return }
		UserDefaults.standard.set(
			[
				"material": material.rawValue,
				"state": state.rawValue,
				"emphasized": isEmphasized,
				"veil": veil,
				"colorFloor": colorFloor,
			] as [String: Any],
			forKey: Self.defaultsKey
		)
	}
}

/// A floating panel to choose the translucent chrome's material live (25 Nov 2026), as
/// ``ArxProgressiveEdgeTuner`` does for the scroll edge. `ARX_CHROME_MATERIAL_TUNER=1` opens it
/// the first time a translucent window's chrome appears.
internal enum ChromeMaterialTuner {
	@MainActor
	private static var panel: NSPanel?

	@MainActor
	internal static func show() {
		if let panel {
			panel.orderFront(nil)
			return
		}
		ChromeMaterialTuning.shared.load()
		let panel = NSPanel(
			contentRect: .init(x: 0, y: 0, width: 320, height: 320),
			styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		panel.title = "Window Material Tuner"
		panel.isFloatingPanel = true
		panel.level = .floating
		panel.hidesOnDeactivate = false
		panel.isReleasedWhenClosed = false
		panel.contentView = NSHostingView(rootView: Panel(tuning: .shared))

		// Beside the window in use, on its screen, rather than on the main display.
		let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible }
		if let window, let screen = (window.screen ?? NSScreen.main)?.visibleFrame {
			let x = min(window.frame.maxX + 12, screen.maxX - panel.frame.width)
			let y = min(window.frame.maxY, screen.maxY)
			panel.setFrameTopLeftPoint(.init(x: max(x, screen.minX), y: y))
		}
		panel.orderFront(nil)
		self.panel = panel
	}

	private struct Panel: View {
		@Bindable
		internal var tuning: ChromeMaterialTuning

		@SwiftUI.State
		private var copied: Bool = false

		internal var body: some View {
			VStack(alignment: .leading, spacing: 10) {
				Picker(selection: $tuning.material) {
					ForEach(ChromeMaterialTuning.materials, id: \.1) { name, material in
						Text(verbatim: name).tag(material)
					}
				} label: {
					Text(verbatim: "Material")
				}
				Picker(selection: $tuning.state) {
					Text(verbatim: "Follows window").tag(ChromeMaterialTuning.State.followsWindow)
					Text(verbatim: "Always active").tag(ChromeMaterialTuning.State.active)
					Text(verbatim: "Inactive").tag(ChromeMaterialTuning.State.inactive)
				} label: {
					Text(verbatim: "State")
				}
				Toggle(isOn: $tuning.isEmphasized) { Text(verbatim: "Emphasized") }
				Divider()
				row("Black veil", value: $tuning.veil)
				row("Color at intensity 0", value: $tuning.colorFloor)
				Divider()
				HStack {
					Button(copied ? "Copied" : "Copy values") {
						NSPasteboard.general.clearContents()
						NSPasteboard.general.setString(tuning.summary, forType: .string)
						copied = true
					}
					Spacer()
					Button("Reset") { tuning.reset() }
				}
			}
			.padding(14)
			.frame(width: 320)
			.onChange(of: tuning.summary) { copied = false }
		}

		private func row(
			_ title: String,
			value: Binding<Double>
		) -> some View {
			VStack(alignment: .leading, spacing: 2) {
				HStack {
					Text(verbatim: title)
					Spacer()
					Text(verbatim: String(format: "%.2f", value.wrappedValue))
						.monospacedDigit()
						.foregroundStyle(.secondary)
				}
				Slider(value: value, in: 0...1, step: 0.01)
					.controlSize(.small)
			}
		}
	}
}
