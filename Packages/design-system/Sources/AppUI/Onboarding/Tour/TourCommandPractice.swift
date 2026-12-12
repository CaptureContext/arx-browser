import AppKit
import BrowserCore
import SwiftUI

internal struct TourCommandPractice: View {
	private let practice: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	private let tint: ChromeTint = .init(
		hue: 0,
		intensity: 0.40,
		isMonochrome: true
	)

	internal init(
		practice: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.practice = practice
		self.motion = motion
		self.send = send
	}

	private var searching: Bool { practice.commandVisible }

	internal var body: some View {
		commandPractice
			.frame(width: 852, height: 456)
			.environment(\.browserChromeTint, tint)
			.animation(motion ? .smooth(duration: 0.30) : nil, value: searching)
			.animation(motion ? .spring(duration: 0.38, bounce: 0.055) : nil, value: practice.chosen)
			.transaction { if !motion { $0.disablesAnimations = true } }
	}

	@ViewBuilder
	private var commandPractice: some View {
		if searching {
			VStack(spacing: 24) {
				heading(
					String.localized(.appUI.onboarding.tour.command.choose),
					String.localized(.appUI.onboarding.tour.command.chooseDetail)
				)
				PracticeSearch(
					practice: practice,
					motion: motion,
					send: send
				)
					.frame(
						width: 562,
						height: 330,
						alignment: .top
					)
			}
			.transition(.opacity.combined(with: .offset(y: 9)))
		} else if practice.completed {
			VStack(spacing: 21) {
				CommandDestination(
					page: practice.chosen,
					tint: tint,
					motion: motion,
					search: openSearch
				) { send(.selectPage($0)) }
				action(
					String.localized(.appUI.onboarding.tour.command.another),
					icon: "magnifyingglass",
					key: "T",
					perform: openSearch
				)
			}
			.transition(.opacity.combined(with: .scale(scale: 0.97)))
		} else {
			VStack(spacing: 30) {
				Button(action: openSearch) {
					HStack(spacing: 11) {
						ForEach(["⌘", "T"], id: \.self) { key in
							Text(verbatim: key)
								.font(.system(
									size: 40,
									weight: .medium,
									design: .rounded
								))
								.frame(width: 88, height: 84)
								.background { ArxGlassTile(cornerRadius: 19) }
						}
					}
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized(.appUI.onboarding.tour.command.openLabel))
				.keyboardShortcut(KeyboardShortcut("t", modifiers: .command))
				heading(
					String.localized(.appUI.onboarding.tour.command.title),
					String.localized(.appUI.onboarding.tour.command.detail)
				)
			}
			.transition(.opacity.combined(with: .scale(scale: 0.97)))
		}
	}

	private func heading(
		_ title: String,
		_ detail: String
	) -> some View {
		VStack(alignment: .center, spacing: 9) {
			Text(title)
				.font(.system(size: 30, weight: .semibold))
				.tracking(-0.75)
			Text(detail)
				.font(.system(size: 15))
				.lineSpacing(3)
				.foregroundStyle(.primary.opacity(0.73))
		}
		.multilineTextAlignment(.center)
		.fixedSize(horizontal: false, vertical: true)
		.contentTransition(.opacity)
		.accessibilityElement(children: .combine)
	}

	private func action(
		_ label: String,
		icon: String,
		key: String,
		perform: @escaping () -> Void
	) -> some View {
		Button(action: perform) {
			HStack(spacing: 12) {
				Label(label, systemImage: icon)
				ChromeKeyHint("⌘" + key)
			}
		}
		.buttonStyle(.arx(.secondary, size: .large))
		.keyboardShortcut(KeyboardShortcut(KeyEquivalent(Character(key.lowercased())), modifiers: .command))
	}

	private func openSearch() {
		guard !searching else { return }
		send(.openCommand)
	}
}

private struct PracticeSearch: View {
	private typealias Page = TourPractice.CommandPage
	internal let practice: TourPractice
	internal let motion: Bool
	internal let send: (TourPractice.Action) -> Void

	@SwiftUI.State
	private var query: String = ""

	private var results: [CommandBarResult] {
		let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
		return Page.allCases.compactMap { page in
			guard term.isEmpty || page.title.localizedCaseInsensitiveContains(term) else { return nil }
			return CommandBarResult(
				id: page.rawValue,
				title: page.title,
				subtitle: String.localized(.appUI.onboarding.tour.command.sample),
				actionTitle: String.localized(.appUI.onboarding.tour.sample.command.open),
				symbol: page.symbol,
				siteIconFetch: .storedOnly
			)
		}
	}

	private var highlighted: Binding<String?> {
		Binding { practice.highlighted?.rawValue } set: { next in
			let page = next.flatMap(Page.init(rawValue:))
			guard page != practice.highlighted else { return }
			let event = NSApp.currentEvent
			let keyboard = event?.type == .keyDown && (event?.specialKey == .upArrow || event?.specialKey == .downArrow)
			if keyboard && page != nil { OnboardingSounds.shared.play(.tick) }
			send(.highlight(page, keyboard: keyboard))
		}
	}

	internal var body: some View {
		let rows = results
		VStack(spacing: 12) {
			CommandBar(
				query: $query,
				selectedID: highlighted,
				results: rows,
				placeholder: String.localized(.appUI.onboarding.tour.command.placeholder),
				actionsKey: nil,
				maximumResultsHeight: 229,
				onSelect: { id in
					guard rows.contains(where: { $0.id == id }), let page = Page(rawValue: id) else { return }
					send(.choose(page))
				},
				onDismiss: { send(.dismiss) }
			)
			.environment(\.commandBarEntrance, motion ? .revealed : .immediate)
			.autocorrectionDisabled()
			.writingToolsBehavior(.disabled)
			.onChange(of: query) { _, _ in
				let choice = results.first.flatMap { Page(rawValue: $0.id) }
				send(.highlight(choice, keyboard: false))
			}
			if rows.isEmpty {
				Button(String.localized(.appUI.onboarding.tour.command.clear)) {
					OnboardingSounds.shared.play(.skip)
					query = ""
				}
				.buttonStyle(.arx(.secondary))
			}
		}
		.onExitCommand { send(.dismiss) }
	}
}

extension TourPractice.CommandPage {
	internal var title: String {
		switch self {
		case .release: String.localized(.appUI.onboarding.tour.story.release)
		case .field: String.localized(.appUI.onboarding.tour.story.field)
		case .bookmarks: String.localized(.appUI.onboarding.tour.story.bookmarks)
		case .color: String.localized(.appUI.onboarding.tour.story.color)
		case .weekend: String.localized(.appUI.onboarding.tour.story.weekend)
		case .essays: String.localized(.appUI.onboarding.tour.story.essays)
		case .reading: String.localized(.appUI.onboarding.tour.story.reading)
		case .design: String.localized(.appUI.onboarding.tour.story.design)
		}
	}

	fileprivate var symbol: String {
		switch self {
		case .release: "doc.text"
		case .field: "leaf"
		case .bookmarks: "bookmark"
		case .color: "swatchpalette"
		case .weekend: "figure.walk"
		case .essays: "text.book.closed"
		case .reading: "books.vertical"
		case .design: "square.grid.2x2"
		}
	}
}
