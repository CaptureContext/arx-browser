import SwiftUI

/// How far a waiting update has got, for the sidebar's Update button (DEV-1437).
public enum SidebarUpdateStage: Equatable, Sendable {
	/// Found and not installed: a click shows it in Sparkle's window, whose Install downloads it.
	case available

	/// Downloading in Sparkle's window: a click brings that window back.
	case downloading

	/// Downloaded and waiting for Arx to quit: a click quits Arx, and the update installs.
	case readyToInstall
}

/// The sidebar footer's Update pill, beside the Library, the spaces and +, while an app update
/// waits (DEV-1437). It says only "Update"; its hover text says what a click does. It rests on
/// the sidebar controls' quiet fill and hairline, a little stronger hovered and pressed.
public struct SidebarUpdateButton: View {
	private let stage: SidebarUpdateStage
	private let action: () -> Void

	public init(
		stage: SidebarUpdateStage,
		action: @escaping () -> Void
	) {
		self.stage = stage
		self.action = action
	}

	public var body: some View {
		Button(action: action) {
			Text(localized: .appUI.sidebar.update)
				.font(.system(size: BrowserMetrics.SpaceSwitcher.updateFontSize, weight: .semibold))
				.lineLimit(1)
				.padding(.horizontal, BrowserMetrics.SpaceSwitcher.updateHorizontalPadding)
				.frame(height: BrowserMetrics.SpaceSwitcher.updateHeight)
				.contentShape(Capsule())
		}
		.buttonStyle(SidebarUpdateButtonStyle())
		.fixedSize()
		.help(help)
		.accessibilityLabel(String.localized(.appUI.sidebar.updateLabel))
		.accessibilityHint(help)
	}

	private var help: String {
		switch stage {
		case .available: String.localized(.appUI.sidebar.updateHelpAvailable)
		case .downloading: String.localized(.appUI.sidebar.updateHelpDownloading)
		case .readyToInstall: String.localized(.appUI.sidebar.updateHelpReady)
		}
	}
}

/// The pill's surface, with the footer controls' tint while hovered and pressed.
private struct SidebarUpdateButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		SidebarUpdateButtonBody(label: configuration.label, isPressed: configuration.isPressed)
	}
}

private struct SidebarUpdateButtonBody<Label: View>: View {
	internal let label: Label
	internal let isPressed: Bool

	@Environment(\.arxControlStateOverride)
	private var stateOverride

	@SwiftUI.State
	private var isHovered: Bool = false

	internal var body: some View {
		let hovered = stateOverride.isHovered ?? isHovered
		let pressed = stateOverride.isPressed ?? isPressed
		label
			.foregroundStyle(BrowserTheme.text)
			.modifier(SidebarControlSurface(fill: SidebarControlFill.tint(hovered: hovered, pressed: pressed), shape: Capsule()))
			.onHover { isHovered = $0 }
			.animation(.easeOut(duration: 0.12), value: hovered)
			.animation(.easeOut(duration: 0.08), value: pressed)
	}
}
