import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// What the main window shows while it waits for the engine at launch: the window's own chrome
/// background in the space it opens on, as `MainView` draws it under the sidebar and around the
/// page, with nothing on it yet. The browser content then goes over the same background, so the
/// window doesn't change color when it arrives.
internal struct LaunchPlaceholderView: View {
	internal let store: StoreOf<AppFeature>

	internal var body: some View {
		// The window is see-through for it only with the flag on (DEV-1286), as it opened.
		BrowserChromeBackground(textured: true, isTranslucent: TranslucentChrome.isEnabledForThisLaunch)
			.ignoresSafeArea()
			.appearanceOverride(
				store.main.sidebar.organization.appearance(ofSpace: store.main.sidebar.spaceID),
				transitionKey: store.main.sidebar.spaceID.rawValue
			)
			.environment(\.browserChromeIsPrivate, store.main.isPrivate)
			.browserChromeAppearance(store.settings.chromeAppearance)
			.browserWindowMaterials(store.settings.windowMaterials)
	}
}

/// Which runs may open the main window ahead of the engine (`BrowserWindow.openAhead()`). The
/// smokes and their fixtures decide what their windows show and when, so a run started with any
/// of their variables or arguments opens its window as it always did, once the engine is ready.
/// `make benchmark`'s own variables aren't theirs: it measures the launch a person gets.
internal enum LaunchWindowAhead {
	/// The beginnings of smokes' variables whose names don't say so.
	private static let smokePrefixes: [String] = ["ARX_SITE_ICONS_", "ARX_LOCAL_FAILURE_", "ARX_TAB_UNLOAD_"]

	internal static func isAllowed(
		environment: [String: String],
		arguments: [String]
	) -> Bool {
		let fixtureVariable = environment.keys.contains { name in
			name.hasPrefix("ARX_") && !name.hasPrefix("ARX_BENCHMARK_")
			&& (name.contains("SMOKE") || name.contains("FIXTURE") || Self.smokePrefixes.contains(where: name.hasPrefix))
		}
		let fixtureArgument = arguments.contains { $0.hasPrefix("--arx-") && ($0.contains("smoke") || $0.contains("fixture")) }
		return !fixtureVariable && !fixtureArgument
	}
}
