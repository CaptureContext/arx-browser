import AppKit
import SwiftUI

internal struct TourCommandPractice: View {
	private typealias Tab = TourSample.Tab

	private let practice: TourPractice
	private let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var query: String = ""

	internal init(
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.practice = practice
		self.send = send
	}

	internal var body: some View {
		ZStack {
			browser
				.allowsHitTesting(!practice.commandVisible)
				.accessibilityHidden(practice.commandVisible)
				.disabled(practice.commandVisible)

			if practice.commandVisible {
				RoundedRectangle(cornerRadius: TourPracticeChrome.radius, style: .continuous)
					.fill(.black.opacity(0.17))
					.onTapGesture { send(.dismiss) }
					.accessibilityHidden(true)
				CommandBar(
					query: $query,
					selectedID: selection,
					results: results,
					placeholder: String.localized(.appUI.url.search),
					actionsKey: nil,
					maximumResultsHeight: 212,
					onSelect: { id in
						if let tab = Tab(rawValue: id) { send(.choose(tab)) }
					},
					onDismiss: { send(.dismiss) }
				)
				.frame(width: 548)
				.autocorrectionDisabled()
				.writingToolsBehavior(.disabled)
				.transition(.scale(scale: 0.98).combined(with: .opacity))
			}
		}
		.animation(reduceMotion ? nil : .smooth(duration: 0.2), value: practice.commandVisible)
		.onChange(of: practice.commandVisible) { _, visible in
			if !visible { query = "" }
		}
		.onChange(of: query) { _, _ in
			guard practice.commandVisible else { return }
			send(.highlight(results.first.flatMap { Tab(rawValue: $0.id) }, keyboard: false))
		}
	}

	private var browser: some View {
		let tab: Tab = practice.selected ?? .plan
		return VStack(spacing: 0) {
			HStack(spacing: 5) {
				TourWindowLights()
				Spacer()
				Button {
					send(.openCommand)
				} label: {
					HStack(spacing: 7) {
						Image(systemName: "magnifyingglass")
							.font(.system(size: 11, weight: .medium))
						Text(verbatim: tab.host)
					}
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(BrowserTheme.secondary)
					.frame(width: 310, height: 29)
					.background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized(.appUI.command.openCommands))
				.help(String.localized(.appUI.command.openCommands))
				.tourTarget(!practice.commandVisible && !practice.completed, radius: 10)
				Spacer()
				arrow(-1, from: tab)
				arrow(1, from: tab)
			}
			.padding(.leading, 17)
			.padding(.trailing, 12)
			.frame(height: 47)

			HStack(spacing: 28) {
				VStack(alignment: .leading, spacing: 15) {
					Text(verbatim: tab.host.uppercased())
						.font(.system(size: 11, weight: .semibold))
						.tracking(1.35)
						.foregroundStyle(.secondary)
					Text(verbatim: tab.item.title)
						.font(.system(size: 35, weight: .semibold))
						.tracking(-0.9)
						.lineLimit(2)
						.minimumScaleFactor(0.8)
					Text(verbatim: summary(tab))
						.font(.system(size: 16))
						.foregroundStyle(.primary.opacity(0.75))
						.lineSpacing(5)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.accessibilityElement(children: .combine)
				swatches(tab)
					.frame(width: 316, height: 238)
					.accessibilityHidden(true)
			}
			.padding(.horizontal, 35)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.contentTransition(.opacity)
			.animation(reduceMotion ? nil : .smooth(duration: 0.25), value: tab)
			.tourPaper()
			.browserPageCard(cornerRadius: TourPracticeChrome.pageRadius)
			.padding([.horizontal, .bottom], TourLayout.pageInset)
		}
		.practiceChrome(tint: .init(hue: 210, intensity: 0.08))
	}

	private var selection: Binding<String?> {
		Binding(
			get: { practice.highlighted?.rawValue },
			set: { id in
				let tab: Tab? = id.flatMap(Tab.init(rawValue:))
				let key: NSEvent? = NSApp.currentEvent
				let keyboard: Bool = key?.type == .keyDown && (key?.keyCode == 125 || key?.keyCode == 126)
				send(.highlight(tab, keyboard: keyboard))
			}
		)
	}

	/// Filtering never leaves this view, even when there are no matches.
	private var results: [CommandBarResult] {
		let term: String = query.trimmingCharacters(in: .whitespacesAndNewlines)
		return Tab.allCases.compactMap { tab in
			let item: SidebarItem = tab.item
			guard term.isEmpty || item.title.localizedCaseInsensitiveContains(term)
				|| tab.host.localizedCaseInsensitiveContains(term)
			else { return nil }
			return .init(
				id: tab.rawValue,
				title: item.title,
				subtitle: tab.host,
				actionTitle: String.localized(.appUI.onboarding.tour.sample.command.switchToTab),
				symbol: item.symbol,
				tint: item.tint,
				siteIconFetch: .storedOnly
			)
		}
	}

	private func arrow(
		_ delta: Int,
		from tab: Tab
	) -> some View {
		let tabs: [Tab] = Tab.allCases
		let index: Int = tabs.firstIndex(of: tab) ?? 0
		let destination: Tab = tabs[(index + delta + tabs.count) % tabs.count]
		return Button {
			send(.select(destination))
		} label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
				.font(.system(size: 13, weight: .semibold))
				.foregroundStyle(BrowserTheme.text)
		}
		.buttonStyle(BrowserToolbarButtonStyle())
		.accessibilityLabel(
			delta < 0 ? String.localized(.appUI.menu.previousTab) : String.localized(.appUI.menu.nextTab)
		)
		.help(destination.item.title)
	}

