import BrowserCore
import SwiftUI

/// The same sample browser stays in place across the sidebar, Peek and Split exercises.
internal struct TourTabPractice: View {
	private typealias Tab = TourSample.Tab

	private let demo: TourDemo
	private let practice: TourPractice
	private let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		demo: TourDemo,
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.practice = practice
		self.send = send
	}

	internal var body: some View {
		GeometryReader { proxy in
			canvas(proxy.size)
		}
		.sidebarDragPreviewHost()
		.animation(reduceMotion ? nil : .smooth(duration: 0.32), value: practice.sidebar)
		.animation(reduceMotion ? nil : .smooth(duration: 0.30), value: practice.activePair)
		.animation(reduceMotion ? nil : .smooth(duration: 0.23), value: practice.peeking)
	}

	private var toolbar: some View {
		HStack(spacing: 8) {
			TourWindowLights()
			Button {
				send(.toggleSidebar)
			} label: {
				Image(systemName: "sidebar.left")
			}
			.accessibilityLabel(String.localized(.appUI.sidebar.toggle))
			.help(String.localized(.appUI.sidebar.toggleHelp))
			.keyboardShortcut("s", modifiers: .command)
			.tourTarget(practice.sidebar != .restored, radius: BrowserMetrics.Toolbar.buttonCornerRadius)
			Spacer(minLength: 6)
			if !practice.closed.isEmpty && practice.sidebar != .hidden {
				Button {
					send(.reopen)
				} label: {
					Image(systemName: "arrow.uturn.backward")
				}
				.accessibilityLabel(String.localized(.appUI.archive.reopenLast))
				.help(String.localized(.appUI.archive.reopenLast))
				.keyboardShortcut("t", modifiers: [.shift, .command])
			}
		}
		.font(.system(size: BrowserMetrics.Toolbar.symbolSize))
		.foregroundStyle(BrowserTheme.text)
		.buttonStyle(BrowserToolbarButtonStyle())
		.padding(.leading, BrowserMetrics.Sidebar.horizontalPadding + 9)
		.padding(.trailing, BrowserMetrics.Sidebar.horizontalPadding + 2)
		.frame(height: 27)
		.padding(.top, 9)
	}

	private var peekControls: some View {
		VStack(spacing: BrowserMetrics.Peek.Control.spacing) {
			Button {
				send(.dismiss)
			} label: {
				Image(systemName: "xmark")
			}
			.buttonStyle(BrowserPeekControlStyle(hint: String.localized(.appUI.peek.close)))
			.accessibilityLabel(String.localized(.appUI.peek.close))
			if demo == .splitView {
				Button {
					send(.split)
				} label: {
					Image(systemName: BrowserCommand.newSplit.symbol)
				}
				.buttonStyle(BrowserPeekControlStyle(hint: String.localized(.appUI.automation.openSplit)))
				.tourTarget(true, radius: 13)
				.accessibilityLabel(String.localized(.appUI.automation.openSplit))
				.keyboardShortcut("=", modifiers: [.control, .shift])
			}
		}
	}

	private var separateButton: some View {
		Button {
			send(.separate)
		} label: {
			Image(systemName: "xmark").frame(width: 24, height: 24)
		}
		.buttonStyle(.arx(.plain))
		.accessibilityLabel(String.localized(.appUI.split.separate))
		.help(String.localized(.appUI.split.separate))
		.padding(6)
	}

	private func canvas(_ size: CGSize) -> some View {
		let inset: CGFloat = TourLayout.pageInset
		let sidebar: CGFloat = (size.width * 0.295).rounded()
		let hidden: Bool = practice.sidebar == .hidden
		let leading: CGFloat = hidden ? inset : sidebar
		let top: CGFloat = hidden ? BrowserMetrics.Toolbar.height + inset : inset
		let page: CGRect = .init(
			x: leading, y: top,
			width: size.width - leading - inset, height: size.height - top - inset
		)
		let pair: TourPractice.Pair? = practice.activePair
		let half: CGFloat = (page.width - inset) / 2
		let left: CGRect = .init(
			x: page.minX, y: page.minY,
			width: pair == nil ? page.width : half, height: page.height
		)
		let peek: CGRect = BrowserMetrics.Peek.frame(inPane: page)
		let peekWidth: CGFloat = peek.width - BrowserMetrics.Peek.Control.size - BrowserMetrics.Peek.controlsSpacing
		let right: CGRect = pair == nil
		? CGRect(
			x: peek.minX,
			y: peek.minY,
			width: peekWidth,
			height: peek.height
		)
		: CGRect(
			x: page.maxX - half,
			y: page.minY,
			width: half,
			height: page.height
		)
		let paneID: UUID = Tab.sidebarWidth.tabID

		return ZStack(alignment: .topLeading) {
			TourPracticeSidebar(
				demo: demo,
				practice: practice,
				send: send
			)
				.frame(width: sidebar, height: size.height)
				.offset(x: hidden ? -sidebar : 0)
				.allowsHitTesting(!hidden)
				.accessibilityHidden(hidden)
				.frame(
					width: size.width,
					height: size.height,
					alignment: .leading
				)
				.overlay(alignment: .topLeading) { toolbar.frame(width: sidebar) }
				.practiceChrome()

			pane(pair?.left ?? practice.selected, frame: left)
				.browserRecedesBehindPeek(paneID: paneID, tabID: nil)
				.environment(
					\.browserRecedingPage,
					practice.peeking ? BrowserRecedingPage(paneID: paneID, tabID: nil) : nil
				)
				.overlay {
					if practice.peeking {
						Color.clear.contentShape(.rect).onTapGesture { send(.dismiss) }
					}
				}
				.offset(x: left.minX, y: left.minY)
			if practice.peeking || pair != nil {
				pane(pair?.right ?? .peekSpec, frame: right)
					.shadow(
						color: .black.opacity(practice.peeking ? 0.22 : 0),
						radius: 16,
						y: 7
					)
					.overlay(alignment: .topTrailing) {
						if pair != nil { separateButton }
					}
					.offset(x: right.minX, y: right.minY)
					.transition(.scale(scale: BrowserMetrics.Peek.originScale, anchor: .leading).combined(
						with: .opacity
					))
			}
			if practice.peeking {
				peekControls
					.offset(x: right.maxX + BrowserMetrics.Peek.controlsSpacing, y: right.minY + 18)
					.transition(.opacity)
			}
		}
		.frame(
			width: size.width,
			height: size.height,
			alignment: .topLeading
		)
	}

	private func pane(
		_ tab: Tab?,
		frame: CGRect
	) -> some View {
		let focused: Bool = practice.selected == tab
		return VStack(spacing: 0) {
			if let tab {
				TourPracticeDocument(
					tab: tab,
					compact: practice.activePair != nil,
					canPeek: practice.canPeek,
					canRestore: !practice.tabs.contains(.sidebarWidth) && practice.activePair == nil,
					send: send
				)
				.id(tab)
				.transition(.opacity)
			} else {
				VStack(spacing: 8) {
					ForEach(Tab.allCases, id: \.self) { option in
						Button(option.item.title) { send(.select(option)) }
							.buttonStyle(.arx(.secondary, size: .large))
							.tourTarget(option == .sidebarWidth && !practice.tabs.contains(option))
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
		.frame(
			width: frame.width,
			height: frame.height,
			alignment: .topLeading
		)
		.tourPaper()
		.browserPageCard(cornerRadius: TourPracticeChrome.pageRadius)
		.overlay {
			if let tab, practice.activePair != nil {
				Button {
					send(.select(tab))
				} label: {
					Color.clear.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.keyboardShortcut(focused ? nil : KeyboardShortcut("]", modifiers: [.control, .shift]))
				.accessibilityLabel(tab.item.title)
				.accessibilityAddTraits(focused ? .isSelected : [])
				.overlay {
					RoundedRectangle(cornerRadius: TourPracticeChrome.pageRadius, style: .continuous)
						.strokeBorder(Color.accentColor, lineWidth: focused ? 2 : 0)
						.allowsHitTesting(false)
				}
			}
		}
	}
}
