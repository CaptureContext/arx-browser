import BrowserCore
import SwiftUI

/// The eyeglasses a private window shows in its top-left corner while its sidebar is hidden
/// (25 Nov 2026), where the sidebar's space would otherwise say whose window it is. It's on the
/// window's near-black glass and takes no clicks, so the page under it keeps them.
public struct PrivateWindowBadge: View {
	public init() {}

	public var body: some View {
		Image(systemName: SpaceIcon.incognito.rawValue)
			.font(.system(size: BrowserMetrics.PrivateWindowBadge.symbolSize, weight: .medium))
			.foregroundStyle(.secondary)
			.frame(width: BrowserMetrics.PrivateWindowBadge.size, height: BrowserMetrics.PrivateWindowBadge.size)
			.arxFloatingGlass(cornerRadius: BrowserMetrics.PrivateWindowBadge.cornerRadius)
			.compositingGroup()
			.opacity(BrowserMetrics.PrivateWindowBadge.opacity)
			.padding(BrowserMetrics.PrivateWindowBadge.inset)
			.allowsHitTesting(false)
			.accessibilityElement()
			.accessibilityLabel(Text(localized: .appUI.menu.privateTitle))
	}
}
