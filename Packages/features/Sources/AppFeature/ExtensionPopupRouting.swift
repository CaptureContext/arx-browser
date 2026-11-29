import AppKit
import BrowserCore
import BrowserEngineClient
import CommandBarFeature
import Foundation
import _ComposableArchitecture

/// Extensions' popups opened from the command bar with no tab (DEV-1371): "Open ‹extension›" in a
/// main window's command bar or the Little Arx launcher's, so 1Password's vault can be viewed and
/// its passwords copied with no page open. The extension finds no active tab then, so filling a
/// page does nothing.
///
/// The profile is the window's: a main window's space profile, the launcher's chosen profile or
/// a Little Arx page's. Profiles are sandboxes, so a row only ever opens its own profile's
/// extension, and a private window or an incognito launcher lists none: their extensions stay as
/// they were, run over a page from the site menu.
@Reducer
internal struct ExtensionPopupRouting {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.browserEngine)
	private var engine

	internal var body: some ReducerOf<Self> {
		WindowDelegate(\.openExtensionPopup, little: \.openExtensionPopup) { [engine] state, windowID, value in
			let (profileID, extensionID) = value
			guard state.extensionPopupProfileID(windowID) == profileID else { return .none }

			// The window the bar was in is still key: the launcher closes only after this.
			MainActor.assumeIsolated {
				try? engine.openExtensionPopupWithoutTab(profileID, extensionID, ExtensionPopupAnchor.current())
			}
			return .none
		}
	}
}

extension AppFeature.State {
	/// The profile whose extensions a window's command bar lists (DEV-1371): a main window's
	/// space profile, or a Little Arx window's profile. Nil for a private window or an incognito
	/// launcher.
	internal func extensionPopupProfileID(_ windowID: UUID) -> Profile.ID? {
		if let little = littleWindows[id: windowID] {
			guard !little.isPrivate, !little.opensIncognito, little.peekID == nil else { return nil }
			return little.tab.profileID
		}
		return windowProfileID(windowID)
	}
}

/// Where a popup opened from the command bar goes (DEV-1371): hung from the top middle of the
/// content of the window the bar was in, the main window or the launcher, or centred on the
/// screen when no such window is key.
@MainActor
internal enum ExtensionPopupAnchor {
	internal static func current() -> BrowserExtensionPopupPlacement {
		placement(for: NSApplication.shared.keyWindow)
	}

	internal static func placement(for window: NSWindow?) -> BrowserExtensionPopupPlacement {
		guard
			let window,
			window.isVisible,
			!window.isMiniaturized,
			window.identifier?.rawValue != ExtensionPopupPanel.identifier
		else { return .centered }

		return .anchored(anchor(frame: window.frame, contentLayoutRect: window.contentLayoutRect))
	}

	/// The top middle of the window's content, below its title bar, in screen coordinates.
	/// `contentLayoutRect` is in the window's own coordinates, as AppKit gives it.
	nonisolated internal static func anchor(
		frame: CGRect,
		contentLayoutRect: CGRect
	) -> CGPoint {
		let top = contentLayoutRect.isEmpty ? frame.height : min(contentLayoutRect.maxY, frame.height)
		return CGPoint(x: frame.midX, y: frame.minY + top)
	}
}

extension CommandBarExtensionRows {
	/// The engine's list of the profile's extensions whose popup opens with no tab (DEV-1371), by
	/// name. None with an engine that can't.
	internal static func engine(_ client: BrowserEngineClient) -> Self {
		.init { profileID in
			client.extensionPopupsWithoutTab(profileID)
				.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
				.map { .init(extensionPopup: $0.id, named: $0.name, profileID: profileID) }
		}
	}
}
