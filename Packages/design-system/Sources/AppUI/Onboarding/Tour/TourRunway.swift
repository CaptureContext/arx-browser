import BrowserCore
import SwiftUI

extension TourPractice.Profile {
	internal var option: RunwayOption {
		let id: BrowserCore.Profile.ID = .init(rawValue: TourSample.id(80 + UInt8(rawValue)))
		switch self {
		case .personal:
			return .init(
				id: id,
				name: String.localized(.appUI.profile.createPlaceholder),
				spaceName: String.localized(.appUI.chat.recentsToday),
				spaceIcon: SpaceIcon.house.rawValue
			)
		case .work:
			return .init(
				id: id,
				name: String.localized(.appUI.settings.example.profileName),
				spaceName: String.localized(.appUI.onboarding.tour.sample.page.label),
				spaceIcon: SpaceIcon.briefcase.rawValue
			)
		case .incognito:
			return .init(
				id: id,
				name: String.localized(.appUI.routing.incognito),
				spaceName: String.localized(.appUI.routing.incognitoNote),
				isIncognito: true
			)
		}
	}
}

/// The authentic compact picker with local, fixed destinations. Typed text
/// lives only as long as this picker is on screen.
internal struct TourRunway: View {
	private typealias Sample = TourPractice.Profile

	private let url: URL
	private let selection: Sample?
	private let send: (TourPractice.Action) -> Void

	@FocusState
	private var searching: Bool

	@SwiftUI.State
	private var query: String = ""

	internal init(
		url: URL,
		selection: TourPractice.Profile?,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.url = url
		self.selection = selection
		self.send = send
	}

	internal var body: some View {
		RunwayView(
			appearance: .compact,
			url: url,
			options: profiles.map(\.option),
			selectedID: selection?.option.id,
			query: $query,
			isSearching: $searching,
			onOpen: { id in
				if let option = profiles.first(where: { $0.option.id == id }) { send(.openWindow(option)) }
			},
			onDrop: { send(.dismiss) }
		)
		.onSubmit { send(.confirm) }
		.onExitCommand { send(.dismiss) }
		.onKeyPress(.upArrow) {
			move(-1)
			return .handled
		}
		.onKeyPress(.downArrow) {
			move(1)
			return .handled
		}
		.autocorrectionDisabled()
		.writingToolsBehavior(.disabled)
		.task {
			await Task.yield()
			if !Task.isCancelled { searching = true }
		}
		.onChange(of: query) { _, _ in
			send(.highlightProfile(profiles.first, keyboard: false))
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(String.localized(.appUI.routing.pickProfile))
		.background { shortcuts }
	}

	private var profiles: [Sample] {
		let term: String = query.trimmingCharacters(in: .whitespacesAndNewlines)
		return Sample.allCases.filter { profile in
			term.isEmpty || profile.option.name.localizedCaseInsensitiveContains(term)
				|| profile.option.spaceName.localizedCaseInsensitiveContains(term)
		}
	}

	/// Runway's labels show the keys of its filtered rows. Its owner
	/// registers those keys without taking focus out of the search field.
	private var shortcuts: some View {
		ZStack {
			ForEach(Array(profiles.enumerated()), id: \.element.rawValue) { index, profile in
				let digit: String = profile == .incognito ? "0" : String(index + 1)
				Button(profile.option.name) { send(.openWindow(profile)) }
					.keyboardShortcut(KeyEquivalent(Character(digit)), modifiers: .command)
			}
			Button(String.localized(.appUI.routing.moveUp)) { move(-1) }
				.keyboardShortcut(.upArrow, modifiers: [])
			Button(String.localized(.appUI.routing.moveDown)) { move(1) }
				.keyboardShortcut(.downArrow, modifiers: [])
		}
		.focusable(false)
		.opacity(0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private func move(_ step: Int) {
		let options: [Sample] = profiles
		guard !options.isEmpty else { return }
		let index: Int = options.firstIndex { $0 == selection } ?? 0
		let next: Int = (index + step + options.count) % options.count
		send(.highlightProfile(options[next], keyboard: true))
	}
}
