import AppUI
import BrowserCore
import BrowserSurfaceClient
import SwiftUI
import ViewerItemFeature
import _ComposableArchitecture

public struct ViewerView: View {
	/// The tab a Peek was opened over, whose page blurs behind it (25 Nov 2026), in whichever pane
	/// shows it (DEV-1528).
	@Environment(\.browserRecedingPage)
	private var recedingPage

	/// What draws each pane's tab's Peeks inside its tab content (DEV-1529).
	@Environment(\.browserTabPeekSlot)
	private var tabPeekSlot

	public let store: StoreOf<ViewerFeature>
	private let surface: BrowserSurfaceClient
	private let onOpenEmptyPane: (UUID) -> Void

	/// A pane header's address was clicked: the command bar edits that pane's address (DEV-993).
	private let onEditAddress: (UUID) -> Void

	/// A pane header's link button was clicked: that pane's address is copied (DEV-995).
	private let onCopyURL: (UUID) -> Void
	private let draggedTabID: UUID?
	private let dropRefusal: (UUID, SplitDropEdge) -> SplitDropRefusal?
	private let onDropTab: (UUID, SplitDropEdge) -> Void

	/// Local development pages show the developer header (DEV-733).
	private let showsDeveloperHeader: Bool

	/// The developer header's device capture style, with its feature flag on (DEV-757).
	private let deviceCapture: DeviceCaptureStyle?
	private let onDeveloperHeader: (DeveloperHeaderAction, UUID) -> Void

	/// Off while Peek is open over the window: then a click selects no pane, as it focuses no page.
	@Environment(\.browserSurfaceIsInteractive)
	private var isInteractive

	/// Off while the window's chrome is disabled, as under the command bar: a click there
	/// dismisses it and selects no pane.
	@Environment(\.isEnabled)
	private var isEnabled

	/// With the sidebar hidden there's no margin above the card, so the loading line runs along
	/// the page's top edge instead.
	@Environment(\.browserPageIsFullBleed)
	private var isFullBleed

	/// Whether the first pane keeps its host from space to space (`BrowserPageSwap`); off, each
	/// pane has a view of its own, as before.
	@Environment(\.browserPageSwapKeepsHost)
	private var keepsLeadingHost

	/// Divider drags stay here; the store receives the shares once, when the drag ends.
	@SwiftUI.State
	private var dragFractions: [Double]?

	/// Counts the page's resizes while it's split, which is when the panes and the dividers are
	/// laid out from its size: each one renders them again. A count, not the size, so a size the
	/// page had before it was last split still renders.
	@SwiftUI.State
	private var splitResizes: Int

	/// The page's size as it changes. A pane alone doesn't use it, so a resize of an unsplit page,
	/// as on each frame of the Library's slide with live resize on, renders no pane again
	/// (29 Nov 2026): each `ViewerItemView` takes new closures, so it can't be skipped as unchanged.
	@SwiftUI.State
	private var measuredSize: UnrenderedValue<CGSize>

	public init(
		store: StoreOf<ViewerFeature>,
		surface: BrowserSurfaceClient,
		draggedTabID: UUID? = nil,
		dropRefusal: @escaping (UUID, SplitDropEdge) -> SplitDropRefusal? = { _, _ in .unavailable },
		onDropTab: @escaping (UUID, SplitDropEdge) -> Void = { _, _ in },
		onOpenEmptyPane: @escaping (UUID) -> Void = { _ in },
		onEditAddress: @escaping (UUID) -> Void = { _ in },
		onCopyURL: @escaping (UUID) -> Void = { _ in },
		showsDeveloperHeader: Bool = false,
		deviceCapture: DeviceCaptureStyle? = nil,
		onDeveloperHeader: @escaping (DeveloperHeaderAction, UUID) -> Void = { _, _ in }
	) {
		self.store = store
		self.surface = surface
		self.draggedTabID = draggedTabID
		self.dropRefusal = dropRefusal
		self.onDropTab = onDropTab
		self.onOpenEmptyPane = onOpenEmptyPane
		self.onEditAddress = onEditAddress
		self.onCopyURL = onCopyURL
		self.showsDeveloperHeader = showsDeveloperHeader
		self.deviceCapture = deviceCapture
		self.onDeveloperHeader = onDeveloperHeader
		self._dragFractions = .init(initialValue: nil)
		self._splitResizes = .init(initialValue: 0)
		self._measuredSize = .init(initialValue: .init(.zero))
	}

	private var fractions: [Double] {
		guard let dragFractions, dragFractions.count == store.panes.count else { return store.fractions }
		return dragFractions
	}

