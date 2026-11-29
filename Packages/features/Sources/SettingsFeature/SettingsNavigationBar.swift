import AppUI
import SwiftUI

/// The bar on top of a page inside a pane and of a sheet: AppUI's header bar
/// (DEV-762, DEV-782, DEV-790). A page has a rounded-square raised Back tile on the leading edge;
/// a sheet starts with the icon of where it opens from. Then the title in bold and, under it, the
/// trail that led there in small grey type, the bar's own controls, and last, on its own, a
/// sheet's raised Close tile.
///
/// It lays out its own row only and draws no background. A page pins it over its scroll view
/// with `arxScrollBar`, where Arx's progressive edge blurs content beneath it; a sheet
/// gets it from `SettingsSheet`.
///
/// ```swift
/// SettingsNavigationBar(back: { dismiss() }, title: "AI Commands", trail: ["Assistant"])
/// ```
internal struct SettingsNavigationBar<Trailing: View>: View {
	private let back: (() -> Void)?
	private let icon: ArxHeaderBarIcon?
	private let title: String
	private let trail: [String]
	private let height: CGFloat
	private let close: (() -> Void)?
	private let trailing: Trailing

	/// `back` is a page's, `close` a sheet's. `trail` is where the page or sheet sits, without
	/// its own title, such as `["Profiles", "Work"]` for a profile's Site Settings.
	internal init(
		back: (() -> Void)? = nil,
		icon: ArxHeaderBarIcon? = nil,
		title: String,
		trail: [String] = [],
		height: CGFloat = ArxHeaderBarMetrics.height,
		close: (() -> Void)? = nil,
		@ViewBuilder trailing: () -> Trailing
	) {
		self.back = back
		self.icon = icon
		self.title = title
		self.trail = trail
		self.height = height
		self.close = close
		self.trailing = trailing()
	}

	internal var body: some View {
		ArxHeaderBar(
			back: back,
			icon: icon,
			title: title,
			subtitle: trail.isEmpty ? nil : trail.joined(separator: " › "),
			height: height,
			close: close
		) {
			trailing
		}
	}
}

extension SettingsNavigationBar where Trailing == EmptyView {
	internal init(
		back: (() -> Void)? = nil,
		icon: ArxHeaderBarIcon? = nil,
		title: String,
		trail: [String] = [],
		height: CGFloat = ArxHeaderBarMetrics.height,
		close: (() -> Void)? = nil
	) {
		self.init(back: back, icon: icon, title: title, trail: trail, height: height, close: close) { EmptyView() }
	}
}
