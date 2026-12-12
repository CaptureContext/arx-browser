import AppUI
import BrowserCore
import BrowserSurfaceClient
import SwiftUI
import ViewerItemFeature
import _ComposableArchitecture

public struct PeekView: View {
	public let store: StoreOf<PeekFeature>
	private let surface: BrowserSurfaceClient

	/// Whether there's room above the card for the loading line, as above a page card; without
	/// it the line runs along the card's top edge.
	private let loadingLineSitsAbove: Bool

	@FocusState
	private var locationIsFocused: Bool

	@SwiftUI.State
	private var isEditingLocation: Bool

	@Environment(\.browserShowsDeveloperHeaders)
	private var showsDeveloperHeaders

	public init(
		store: StoreOf<PeekFeature>,
		surface: BrowserSurfaceClient,
		loadingLineSitsAbove: Bool = true
	) {
		self.store = store
		self.surface = surface
		self.loadingLineSitsAbove = loadingLineSitsAbove
		self._isEditingLocation = .init(initialValue: false)
	}

	public var body: some View {
		let _ = RenderTrace.body("PeekView")
		HStack(alignment: .top, spacing: BrowserMetrics.Peek.controlsSpacing) {
			page
			// Covered by a Peek over it (DEV-1534), the card is the page behind: no buttons.
			controls
				.opacity(store.isCovered ? 0 : 1)
				.allowsHitTesting(!store.isCovered)
				.accessibilityHidden(store.isCovered)
		}
		.onChange(of: store.locationFocusRequest) { isEditingLocation = true }
		.disabled(store.phase != .idle || store.isCovered)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(String.localized(.appUI.peek.title))
	}

	/// Beside the page rather than above it, so the page keeps all of its own space.
	private var controls: some View {
		VStack(spacing: BrowserMetrics.Peek.Control.spacing) {
			control(String.localized(.appUI.peek.close), symbol: "xmark") {
				store.send(.ui(.close))
			}
			control(String.localized(.appUI.peek.openTab), symbol: "arrow.up.left.and.arrow.down.right") {
				store.send(.ui(.promote(.tab)))
			}
			control(
				store.isTemporary || store.canMoveTabToLittleArx
				? String.localized(.appUI.peek.openLittle)
				: String.localized(.appUI.peek.existingLittleUnavailable),
				symbol: "macwindow"
			) {
				store.send(.ui(.promote(.littleArx)))
			}
			.disabled(!store.isTemporary && !store.canMoveTabToLittleArx)
			.accessibilityLabel(String.localized(.appUI.peek.openLittle))
		}

		// Half a step below the card's top edge (DEV-1424).
		.padding(.top, BrowserMetrics.Peek.Control.topInset)

		// Beside the page window as a pinch grows it, fading out (29 Nov 2026).
		.browserPeekControlsFollowPage()
	}

