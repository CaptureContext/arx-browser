import BrowserCore
import Foundation

/// The docked page's width follows the Library's slide (29 Nov 2026). As the Library slides open
/// beside a docked sidebar, the page narrows with the sidebar's edge on every frame, and widens
/// with it as the Library shuts, so it takes no new size at either end.
///
/// Off, the page slides at one size, clipped at the window's far edge, and takes its new width
/// at rest: opening, once the Library is open; closing, as the slide sets out. Resizing a page
/// lays its site out again at every width, which on 26 Nov held the slide to about 8 frames a
/// second on a real site; that cost is why this is a flag.
///
/// Named for the page rather than the Library so it can take the sidebar's pin and unpin
/// slide too, which still resizes the page at rest.
///
/// On by default, as every flag is for the beta. `ARX_PAGE_LIVE_RESIZE` set to `0`, `false`,
/// `no` or `off` brings back the page that resizes at rest. The Spaces overview, which covers the
/// page, slides it out at one size either way.
public enum PageLiveResize {
	public static let featureFlag: String = FeatureFlag.pageLiveResize.name

	/// Whether the page follows the slide. Read once, through the `FeatureFlag` registry: the
	/// environment, then Arx's defaults under the flag's name.
	public static let isEnabled: Bool = FeatureFlag.pageLiveResize.isOn()
}
