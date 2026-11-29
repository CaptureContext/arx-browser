import AppUI
import SwiftUI

/// The container every Settings sheet shares, such as Air Traffic Control, Search Shortcuts and
/// Local assistants (MCP): AppUI's header bar on top (DEV-782, DEV-790), with the icon of the pane
/// it opens from, the title over the trail that led there, optional trailing controls, such as a
/// search that expands into a wide field, and last, on its own, a rounded-square raised Close
/// tile; then the content, scrolling edge to edge under the bar, where Arx's progressive edge
/// blurs it, on the window's own background.
///
/// Close also answers Escape. The sheet scrolls the content itself.
public struct SettingsSheet<Trailing: View, Content: View>: View {
	private let title: String
	private let trail: [String]
	private let icon: ArxHeaderBarIcon?
	private let width: CGFloat
	private let height: CGFloat?
	private let close: () -> Void
	private let trailing: Trailing
	private let content: Content

	/// `trail` is where the sheet opens from, such as `["Links"]` for Air Traffic Control, and
	/// `icon` that pane's icon. `trailing` holds the bar's own controls, such as an
	/// `ArxHeaderSearch`.
	public init(
		_ title: String,
		trail: [String] = [],
		icon: ArxHeaderBarIcon? = nil,
		width: CGFloat = SettingsSheetMetrics.width,
		height: CGFloat? = nil,
		close: @escaping () -> Void,
		@ViewBuilder trailing: () -> Trailing,
		@ViewBuilder content: () -> Content
	) {
		self.title = title
		self.trail = trail
		self.icon = icon
		self.width = width
		self.height = height
		self.close = close
		self.trailing = trailing()
		self.content = content()
	}

	public var body: some View {
		ArxModalScaffold(contentPadding: SettingsSheetMetrics.contentPadding) {
			SettingsNavigationBar(icon: icon, title: title, trail: trail, close: close) { trailing }
		} content: {
			content
		}
		.font(SettingsTypography.body)
		.frame(width: width, height: height)
		.background(SettingsSheetMetrics.background)
		.settingsControls()
	}
}

extension SettingsSheet where Trailing == EmptyView {
	public init(
		_ title: String,
		trail: [String] = [],
		icon: ArxHeaderBarIcon? = nil,
		width: CGFloat = SettingsSheetMetrics.width,
		height: CGFloat? = nil,
		close: @escaping () -> Void,
		@ViewBuilder content: () -> Content
	) {
		self.init(
			title,
			trail: trail,
			icon: icon,
			width: width,
			height: height,
			close: close,
			trailing: { EmptyView() },
			content: content
		)
	}
}

public enum SettingsSheetMetrics {
	public static let width: CGFloat = 620

	/// Between a sheet's content and its edges.
	public static let contentPadding: CGFloat = ArxModalMetrics.contentPadding

	/// The window's own background, as a sheet draws by default: no tint of its own.
	public static let background: Color = ArxModalMetrics.background
}