	private func control(
		_ title: String,
		symbol: String,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) { Image(systemName: symbol) }
			.buttonStyle(BrowserPeekControlStyle(hint: title))
			.accessibilityLabel(title)
	}

	/// The address only takes room while it is being edited, from Peek's own location command.
	private var locationRow: some View {
		HStack(spacing: 8) {
			history(.back)
			history(.forward)
			TextField(
				String.localized(.appUI.peek.location),
				text: Binding(
					get: { store.location },
					set: { store.send(.ui(.locationChanged($0))) }
				)
			)
			.textFieldStyle(.plain)
			.focused($locationIsFocused)
			.onSubmit {
				store.send(.ui(.previewLocation))
				isEditingLocation = false
			}
			.onExitCommand { isEditingLocation = false }
			.onAppear { locationIsFocused = true }
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
	}

	private var page: some View {
		VStack(spacing: 0) {
			// Only the rows above the page sit on the material (DEV-1173): the page allows vibrancy,
			// so on a material AppKit blends it into the material's gray instead of drawing it.
			if isEditingLocation || store.error != nil {
				VStack(spacing: 0) {
					if isEditingLocation { locationRow }
					if let error = store.error {
						Text(error)
							.foregroundStyle(.red)
							.padding(8)
					}
				}
				.frame(maxWidth: .infinity)
				.background(.regularMaterial)
			}

			// A local page has its developer header in the card too, acting on the Peek's own tab
			// (DEV-1535), as the pane draws it over the page once the Peek is a tab.
			if showsDeveloperHeader {
				DeveloperHeader(
					url: store.viewer.navigation.url,
					isActive: true,
					send: { store.send(.ui(.developerHeader($0))) },
					showsSplitMenu: false
				)
				.frame(maxWidth: .infinity)
				.background(.regularMaterial)
			}
			ViewerItemView(
				store: store.scope(state: \.viewer, action: \.viewer),
				surface: surface,

				// The card has Arx's loading line (DEV-1424), not the page's own spinner.
				showsLoading: false,
				squaresTopCorners: showsDeveloperHeader
			)

				// Added to the host's, so a page in full screen elsewhere stays there (DEV-949). A
				// page handed to its tab where it is stays until the tab takes it (29 Nov 2026).
				.transformEnvironment(\.suppressedBrowserTabs) { [phase = store.phase, keepsPage = store.handsOver, tabID = store.tab.id] tabs in
					if phase == .releasing, !keepsPage { tabs.insert(tabID) }
				}
				.environment(\.yieldingBrowserTabs, yieldingTabs)
				.environment(\.browserSurfaceYielded, yielded)

				// The tab's page shows through from under the card as it takes the page.
				.transformEnvironment(\.browserPageFillOpacity) { [isYielding = store.isYielding] opacity in
					if isYielding { opacity = 0 }
				}
				.environment(\.browserUnhandledEscape, unhandledEscape)

				// The page blurs a little as the card closes over it, as the card's own parts do
				// (DEV-1509), and further while it loads, coming into focus once it has (DEV-1424,
				// 12 Dec 2026): its own layer's filter, which SwiftUI's blur doesn't reach.
				// While a pinch is on this card, the page blurs as the fingers close, a frame at a
				// time (12 Dec 2026, Max: an interactive dismissal didn't blur the content).
				.modifier(PeekPinchBlur(
					peekID: store.id,
					radius: pageBlurRadius,
					followsPinch: !store.isDismissed && !isLoadingBlurred
				))
				.environment(\.browserSurfaceBlurEaseIn, BrowserPeekMotion.closeDuration)
				.environment(\.browserSurfaceBlurEasesOut, true)
		}

		// The corners, outline, ground and shadow a pinch gives the page.
		.browserPeekPageWindow()

		// As over a page card: in the margin above the card, centred on it, or along its top
		// edge where there's no margin.
		.overlay(alignment: .top) {
			BrowserLoadingLine(isLoading: store.viewer.navigation.isLoading)
				.offset(y: loadingLineSitsAbove ? -(BrowserMetrics.PageCard.inset + BrowserMetrics.LoadingLine.height) / 2 : 0)
		}
	}

	/// The card's page blurs while it's on its way (`ARX_PEEK_LOADING_BLUR`, read as it's used,
	/// so Settings turns it on and off without a relaunch), a little as the card closes, and as the
	/// page behind a Peek does while another Peek is open over it (DEV-1534).
	private var pageBlurRadius: CGFloat {
		if store.isDismissed { return BrowserMetrics.Peek.dismissalBlurRadius }
		if store.isCovered { return BrowserMetrics.Peek.backgroundBlurRadius }
		if isLoadingBlurred { return BrowserMetrics.Peek.loadingContentBlurRadius }
		return 0
	}

	private var isLoadingBlurred: Bool {
		store.isLoadingPage && FeatureFlag.peekLoadingBlur.isOn()
	}



	/// Whether the card's page is local and the developer header is on (DEV-1535).
	private var showsDeveloperHeader: Bool {
		showsDeveloperHeaders && LocalDevelopment.isLocal(store.viewer.navigation.url)
	}

	/// The page the card is handing to its tab, which the card then neither holds nor lets go.
	private var yieldingTabs: Set<BrowserCore.Tab.ID> {
		store.isYielding ? [store.tab.id] : []
	}

	/// The card goes once its tab has the page.
	private var yielded: BrowserSurfaceYieldHandler? {
		guard store.isYielding else { return nil }

		return { [store] _ in store.send(.ui(.pageHandedOver)) }
	}

	private var unhandledEscape: BrowserUnhandledEscapeHandler {
		{ sourceIsCurrent in
			guard store.phase == .idle else { return false }

			let id = store.id
			let tabID = store.tab.id
			let generation = store.viewer.generation
			Task { @MainActor in
				guard
					sourceIsCurrent(),
					store.id == id,
					store.tab.id == tabID,
					store.viewer.generation == generation,
					store.phase == .idle
				else { return }

				store.send(.ui(.close))
			}
			return true
		}
	}

	private func history(
		_ direction: BrowserCore.BrowserNavigation.HistoryDirection
	) -> some View {
		let item = store.viewer
		return BrowserHistoryControl(
			navigation: item.navigation,
			direction: direction,
			navigate: { store.send(.viewer(.ui(.command(direction == .back ? .back : .forward)))) },
			select: { entryID in
				guard let tabID = item.tab?.id else { return }
				store.send(.viewer(.ui(.selectHistory(
					tabID: tabID,
					generation: item.generation,
					history: item.navigation.history,
					entryID: entryID
				))))
			}
		)
	}
}

/// The card's page blur, or, while a pinch has this card (`BrowserPeekPinchMotion.ownerID`, which
/// changes once a pinch), the close's blur scaled by the pinch's own fader as the fingers close.
/// A closed card's blur eases on as a close's does, and a page still loading keeps its own. Read
/// here, a leaf, so a pinch's first frame renders nothing else of the card.
private struct PeekPinchBlur: ViewModifier {
	let peekID: UUID
	let radius: CGFloat
	let followsPinch: Bool

	@Environment(\.browserPeekPinchMotion)
	private var motion

	@Environment(\.browserPeekCloseBlurFader)
	private var closeBlurFader

	func body(content: Content) -> some View {
		let _ = RenderTrace.body("PeekPinchBlur")
		let fader: BrowserSurfaceBlurFader? = followsPinch && motion?.ownerID == peekID ? closeBlurFader : nil
		content
			.environment(\.browserSurfaceBlurRadius, fader == nil ? radius : BrowserMetrics.Peek.dismissalBlurRadius)
			.environment(\.browserSurfaceBlurFader, fader)
	}
}

extension EnvironmentValues {
	/// Blurs a Peek's own page as a pinch closes it, a frame at a time: the pinch sets its
	/// `fraction` from how far the fingers have closed (`BrowserPeekPinch.restoration(scale:)`).
	@Entry
	public var browserPeekCloseBlurFader: BrowserSurfaceBlurFader? = nil
}
