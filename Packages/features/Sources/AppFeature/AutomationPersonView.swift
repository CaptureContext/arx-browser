import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// The line an agent's handoff or question puts at the foot of a tab (DEV-1467). It sits in the
/// window, never in the page, so the page can't read, hide or press it. The reason and the
/// question are the agent's own words, shown as its words under its name.
internal struct AgentPersonNotice: View {
	internal let store: StoreOf<AppFeature>
	internal let tabID: BrowserCore.Tab.ID

	internal var body: some View {
		if let record = store.state.personRecord(onTab: tabID) {
			AutomationPersonPrompt(store: store, record: record)
				.frame(maxWidth: 560)
				.padding(.horizontal, ArxToastMetrics.edgeInset)
				.padding(.bottom, ArxToastMetrics.edgeInset)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
				.transition(.opacity.combined(with: .move(edge: .bottom)))
		}
	}
}

/// The in-app assistant's question, at the foot of its chat (DEV-1467).
internal struct AgentPersonChatQuestion: View {
	internal let store: StoreOf<AppFeature>
	internal let profileID: Profile.ID

	internal var body: some View {
		if let record = store.state.personQuestion(inChatOf: profileID) {
			AutomationPersonPrompt(store: store, record: record)
				.padding(8)
		}
	}
}

internal struct AutomationPersonPrompt: View {
	internal let store: StoreOf<AppFeature>
	internal let record: AutomationPersonState.Record

	@SwiftUI.State
	private var isAnswering: Bool = false

	@SwiftUI.State
	private var answer: String = ""

	@FocusState
	private var answerIsFocused: Bool

	private var id: UUID { record.request.operationID }

	private var clientName: String {
		store.automationPreferences.clients.first { $0.id == record.clientID }?.name ?? ""
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .firstTextBaseline, spacing: 8) {
				Image(systemName: record.request.kind == .ask ? "questionmark.bubble" : "hand.raised")
					.foregroundStyle(.secondary)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: record.request.kind == .ask
						? .appUI.automation.person.asks(clientName)
						: .appUI.automation.person.needsYou(clientName))
						.font(.caption)
						.foregroundStyle(.secondary)
					Text(verbatim: record.request.text)
						.font(.headline)
						.fixedSize(horizontal: false, vertical: true)
					if let detail = record.request.detail, !detail.isEmpty {
						Text(verbatim: detail)
							.font(.callout)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				Spacer(minLength: 0)
			}
			switch record.request.kind {
			case .handoff: handoffControls
			case .ask: askControls
			}
		}
		.padding(12)
		.pagePopupSurface()
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("automation.person.\(record.request.kind.rawValue)")
	}

	private var handoffControls: some View {
		HStack(spacing: 8) {
			Spacer(minLength: 0)
			if record.wasAgentsTab {
				Button(String.localized(.appUI.agents.takeOver)) {
					store.send(.automation(.person(.ui(.takeOver(id)))))
				}
				.buttonStyle(.arx(size: .small))
				.accessibilityIdentifier("automation.person.takeOver")
			}
			if record.request.isOptional {
				Button(String.localized(.appUI.automation.person.skip)) {
					store.send(.automation(.person(.ui(.skip(id)))))
				}
				.buttonStyle(.arx(size: .small))
				.accessibilityIdentifier("automation.person.skip")
			}
			Button(String.localized(.appUI.common.done)) {
				store.send(.automation(.person(.ui(.done(id)))))
			}
			.buttonStyle(.arx(.primary, size: .small))
			.keyboardShortcut(.defaultAction)
			.accessibilityIdentifier("automation.person.done")
		}
	}

	@ViewBuilder
	private var askControls: some View {
		VStack(alignment: .leading, spacing: 6) {
			ForEach(Array(record.request.options.enumerated()), id: \.offset) { index, option in
				Button {
					store.send(.automation(.person(.ui(.choose(id, index)))))
				} label: {
					Text(verbatim: option)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				.buttonStyle(.arx(size: .small))
				.accessibilityIdentifier("automation.person.option.\(index)")
			}
			if isAnswering || record.request.options.isEmpty {
				HStack(spacing: 8) {
					TextField(String.localized(.appUI.automation.person.answerPrompt), text: $answer)
						.textFieldStyle(.roundedBorder)
						.focused($answerIsFocused)
						.onSubmit(send)
						.accessibilityIdentifier("automation.person.answer")
					Button(String.localized(.appUI.chat.send), action: send)
						.buttonStyle(.arx(.primary, size: .small))
						.disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
						.accessibilityIdentifier("automation.person.send")
				}
			} else {
				Button(String.localized(.appUI.automation.person.somethingElse)) {
					isAnswering = true
					answerIsFocused = true
				}
				.buttonStyle(.arx(size: .small))
				.accessibilityIdentifier("automation.person.somethingElse")
			}
			HStack {
				Spacer(minLength: 0)
				Button(String.localized(.appUI.automation.person.skip)) {
					store.send(.automation(.person(.ui(.skip(id)))))
				}
				.buttonStyle(.arx(size: .small))
				.accessibilityIdentifier("automation.person.skip")
			}
		}
	}

	private func send() {
		store.send(.automation(.person(.ui(.answer(id, answer)))))
	}
}