	public var body: some View {
		let _ = RenderTrace.body("ViewerView")
		paneStack(size: splitSize)

			// Takes the size offered, as the page shrinks too, whatever the panes' extents were.
			.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
			.onGeometryChange(for: CGSize.self) { $0.size } action: { size in
				measuredSize.value = size
				if store.isSplit { splitResizes &+= 1 }
			}
			.coordinateSpace(name: "split-view")
		.overlay {
			SplitDropZones(
				draggedTabID: draggedTabID,
				refusal: dropRefusal,
				onDrop: onDropTab
			)
		}
		.onGeometryChange(for: ViewerFeature.Capacity.self) { geometry in
			.init(size: geometry.size)
		} action: { capacity in
			store.send(.ui(.capacityChanged(capacity)))
		}
		.onChange(of: store.activePaneID) { _, id in

			// A pane in reading mode gives the keyboard to its reader instead (DEV-1028).
			guard let item = store.panes[id: id]?.item, item.reader == nil, let tabID = item.tab?.id else { return }
			surface.focus(tabID)
		}
	}

	/// The size the split's panes are laid out at: measured, current as the page splits too. Reading
	/// the count renders the panes again when a split page resizes.
	private var splitSize: CGSize {
		_ = splitResizes
		return measuredSize.value
	}

	private func paneStack(size: CGSize) -> some View {
		let horizontal = store.orientation == .horizontal
		let length = horizontal ? size.width : size.height
		let extents = SplitLayout.extents(fractions, length: length)
		let isSplit = store.isSplit
		let layout: AnyLayout = horizontal
		? AnyLayout(HStackLayout(spacing: 0))
		: AnyLayout(VStackLayout(spacing: 0))
		let panes = store.scope(state: \.panes, action: \.panes).enumerated().map { index, pane in
			PaneEntry(id: keepsLeadingHost && index == 0 ? PaneEntry.leadingID : pane.id, index: index, pane: pane)
		}
		return layout {
			ForEach(panes) { entry in
				let index = entry.index
				let pane = entry.pane
				if index > 0 { divider(after: index - 1, length: length, horizontal: horizontal) }
				// Until the page is measured, the panes share it evenly.
				let extent: CGFloat? = isSplit && length > 0 ? extents[safe: index].map { CGFloat($0) } : nil
				paneView(pane)
					.frame(
						width: horizontal ? extent : nil,
						height: horizontal ? nil : extent
					)
			}
		}
	}

