import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › Assistant › AI Commands (DEV-1512, DEV-1513): Arx's commands, the person's own
/// with Edit, Remove and their order, then Automations with Allow Automations, each automation's
/// switch, and Activity. Commands and automations are added and edited in a sheet, as Search
/// Shortcuts' are (DEV-1001).
internal struct SettingsAICommandsView: View {
	internal let store: StoreOf<SettingsAICommands>

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			Text(localized: .appUI.aiCommands.description)
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 14)

			SettingsSection(String.localized(.appUI.aiCommands.builtIn)) {
				ForEach(BuiltInAICommand.allCases, id: \.self) { command in
					AICommandRow(symbol: command.symbol, title: command.title, detail: nil)
				}
			}

			customCommands
			automations
			activity
		}
		.sheet(
			isPresented: Binding(
				get: { store.commandDraft != nil },
				set: { if !$0 { store.send(.ui(.cancelCommand)) } }
			)
		) {
			AICommandEditor(store: store)
		}
		.sheet(
			isPresented: Binding(
				get: { store.automationDraft != nil },
				set: { if !$0 { store.send(.ui(.cancelAutomation)) } }
			)
		) {
			AIAutomationEditor(store: store)
		}
	}

	// MARK: - Commands

	private var customCommands: some View {
		VStack(alignment: .leading, spacing: 6) {
			header(String.localized(.appUI.aiCommands.yours)) {
				Button(String.localized(.appUI.aiCommands.add), systemImage: "plus") {
					store.send(.ui(.addCommand))
				}
			}
			SettingsSection {
				if store.commands.isEmpty {
					Text(localized: .appUI.aiCommands.empty)
						.foregroundStyle(.secondary)
						.settingsRow()
				}
				ForEach(Array(store.commands.enumerated()), id: \.element.id) { index, command in
					AICommandRow(symbol: command.displaySymbol, title: command.name, detail: command.prompt) {
						Button(String.localized(.appUI.search.edit)) { store.send(.ui(.editCommand(command.id))) }
							.controlSize(.small)
						removeButton(String.localized(.appUI.aiCommands.remove)) {
							store.send(.ui(.deleteCommand(command.id)))
						}
					}
					.contextMenu {
						Button(String.localized(.appUI.search.edit)) { store.send(.ui(.editCommand(command.id))) }
						Button(String.localized(.appUI.routing.moveUp)) { store.send(.ui(.moveCommand(command.id, by: -1))) }
							.disabled(index == 0)
						Button(String.localized(.appUI.routing.moveDown)) { store.send(.ui(.moveCommand(command.id, by: 1))) }
							.disabled(index == store.commands.count - 1)
						Divider()
						Button(String.localized(.appUI.aiCommands.remove), role: .destructive) {
							store.send(.ui(.deleteCommand(command.id)))
						}
					}
					.accessibilityActions {
						if index > 0 {
							Button(String.localized(.appUI.routing.moveUp)) { store.send(.ui(.moveCommand(command.id, by: -1))) }
						}
						if index < store.commands.count - 1 {
							Button(String.localized(.appUI.routing.moveDown)) { store.send(.ui(.moveCommand(command.id, by: 1))) }
						}
					}
				}
			}
		}
	}

	// MARK: - Automations

	private var automations: some View {
		VStack(alignment: .leading, spacing: 6) {
			header(String.localized(.appUI.aiAutomations.section)) {
				Button(String.localized(.appUI.aiAutomations.add), systemImage: "plus") {
					store.send(.ui(.addAutomation))
				}
			}
			SettingsSection(caption: String.localized(.appUI.aiAutomations.detail)) {
				SettingsToggle(
					String.localized(.appUI.aiAutomations.allow),
					isOn: Binding(
						get: { store.automations.isEnabled },
						set: { store.send(.ui(.automationsAllowed($0))) }
					)
				)
				ForEach(store.automations.automations) { automation in
					AICommandRow(
						symbol: automation.trigger.symbol,
						title: automation.displayName,
						detail: automation.trigger == .pageLoaded && !automation.site.isEmpty
							? automation.trigger.title + " · " + automation.site
							: automation.trigger.title
					) {
						Toggle(
							automation.displayName,
							isOn: Binding(
								get: { automation.isEnabled },
								set: { store.send(.ui(.automationToggled(automation.id, $0))) }
							)
						)
						.toggleStyle(.switch)
						.controlSize(.mini)
						.labelsHidden()
						Button(String.localized(.appUI.search.edit)) { store.send(.ui(.editAutomation(automation.id))) }
							.controlSize(.small)
						if !automation.isDefault {
							removeButton(String.localized(.appUI.aiAutomations.remove)) {
								store.send(.ui(.deleteAutomation(automation.id)))
							}
						}
					}
					.opacity(store.automations.isEnabled && automation.isEnabled ? 1 : 0.55)
				}
			}
		}
	}

	private var activity: some View {
		SettingsSection(String.localized(.appUI.aiAutomations.activity)) {
			if store.activity.isEmpty {
				Text(localized: .appUI.aiAutomations.noActivity)
					.foregroundStyle(.secondary)
					.settingsRow()
			}
			ForEach(store.activity) { run in
				HStack(spacing: 10) {
					Text(Self.summary(run))
						.lineLimit(2)
						.frame(maxWidth: .infinity, alignment: .leading)
					if run.status == .running {
						ProgressView()
							.controlSize(.small)
						Button(String.localized(.appUI.chat.stop)) { store.send(.ui(.stopRun(run.id))) }
							.controlSize(.small)
					}
					if case .suggested = run.status {
						// Ask Before Applying (DEV-1518): nothing changes until Apply.
						Button(String.localized(.appUI.aiAutomations.dismiss)) { store.send(.ui(.dismissSuggestion(run.id))) }
							.controlSize(.small)
						Button(String.localized(.appUI.aiAutomations.apply)) { store.send(.ui(.applySuggestion(run.id))) }
							.controlSize(.small)
							.buttonStyle(.borderedProminent)
					}
				}
				.settingsRow()
			}
		}
	}

	private static func summary(_ run: AIAutomationRun) -> String {
		switch run.status {
		case .running: String.localized(.appUI.aiAutomations.running(run.tabTitle))
		case let .renamed(title): String.localized(.appUI.aiAutomations.renamed(run.tabTitle, title))
		case let .moved(place): String.localized(.appUI.aiAutomations.moved(run.tabTitle, place))
		case let .notified(note): String.localized(.appUI.aiAutomations.notified(run.tabTitle, note))
		case let .suggested(suggestion):
			switch suggestion.change {
			case .renameTab: String.localized(.appUI.aiAutomations.suggestedRename(run.tabTitle, suggestion.label))
			case .moveTab: String.localized(.appUI.aiAutomations.suggestedMove(run.tabTitle, suggestion.label))
			case .notify: String.localized(.appUI.aiAutomations.notified(run.tabTitle, suggestion.label))
			}
		case .dismissed: String.localized(.appUI.aiAutomations.dismissed(run.tabTitle))
		case .failed: String.localized(.appUI.aiAutomations.failed(run.tabTitle))
		case .stopped: String.localized(.appUI.aiAutomations.stopped(run.tabTitle))
		case .refused: String.localized(.appUI.aiAutomations.refused(run.tabTitle))
		}
	}

	// MARK: - Parts

	private func header(
		_ title: String,
		@ViewBuilder trailing: () -> some View
	) -> some View {
		HStack {
			Text(title)
				.font(.system(size: 13, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Spacer()
			trailing()
		}
		.padding(.horizontal, 14)
	}

	private func removeButton(
		_ title: String,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			Image(systemName: "minus.circle.fill")
				.foregroundStyle(.secondary)
		}
		.buttonStyle(.arx(.plain, size: .small))
		.help(title)
		.accessibilityLabel(Text(title))
	}
}