	private func summary(_ tab: Tab) -> String {
		switch tab {
		case .plan: String.localized(.appUI.onboarding.defaultBrowser.sample.summary)
		case .sidebarWidth: String.localized(.appUI.onboarding.tour.sample.page.body)
		case .peekSpec: String.localized(.appUI.onboarding.tour.sample.peek.body1)
		case .pullRequests: String.localized(.appUI.onboarding.defaultBrowser.sample.item1)
		}
	}

	private func swatches(_ tab: Tab) -> some View {
		let shift: Double = Double(Tab.allCases.firstIndex(of: tab) ?? 0) * 0.24
		let hues: [Double] = [0.65, 0.55, 0.42, 0.10, 0.01]
		return ZStack {
			ForEach(hues.indices, id: \.self) { index in
				let hue: Double = (hues[index] + shift).truncatingRemainder(dividingBy: 1)
				VStack(spacing: 0) {
					ForEach(0..<4, id: \.self) { shade in
						Color(
							hue: hue,
							saturation: 0.83 - Double(shade) * 0.18,
							brightness: 0.77 + Double(shade) * 0.07
						)
						.frame(height: 32)
					}
					Text(verbatim: "P–0\(index + 1)")
						.font(.system(
							size: 9,
							weight: .semibold,
							design: .monospaced
						))
						.foregroundStyle(.black.opacity(0.65))
						.padding(.top, 6)
					Spacer(minLength: 0)
				}
				.padding(6)
				.frame(width: 76, height: 194)
				.background(Color(white: 0.98).gradient, in: .rect(cornerRadius: 9))
				.shadow(
					color: .black.opacity(0.20),
					radius: 5,
					x: -3,
					y: 5
				)
				.rotationEffect(.degrees(Double(index - 2) * 24), anchor: .init(x: 0.5, y: 0.88))
			}
			Circle()
				.fill(LinearGradient(
					colors: [.white, .gray],
					startPoint: .top,
					endPoint: .bottom
				))
				.overlay { Circle().strokeBorder(.black.opacity(0.24)) }
				.frame(width: 13, height: 13)
				.shadow(
					color: .black.opacity(0.2),
					radius: 1,
					y: 1
				)
				.offset(y: 73.7)
		}
	}
}