	/// A pane's tab portal (DEV-1529): the pane's card, its focus ring and its loading line, around
	/// the tab content it shows, which is the tab's page with its headers and, over them, the tab's
	/// Peeks. A tab switch puts another tab's content here, Peeks and all.
	private func paneView(_ pane: StoreOf<ViewerPaneFeature>) -> some View {
		let _ = RenderTrace.body("ViewerPane")
		let headers = BrowserPeekPaneHeaders(showsDeveloperHeaders: showsDeveloperHeader, isSplit: store.isSplit)
		let showsHeader = headers.showsDeveloperHeader(over: pane.item.navigation.url)
		let tabID = pane.item.tab?.id

		// Only the page behind a Peek stops taking input: the other panes of a Split View still
		// do (DEV-1536 (a), Max, 12 Dec 2026).
		let isInteractive: Bool = Self.paneIsInteractive(
			windowIsInteractive: isInteractive,
			isBehindPeek: recedingPage?.isShown(inPane: pane.id, tabID: tabID) == true
		)
		return VStack(spacing: 0) {
			Group {
				if showsHeader {
					DeveloperHeader(
						url: pane.item.navigation.url,
						isActive: store.activePaneID == pane.id,
						send: { onDeveloperHeader($0, pane.id) },
						onClose: store.isSplit ? { store.send(.ui(.closePane(pane.id))) } : nil,
						deviceCapture: deviceCapture
					)
				} else if store.isSplit {
					paneHeader(pane)
				}
			}
			.hiddenWhilePageAreaMoves()
			ViewerItemView(
				store: pane.scope(state: \.item, action: \.item),
				surface: surface,
				onFocus: {
					guard store.activePaneID != pane.id else { return }
					store.send(.ui(.focus(pane.id)))
				},
				isFocused: store.activePaneID == pane.id,
				showsLoading: false,
				squaresTopCorners: showsHeader
			)
		}

		// A click anywhere in a pane selects it, the page's included, and still reaches what's
		// under the pointer (DEV-993).
		.background {
			if store.isSplit, isInteractive, isEnabled {
				PaneClickMonitor {
					guard store.activePaneID != pane.id else { return }
					store.send(.ui(.focus(pane.id)))
				}
			}
		}
		.browserPageCard()

		// In the margin above the card, centred on it; along the page's top edge without one.
		.overlay(alignment: .top) {
			BrowserLoadingLine(isLoading: pane.item.navigation.isLoading)
				.offset(y: isFullBleed ? 0 : -(BrowserMetrics.PageCard.inset + BrowserMetrics.LoadingLine.height) / 2)
				.hiddenWhilePageAreaMoves()
		}
		.overlay {
			if store.isSplit, store.activePaneID == pane.id {
				RoundedRectangle(cornerRadius: BrowserMetrics.PageCard.cornerRadius, style: .continuous)
					.strokeBorder(BrowserTheme.accent, lineWidth: 1.5)
					.hiddenWhilePageAreaMoves()
					.allowsHitTesting(false)
			}
		}
		.commandBarPaneAnchor(isActive: store.isSplit && store.activePaneID == pane.id)

		// The engine's page blurs its own layer behind an open Peek; SwiftUI's blur in
		// `browserRecedesBehindPeek` doesn't reach it. The pane's host keeps its view from tab to
		// tab, so the blur follows the tab it shows (DEV-1528): set in the same update that puts
		// the other tab's page in the host, so no other tab is ever drawn blurred.
		.environment(
			\.browserSurfaceBlurRadius,
			recedingPage?.isShown(inPane: pane.id, tabID: pane.item.tab?.id) == true ? BrowserMetrics.Peek.backgroundBlurRadius : 0
		)
		.environment(\.browserSurfaceBlurOwner, recedingPage?.peekID(inPane: pane.id, tabID: pane.item.tab?.id))
		.browserRecedesBehindPeek(paneID: pane.id, tabID: pane.item.tab?.id)
		.environment(\.browserSurfaceIsInteractive, isInteractive)

		// Under a Peek, only the Peek is there for VoiceOver, as only it takes clicks.
		.accessibilityHidden(!isInteractive)

		// The tab's Peeks, in its tab content, over the page behind and not scaled or blurred with
		// it: they come and go with the tab this pane shows (DEV-1529).
		.overlay {
			if let tabPeekSlot, let tabID {
				tabPeekSlot(.init(paneID: pane.id, tabID: tabID, headers: headers))
			}
		}
		.browserPeekPaneBounds(pane.id)

		// Which header a page here has, for a Peek opened as a tab with a pinch (29 Nov 2026).
		.browserPeekPaneHeaders(pane.id, headers)

		// A space transition moves each pane's page as a card of its own: a pane leaves no place
		// behind it (DEV-1537).
		.environment(\.browserPageKeepsPlaceWhileMoving, SpaceTransitionPlace.keepsPlace(isSplit: store.isSplit))
	}

	/// Whether a pane takes input: while its window does, unless it's the page behind a Peek.
	public static func paneIsInteractive(
		windowIsInteractive: Bool,
		isBehindPeek: Bool
	) -> Bool {
		windowIsInteractive && !isBehindPeek
	}