/// A command's or an automation's row: its symbol, name and a caption, then its controls.
private struct AICommandRow<Trailing: View>: View {
	internal let symbol: String
	internal let title: String
	internal let detail: String?
	internal let trailing: Trailing

	internal init(
		symbol: String,
		title: String,
		detail: String?,
		@ViewBuilder trailing: () -> Trailing = { EmptyView() }
	) {
		self.symbol = symbol
		self.title = title
		self.detail = detail
		self.trailing = trailing()
	}

	internal var body: some View {
		HStack(spacing: 10) {
			Image(systemName: symbol)
				.foregroundStyle(.secondary)
				.frame(width: 18)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
				if let detail, !detail.isEmpty {
					Text(detail)
						.font(SettingsTypography.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.tail)
				}
			}
			.accessibilityElement(children: .combine)
			Spacer(minLength: 12)
			trailing
		}
		.padding(.vertical, 10)
		.contentShape(.rect)
	}
}

/// A command being added or edited: its name, icon and prompt, the prompt's placeholders
/// completing as `{` is typed.
private struct AICommandEditor: View {
	internal let store: StoreOf<SettingsAICommands>

	internal var body: some View {
		if let draft = store.commandDraft {
			SettingsListForm(
				title: store.isNewCommand ? String.localized(.appUI.aiCommands.new) : draft.name,
				primaryTitle: String.localized(store.isNewCommand ? .appUI.settings.siteForm.add : .appUI.common.save),
				isValid: (try? draft.validate()) != nil,
				message: store.error,
				deleteTitle: String.localized(.appUI.aiCommands.remove),
				onCancel: { store.send(.ui(.cancelCommand)) },
				onSubmit: { store.send(.ui(.saveCommand)) },
				onDelete: store.isNewCommand ? nil : { store.send(.ui(.deleteCommand(draft.id))) }
			) {
				HStack(spacing: 10) {
					SettingsTextField(
						String.localized(.appUI.common.name),
						text: binding(draft, \.name),
						prompt: String.localized(.appUI.aiCommands.nameExample)
					)
					Picker(
						String.localized(.appUI.management.icon),
						selection: Binding(
							get: { draft.displaySymbol },
							set: { symbol in
								var changed = draft
								changed.symbol = symbol == AICommand.defaultSymbol ? nil : symbol
								store.send(.ui(.commandDraftChanged(changed)))
							}
						)
					) {
						ForEach(AICommand.symbolChoices, id: \.self) { symbol in
							Image(systemName: symbol).tag(symbol)
						}
					}
					.frame(width: 120)
				}
				SettingsFieldFrame(String.localized(.appUI.aiCommands.prompt)) {
					TemplateField(
						String.localized(.appUI.aiCommands.promptExample),
						text: binding(draft, \.prompt),
						placeholders: [.aiPage, .aiURL, .aiSelection],
						isBordered: false,
						label: String.localized(.appUI.aiCommands.prompt)
					)
				}
				Text(localized: .appUI.aiCommands.placeholdersHint)
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	private func binding(
		_ draft: AICommand,
		_ keyPath: WritableKeyPath<AICommand, String>
	) -> Binding<String> {
		Binding(
			get: { store.commandDraft?[keyPath: keyPath] ?? "" },
			set: { value in
				var changed = store.commandDraft ?? draft
				changed[keyPath: keyPath] = value
				store.send(.ui(.commandDraftChanged(changed)))
			}
		)
	}
}

/// An automation being added or edited: its name, trigger, action and the person's own
/// instructions for the assistant. A default automation keeps its name and trigger.
private struct AIAutomationEditor: View {
	internal let store: StoreOf<SettingsAICommands>

	/// Valid once saved: a site is typed as people do, and saving makes it a host (DEV-1518).
	private static func isValid(_ draft: AIAutomation) -> Bool {
		var draft = draft
		if draft.trigger == .pageLoaded {
			guard let site = AIAutomation.site(from: draft.site) else { return false }
			draft.site = site
		} else {
			draft.site = ""
		}
		return (try? draft.validate()) != nil
	}

	internal var body: some View {
		if let draft = store.automationDraft {
			SettingsListForm(
				title: store.isNewAutomation ? String.localized(.appUI.aiAutomations.new) : draft.displayName,
				primaryTitle: String.localized(store.isNewAutomation ? .appUI.settings.siteForm.add : .appUI.common.save),
				isValid: Self.isValid(draft),
				message: store.error,
				deleteTitle: String.localized(.appUI.aiAutomations.remove),
				onCancel: { store.send(.ui(.cancelAutomation)) },
				onSubmit: { store.send(.ui(.saveAutomation)) },
				onDelete: store.isNewAutomation || draft.isDefault ? nil : { store.send(.ui(.deleteAutomation(draft.id))) }
			) {
				if !draft.isDefault {
					SettingsTextField(
						String.localized(.appUI.common.name),
						text: Binding(
							get: { store.automationDraft?.name ?? "" },
							set: { value in
								var changed = store.automationDraft ?? draft
								changed.name = value
								store.send(.ui(.automationDraftChanged(changed)))
							}
						),
						prompt: String.localized(.appUI.aiAutomations.renameWithAssistant)
					)
					Picker(
						String.localized(.appUI.aiAutomations.trigger),
						selection: Binding(
							get: { draft.trigger },
							set: { trigger in
								var changed = draft
								changed.trigger = trigger
								store.send(.ui(.automationDraftChanged(changed)))
							}
						)
					) {
						ForEach(AIAutomation.Trigger.allCases, id: \.self) { trigger in
							Text(trigger.title).tag(trigger)
						}
					}
					if draft.trigger == .pageLoaded {
						SettingsTextField(
							String.localized(.appUI.aiAutomations.site),
							text: Binding(
								get: { store.automationDraft?.site ?? "" },
								set: { value in
									var changed = store.automationDraft ?? draft
									changed.site = value
									store.send(.ui(.automationDraftChanged(changed)))
								}
							),
							prompt: String.localized(.appUI.aiAutomations.siteExample)
						)
					}
				}
				Picker(
					String.localized(.appUI.aiAutomations.action),
					selection: Binding(
						get: { draft.action },
						set: { action in
							var changed = draft
							changed.action = action
							store.send(.ui(.automationDraftChanged(changed)))
						}
					)
				) {
					ForEach(draft.trigger.actions, id: \.self) { action in
						Text(action.title).tag(action)
					}
				}
				if draft.action.canAskFirst {
					SettingsToggle(
						String.localized(.appUI.aiAutomations.askFirst),
						detail: String.localized(.appUI.aiAutomations.askFirstDetail),
						isOn: Binding(
							get: { store.automationDraft?.asksFirst ?? false },
							set: { value in
								var changed = store.automationDraft ?? draft
								changed.asksFirst = value
								store.send(.ui(.automationDraftChanged(changed)))
							}
						)
					)
				}
				SettingsTextField(
					String.localized(.appUI.aiAutomations.instructions),
					text: Binding(
						get: { store.automationDraft?.instructions ?? "" },
						set: { value in
							var changed = store.automationDraft ?? draft
							changed.instructions = value
							store.send(.ui(.automationDraftChanged(changed)))
						}
					),
					prompt: String.localized(.appUI.aiAutomations.instructionsExample)
				)
			}
		}
	}
}
