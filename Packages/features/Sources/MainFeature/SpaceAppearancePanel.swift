import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// A space's theme (DEV-1253): its colors, light or dark, intensity and texture, edited from its context menu. A drag shows on the window's chrome
/// through `onPreview` before it's committed.
internal struct SpaceAppearancePanel: View {
	private let store: StoreOf<MainFeature>
	private let spaceID: Space.ID
	private let global: ChromeAppearance
	private let onPreview: (AppearanceOverride?) -> Void

	internal init(
		store: StoreOf<MainFeature>,
		spaceID: Space.ID,
		global: ChromeAppearance,
		onPreview: @escaping (AppearanceOverride?) -> Void
	) {
		self.store = store
		self.spaceID = spaceID
		self.global = global
		self.onPreview = onPreview
	}

	internal var body: some View {
		// Reads the store here, not where the panel is presented, so each commit refreshes the panel.
		let organization = store.sidebar.organization
		if let space = organization.spaces[id: spaceID] {
			VStack(alignment: .leading, spacing: 0) {
				SpaceThemeEditor(
					choices: space.appearance ?? .init(),
					inherited: (organization.profiles[id: space.profileID]?.appearance ?? .init()).applied(to: global),
					offersMatchSite: MatchSiteBackground.isEnabled(),
					offersAccent: ChromeAccent.isEnabled(),
					onPreview: onPreview,
					onCommit: { store.send(.library(.ui(.changeOrganization(.setSpaceAppearance(spaceID, $0))))) },
					onClear: { store.send(.library(.ui(.changeOrganization(.setSpaceAppearance(spaceID, .init()))))) }
				)
			}
			.frame(width: SpaceThemeEditor.width)

			// The panel's handle sits above it, in place of most of the top padding.
			.padding([.horizontal, .bottom], 14)
			.padding(.top, 4)
		}
	}
}

/// A space's appearance while one of its sliders is dragged.
internal struct SpaceAppearancePreview: Equatable {
	internal let spaceID: Space.ID
	internal let override: AppearanceOverride

	internal init(
		spaceID: Space.ID,
		override: AppearanceOverride
	) {
		self.spaceID = spaceID
		self.override = override
	}
}

/// Holds the appearance a drag in the space's appearance panel previews (DEV-1407).
///
/// A drag sets it for every pointer event. Only the views that draw the appearance read it: the
/// window's chrome through `SelectedSpaceAppearance`, and the Library's space columns. As the
/// window's own state it re-evaluated the whole window for each event: the pager and every
/// mounted space's sidebar.
@MainActor
@Observable
internal final class SpaceAppearancePreviewModel {
	internal private(set) var preview: SpaceAppearancePreview?

	/// The theme a drag in the Create a Space page's theme panel has reached (DEV-1423). Read
	/// where `preview` is, so its drags cost the same.
	internal private(set) var draft: AppearanceOverride?

	internal init() {}

	/// Shows `draft` as the theme of the space being created, or the draft's chosen theme for nil.
	internal func showDraft(_ draft: AppearanceOverride?) {
		guard self.draft != draft else { return }

		self.draft = draft
	}

	/// Shows `preview`, or the space's saved appearance for nil. The same preview again changes nothing.
	internal func show(_ preview: SpaceAppearancePreview?) {
		guard self.preview != preview else { return }

		self.preview = preview
	}
}

/// The selected space's appearance over the window's chrome, with a drag in the appearance panel
/// standing in for the space's saved choices, and the Create a Space page's theme standing in for
/// the space's while that page shows (DEV-1423). It reads the preview and the draft in its own
/// body, so a drag or a choice re-evaluates this modifier and what draws the chrome's colors, not
/// the window's view.
internal struct SelectedSpaceAppearance: ViewModifier {
	private let store: StoreOf<MainFeature>
	private let preview: SpaceAppearancePreviewModel

	internal init(
		store: StoreOf<MainFeature>,
		preview: SpaceAppearancePreviewModel
	) {
		self.store = store
		self.preview = preview
	}

	internal func body(content: Content) -> some View {
		content.appearanceOverride(
			store.state.chromeAppearance(preview: preview.preview, draftPreview: preview.draft),
			transitionKey: store.sidebar.spaceID.rawValue,
			siteColor: MatchSiteBackground.isEnabled() ? store.siteChromeColor : nil
		)
	}
}

extension BrowserOrganization {
	/// The selected space's appearance, with a drag in progress standing in for its own choices.
	internal func appearance(
		ofSpace id: Space.ID,
		preview: SpaceAppearancePreview?
	) -> AppearanceOverride {
		guard
			let preview,
			preview.spaceID == id,
			let space = spaces[id: id]
		else { return appearance(ofSpace: id) }
		return preview.override.over(profiles[id: space.profileID]?.appearance)
	}
}