	private func paneHeader(_ pane: StoreOf<ViewerPaneFeature>) -> some View {
		let navigation = pane.item.navigation
		let generation = pane.item.generation
		let tabID = pane.item.tab?.id
		let selectHistory: (Int) -> Void = { entryID in
			guard let tabID else { return }
			pane.send(.item(.ui(.selectHistory(
				tabID: tabID,
				generation: generation,
				history: navigation.history,
				entryID: entryID
			))))
		}

		// Equal flexible sides keep the host centered in the pane.
		return HStack(spacing: 0) {
			HStack(spacing: 2) {
				BrowserHistoryControl(
					navigation: navigation,
					direction: .back,
					navigate: { pane.send(.item(.ui(.command(.back)))) },
					select: selectHistory
				)
				BrowserHistoryControl(
					navigation: navigation,
					direction: .forward,
					navigate: { pane.send(.item(.ui(.command(.forward)))) },
					select: selectHistory
				)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			paneTitle(pane)
				.layoutPriority(1)
			HStack(spacing: 2) {
				// As in the sidebar's address bar, shown whenever the pane shows a page (DEV-995).
				if pane.item.tab != nil, let url = pane.item.navigation.url {
					PaneHeaderActions(
						url: url,
						isActive: store.activePaneID == pane.id,
						onActivate: { store.send(.ui(.focus(pane.id))) },
						onCopy: { onCopyURL(pane.id) },
						// The pane's own reading mode (DEV-1028).
						readingMode: pane.item.isReadable || pane.item.reader != nil
						? .init(isReading: pane.item.reader != nil) { pane.send(.item(.ui(.readerToggled))) }
						: nil
					)
				}
				Button { store.send(.ui(.closePane(pane.id))) } label: { Image(systemName: "xmark") }
					.help(String.localized(.appUI.split.closePane))
					.accessibilityLabel(String.localized(.appUI.split.closePane))
			}
			.frame(maxWidth: .infinity, alignment: .trailing)
		}
		.buttonStyle(BrowserToolbarButtonStyle())
		.font(.system(size: BrowserMetrics.PaneHeader.symbolSize, weight: .medium))
		.foregroundStyle(BrowserTheme.secondary)
		.padding(.horizontal, BrowserMetrics.PaneHeader.horizontalPadding)
		.frame(height: BrowserMetrics.PaneHeader.height)
	}

	private func paneTitle(_ pane: StoreOf<ViewerPaneFeature>) -> some View {
		let isEmpty = pane.item.tab == nil
		let url = pane.item.navigation.url
		return Button {
			store.send(.ui(.focus(pane.id)))

			// As the sidebar's address does: an empty pane asks for a page, a page's address opens
			// the command bar on it (DEV-993).
			if isEmpty {
				onOpenEmptyPane(pane.id)
			} else {
				onEditAddress(pane.id)
			}
		} label: {
			Group {
				// The whole address without its scheme, the host always shown (DEV-993).
				if !isEmpty, let url {
					PaneAddress(url: url)
				} else {
					Text(isEmpty ? String.localized(.appUI.url.search) : pane.item.navigation.title)
						.lineLimit(1)
				}
			}
			.font(.system(size: BrowserMetrics.PaneHeader.hostFontSize))
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(store.activePaneID == pane.id ? .isSelected : [])
	}

	private func divider(
		after index: Int,
		length: CGFloat,
		horizontal: Bool
	) -> some View {
		let extents = SplitLayout.extents(fractions, length: length)
		let share = fractions[safe: index] ?? 0
		return Rectangle()
			.fill(.clear)
			.contentShape(.rect)
			.frame(
				width: horizontal ? SplitLayout.dividerLength : nil,
				height: horizontal ? nil : SplitLayout.dividerLength
			)
			.pointerStyle(horizontal ? .columnResize : .rowResize)
			.gesture(
				DragGesture(minimumDistance: 1, coordinateSpace: .named("split-view"))
					.onChanged { value in
						guard length > SplitLayout.dividerLength else { return }

						let delta = horizontal ? value.translation.width : value.translation.height
						dragFractions = SplitLayout.resize(store.fractions, divider: index, by: delta, length: length)
					}
					.onEnded { _ in
						if let dragFractions { store.send(.ui(.resize(dragFractions))) }
						dragFractions = nil
						store.send(.ui(.resizeEnded))
					}
			)
			.onTapGesture(count: 2) {
				store.send(.ui(.equalize))
				store.send(.ui(.resizeEnded))
			}
			.accessibilityElement()
			.accessibilityLabel(String.localized(.appUI.split.divider))
			.accessibilityValue(Text(share, format: .percent.precision(.fractionLength(0))))
			.accessibilityHint(String.localized(.appUI.split.dividerHint))
			.accessibilityAdjustableAction { direction in
				let step = (extents.reduce(0, +)) * 0.05
				let delta = direction == .increment ? step : -step
				store.send(.ui(.resize(SplitLayout.resize(store.fractions, divider: index, by: delta, length: length))))
				store.send(.ui(.resizeEnded))
			}
	}
}

extension Array {
	fileprivate subscript(safe index: Int) -> Element? {
		indices.contains(index) ? self[index] : nil
	}
}

/// A pane as the split lays it out.
///
/// The first pane keeps one view, whichever pane it is: each space's pane has its own identity, so
/// changing space made a new page host and took the old one, and its page, out of the window at
/// once, which showed an empty card until the new page had drawn (29 Nov 2026). In one host the
/// engine keeps the old page over the new one until the new one has drawn. A page split to the
/// right, or the first pane left when a split closes, keeps its host as before. Only with
/// `ARX_PAGE_SWAP_HOLD` on; off, every pane is identified by its own ID.
private struct PaneEntry: Identifiable {
	static let leadingID: UUID = .init(uuidString: "00000000-0000-0000-0000-00000000A110")!

	let id: UUID
	let index: Int
	let pane: StoreOf<ViewerPaneFeature>
}
