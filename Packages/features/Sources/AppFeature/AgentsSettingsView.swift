import AppKit
import AppUI
import BrowserCore
import Foundation
import OutsideAgentsFeature
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

// Settings › MCP (DEV-1435): what used to be the Local assistants (MCP) sheet on Advanced, as a
// pane of its own. The pane holds the switch, a Clients row, the presets, the agent apps, the
// command and what an agent can do; Clients is a page, and each client a page under it.

extension SettingsAgents {
	/// The pane's sections and pages, over the app's store.
	@MainActor
	internal init(store: StoreOf<AppFeature>) {
		self.init(
			overview: AnyView(AgentsOverview(store: store)),
			details: AnyView(AgentsDetails(store: store)),
			clients: AnyView(AgentClientsPage(store: store)),
			client: { id in AnyView(AgentClientPage(store: store, clientID: id)) },
			clientName: { id in store.automationPreferences.clients.first { $0.id == id }?.name },
			clientCount: store.automationPreferences.clients.count,
			canAddClient: store.automation.socketPath != nil
		)
	}
}

/// Above the Clients row: an `arx setup` waiting for an answer, then the switch.
internal struct AgentsOverview: View {
	internal let store: StoreOf<AppFeature>

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsPaneLayout.sectionSpacing) {
			if let request = store.automation.pendingAgentSetup {
				SettingsSection(
					String.localized(.appUI.automation.setupRequest(request.agent.title)),
					caption: String.localized(.appUI.automation.setupDetail)
				) {
					HStack {
						Spacer()
						Button(String.localized(.appUI.automation.setupDecline)) {
							store.send(.automation(.ui(.declineAgentSetup)))
						}
						Button(String.localized(.appUI.automation.setupApprove)) {
							store.send(.automation(.ui(.approveAgentSetup)))
						}
						.buttonStyle(.arx(.primary))
					}
					.settingsGroupRow()
				}
			}
			OutsideAgentsSwitchSection(store: outsideAgents)
				.settingsAnchor(.agentsEnabled)
		}
		.outsideAgentsChecks(outsideAgents)
	}

	private var outsideAgents: StoreOf<OutsideAgents> {
		store.scope(state: \.outsideAgents, action: \.outsideAgents)
	}
}

/// Under the Clients row: the presets, how agents' tabs are tidied and where they sign in, the
/// agent apps, the command, and what a connected agent can do, the reference last.
internal struct AgentsDetails: View {
	internal let store: StoreOf<AppFeature>

	internal var body: some View {
		let outsideAgents: StoreOf<OutsideAgents> = store.scope(state: \.outsideAgents, action: \.outsideAgents)
		VStack(alignment: .leading, spacing: SettingsPaneLayout.sectionSpacing) {
			AutomationPresetsSection(store: store)
				.settingsAnchor(.agentPresets)
			agentTabs
			passwordSites
			siteRules
			OutsideAgentsAppsSection(store: outsideAgents)
				.settingsAnchor(.agentApps)
			OutsideAgentsToolSection(store: outsideAgents)
				.settingsAnchor(.commandLineTool)
			OutsideAgentsPermissionsSection()
		}
	}

	/// How long an agent's tab may sit unused before it's tidied, with `ARX_AGENT_TABS` on (DEV-1022).
	@ViewBuilder
	private var agentTabs: some View {
		if store.automation.agentTabsEnabled {
			SettingsSection(
				String.localized(.appUI.automation.agentTabsTitle),
				footer: String.localized(.appUI.automation.agentTabsFooter)
			) {
				SettingsRow(String.localized(.appUI.automation.agentTabsCleanup)) {
					Picker(
						String.localized(.appUI.automation.agentTabsCleanup),
						selection: Binding(
							get: { store.automationPreferences.agentTabCleanup },
							set: { store.send(.automation(.ui(.agentTabCleanup($0)))) }
						)
					) {
						Text(localized: .appUI.automation.agentTabsNever).tag(AgentTabCleanup.never)
						Text(localized: .appUI.automation.agentTabsFifteenMinutes).tag(AgentTabCleanup.fifteenMinutes)
						Text(localized: .appUI.automation.agentTabsOneHour).tag(AgentTabCleanup.oneHour)
					}
					.labelsHidden()
					.fixedSize()
				}
			}
		}
	}

	@ViewBuilder
	private var passwordSites: some View {
		let sites = store.automationPreferences.agentSignInSites
		if !sites.isEmpty {
			SettingsSection(
				String.localized(.appUI.automation.passwordSites),
				caption: String.localized(.appUI.automation.passwordSitesDetail)
			) {
				ForEach(sites, id: \.self) { site in
					SettingsRow(site.origin, detail: store.workspace.profiles[id: site.profileID]?.name ?? "") {
						Button(String.localized(.appUI.automation.passwordSiteRemove)) {
							store.send(.automation(.ui(.removeAgentSignInSite(site))))
						}
					}
				}
			}
		}
	}

	/// The person's Always and Never answers from approval cards (DEV-1466), each with Remove.
	/// Shown only while there are any; none are made ahead of time.
	@ViewBuilder
	private var siteRules: some View {
		let rules = store.automationPreferences.siteRules
		if !rules.isEmpty {
			SettingsSection(
				String.localized(.appUI.automation.siteRules.title),
				footer: String.localized(.appUI.automation.siteRules.footer)
			) {
				ForEach(rules, id: \.self) { rule in
					SettingsRow(siteRuleTitle(rule), detail: siteRuleDetail(rule)) {
						Button(String.localized(.appUI.automation.passwordSiteRemove)) {
							store.send(.automation(.ui(.removeSiteRule(rule))))
						}
					}
				}
			}
		}
	}

	private func siteRuleTitle(_ rule: AutomationSiteRule) -> String {
		guard let profile = store.workspace.profiles[id: rule.profileID]?.name else { return rule.site }
		return String.localized(.appUI.automation.preset.detail.inProfile(rule.site, profile))
	}

	private func siteRuleDetail(_ rule: AutomationSiteRule) -> String {
		switch rule.decision {
		case .always: String.localized(.appUI.automation.siteRules.always(rule.press.capitalized))
		case .never: String.localized(.appUI.automation.siteRules.never(rule.press.capitalized))
		}
	}
}

// MARK: - Clients

/// MCP › Clients: a row for each client, with its state and preset, that opens its page; Add
/// Client…; the credential a new client is shown once; and recent activity.
internal struct AgentClientsPage: View {
	internal let store: StoreOf<AppFeature>

	/// Whether Add Client is the bar's "+"; with `ARX_SETTINGS_TOOLBAR_ADD` off it's the list's
	/// last row, as other lists' buttons come back over them.
	@Environment(\.settingsToolbarAdd)
	private var addsFromTheBar

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsPaneLayout.sectionSpacing) {
			SettingsSection(
				caption: String.localized(.appUI.automation.description),
				content: {
					ForEach(store.automationPreferences.clients) { client in
						SettingsDrillDownRow(client.name, symbol: "app.connected.to.app.below.fill", summary: summary(client)) {
							store.send(.settings(.ui(.agentClientSelected(client.id))))
						}
						.accessibilityIdentifier("automation-client-\(client.id)")
					}

					// Empty, the list says how to add one.
					if store.automationPreferences.clients.isEmpty, addsFromTheBar {
						Text(localized: .appUI.automation.noClients)
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity, alignment: .leading)
							.settingsGroupRow()
					}
					if !addsFromTheBar {
						addClientRow
					}
				},
				footer: {
					if store.automation.socketPath == nil {
						Text(localized: .appUI.automation.addClientNeedsSwitch)
					}
				}
			)
			configuration
			Text(localized: .appUI.automation.limitations)
				.settingsSectionFooter()
			activity
		}
		.sheet(
			isPresented: Binding(
				get: { store.automation.isAddingClient },
				set: { if !$0 { store.send(.automation(.ui(.cancelNewClient))) } }
			)
		) {
			addClientForm
		}
	}

	/// A button that opens a form with the client's name (DEV-1001), as the list's last row.
	private var addClientRow: some View {
		Button {
			store.send(.automation(.ui(.newClient)))
		} label: {
			Label(String.localized(.appUI.automation.addClientButton), systemImage: "plus")
				.frame(maxWidth: .infinity, alignment: .leading)
				.settingsGroupRow()
				.contentShape(.rect)
		}
		.buttonStyle(.settingsGroupRow)
		.disabled(store.automation.socketPath == nil)
	}

	/// Add Client's form, from the bar's "+" or the list's row.
	private var addClientForm: some View {
		SettingsListForm(
			title: String.localized(.appUI.automation.addClientTitle),
			primaryTitle: String.localized(.appUI.settings.siteForm.add),
			isValid: canAddClient,
			onCancel: { store.send(.automation(.ui(.cancelNewClient))) },
			onSubmit: { store.send(.automation(.ui(.addClient))) }
		) {
			SettingsTextField(
				String.localized(.appUI.automation.clientName),
				text: Binding(
					get: { store.automation.newClientName },
					set: { store.send(.automation(.ui(.clientName($0)))) }
				),
				prompt: String.localized(.appUI.automation.clientNameExample)
			)
		}
	}

	/// The new client's configuration, with its credential, shown only now.
	@ViewBuilder
	private var configuration: some View {
		if let configuration = store.automation.configuration {
			SettingsSection {
				VStack(alignment: .leading, spacing: 8) {
					Label(String.localized(.appUI.automation.configuration), systemImage: "key.horizontal")
						.font(.headline)
					Text(localized: .appUI.automation.configurationNote)
						.font(.caption)
						.foregroundStyle(.secondary)
					Text(configuration)
						.font(.caption.monospaced())
						.textSelection(.enabled)
					HStack {
						Button(String.localized(.appUI.automation.copyConfiguration)) {
							store.send(.automation(.ui(.copyConfiguration)))
						}
						Button(String.localized(.appUI.automation.dismissConfiguration)) {
							store.send(.automation(.ui(.dismissConfiguration)))
						}
					}
				}
				.padding(.vertical, 10)
			}
		}
	}

	@ViewBuilder
	private var activity: some View {
		let entries = store.automation.activity.reversed()
		if !entries.isEmpty {
			SettingsSection(
				String.localized(.appUI.automation.activity),
				footer: String.localized(.appUI.automation.activityNote)
			) {
				ForEach(entries) { entry in
					HStack {
						Text(entry.date, style: .time).foregroundStyle(.secondary)
						Text(clientName(entry.clientID))
						Text(entry.operation).font(.caption.monospaced())
						Spacer()
						Text(entry.outcome).font(.caption.monospaced()).foregroundStyle(.secondary)
					}
					.font(.caption)
					.padding(.vertical, 6)
				}
			}
		}
	}

	/// The row's summary: paused or connected, then the preset it has.
	private func summary(_ client: AutomationClient) -> String {
		let preset: String = switch AutomationClientPresetChoice(client, developerMode: store.settings.general.developerModeEnabled) {
		// The preset its profiles give now, From Settings where they differ (each profile's
		// preset applies there, DEV-1428), or no access before it has any context.
		case .fromSettings:
			fromSettingsSummary(client)
		case let .preset(preset): preset.title
		case .custom: String.localized(.appUI.automation.preset.name.custom)
		}
		if client.isPaused {
			return String.localized(.appUI.automation.clientSummary.paused(preset))
		}
		if store.automation.sessions.values.contains(client.id) {
			return String.localized(.appUI.automation.clientSummary.connected(preset))
		}
		return preset
	}

	private func fromSettingsSummary(_ client: AutomationClient) -> String {
		let presets: Set<AutomationPreset> = Set(client.scopes.map { store.automationPreferences.preset(for: $0.profileID) })
		guard let preset = presets.first else { return String.localized(.appUI.automation.clientSummary.noAccess) }
		return presets.count == 1 ? preset.title : String.localized(.appUI.automation.preset.name.fromSettings)
	}

	private var canAddClient: Bool {
		let name = store.automation.newClientName.trimmingCharacters(in: .whitespacesAndNewlines)
		return store.automation.socketPath != nil && !name.isEmpty
	}

	private func clientName(_ id: UUID) -> String {
		store.automationPreferences.clients.first(where: { $0.id == id })?.name
			?? id.uuidString
	}
}

// MARK: - A client

/// MCP › Clients › a client: its status with Pause, its permitted context and preset, what it
/// can see and do, and Revoke client last, apart from the rest.
internal struct AgentClientPage: View {
	internal let store: StoreOf<AppFeature>
	internal let clientID: UUID

	internal var body: some View {
		if let client = store.automationPreferences.clients.first(where: { $0.id == clientID }) {
			AgentClientEditor(store: store, client: client)
		}
	}
}

private struct AgentClientEditor: View {
	fileprivate let store: StoreOf<AppFeature>
	fileprivate let client: AutomationClient

	fileprivate var body: some View {
		VStack(alignment: .leading, spacing: SettingsPaneLayout.sectionSpacing) {
			status
			sessions
			allowances
			approvalRules

			SettingsSection(
				String.localized(.appUI.automation.scope),
				content: {
					AutomationClientAllProfilesRow(store: store, client: client)
					AutomationClientBackgroundOnlyRow(store: store, client: client)
					AgentContextTree(store: store, client: client)
				},
				footer: {
					Text(localized: .appUI.automation.scopeNote)
				}
			)

			SettingsSection {
				AutomationClientPresetRow(store: store, client: client)
			}

			SettingsSection(String.localized(.appUI.automation.group.see)) {
				capability("list.bullet.indent", .appUI.automation.read, note: .appUI.automation.readNote, binding(\.allowsRead))
				capability("doc.text", .appUI.automation.pageContent, note: .appUI.automation.pageContentNote, binding(\.allowsPageContent))
				capability("camera.viewfinder", .appUI.automation.screenshots, note: .appUI.automation.screenshotsNote, binding(\.allowsScreenshots))
				capability("record.circle", .appUI.automation.recording, note: .appUI.automation.recordingNote, binding(\.allowsRecording))
				capability("clock.arrow.circlepath", .appUI.automation.history, note: .appUI.automation.historyNote, capability(.history))
				capability("arrow.down.circle", .appUI.automation.downloads, note: .appUI.automation.downloadsNote, capability(.downloads))
			}

			SettingsSection(String.localized(.appUI.automation.group.act)) {
				capability(
					"cursorarrow.click",
					.appUI.automation.pageInteraction,
					note: .appUI.automation.pageInteractionNote,
					binding(\.allowsPageInteraction)
				)
				capability("rectangle.stack", .appUI.automation.manageBrowser, note: .appUI.automation.manageBrowserNote, binding(\.allowsManagement))
				capability("gearshape.2", .appUI.automation.browserAdmin, note: .appUI.automation.browserAdminNote, capability(.browserAdmin))
				capability("key", .appUI.automation.signInGrant, note: .appUI.automation.signInGrantNote, binding(\.allowsSignIn))
				capability("folder", .appUI.automation.files, note: .appUI.automation.filesNote, capability(.files))
				capability(
					"square.and.arrow.down",
					.appUI.automation.saveFiles,
					note: .appUI.automation.saveFilesNote,
					binding(\.allowsSavingFiles)
				)
				capability("scope", .appUI.automation.focusedTab, note: .appUI.automation.focusedTabNote, binding(\.allowsFocusedTab))
				HStack(spacing: 10) {
					rowIcon("hand.raised")
					Text(localized: .appUI.automation.approvalPolicy)
					Spacer(minLength: 12)
					Picker(
						String.localized(.appUI.automation.approvalPolicy),
						selection: Binding(
							get: { client.approvalPolicy },
							set: { policy in change { $0.approvalPolicy = policy } }
						)
					) {
						Text(localized: .appUI.automation.policy.alwaysAsk).tag(AutomationApprovalPolicy.alwaysAsk)
						Text(localized: .appUI.automation.policy.destructiveOnly).tag(AutomationApprovalPolicy.destructiveOnly)
						Text(localized: .appUI.automation.policy.never).tag(AutomationApprovalPolicy.never)
					}
					.labelsHidden()
					.fixedSize()
				}
				.capabilityRow()
				.help(String.localized(.appUI.automation.policyNote))
				temporaryAccess
			}

			if client.allowsSavingFiles {
				AgentFileSavingSection(saving: client.fileSaving) { saving in
					change { $0.fileSaving = saving }
				}
			}

			SettingsSection(
				String.localized(.appUI.automation.group.developer),
				content: {
					developerCapability("chevron.left.forwardslash.chevron.right", .appUI.automation.script, note: .appUI.automation.scriptNote, .script)
					developerCapability("hammer", .appUI.automation.devtools, note: .appUI.automation.devtoolsNote, .devtools)
					developerCapability(
						"network",
						.appUI.automation.networkDetails,
						note: .appUI.automation.networkDetailsNote,
						.networkDetails
					)
				},
				footer: {
					if !store.settings.general.developerModeEnabled {
						Text(localized: .appUI.automation.developerModeNote)
					}
				}
			)

			// Apart from the rest, as an account's removal is in System Settings.
			SettingsSection(footer: String.localized(.appUI.automation.revokeFooter)) {
				HStack {
					Button(String.localized(.appUI.automation.revoke), role: .destructive) {
						store.send(.automation(.ui(.revokeClient(client.id))))
					}
					.accessibilityIdentifier("automation-revoke-\(client.id)")
					Spacer()
				}
				.settingsGroupRow()
			}
		}
	}

	/// Whether it's connected or paused, with Pause or Resume: Pause is the page indicator's
	/// Stop, kept here for a client not acting right now (DEV-899).
	private var status: some View {
		let sessions: Int = store.automation.sessions.values.filter { $0 == client.id }.count
		return SettingsSection {
			HStack(spacing: 10) {
				Circle()
					.fill(client.isPaused ? Color.orange : sessions > 0 ? Color.green : Color.secondary)
					.frame(width: 8, height: 8)
					.frame(width: 20)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: .appUI.automation.clientState.title)
					Group {
						if client.isPaused {
							Text(localized: .appUI.automation.pausedNote)
						} else if sessions > 0 {
							Text(localized: .appUI.automation.clientState.connected(sessions))
						} else {
							Text(localized: .appUI.automation.clientState.notConnected)
						}
					}
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
				}
				.accessibilityElement(children: .combine)
				Spacer(minLength: 12)
				if client.isPaused {
					Text(localized: .appUI.automation.paused)
						.font(.caption.weight(.semibold))
						.foregroundStyle(.orange)
					Button(String.localized(.appUI.automation.resume)) {
						store.send(.automation(.ui(.resumeClient(client.id))))
					}
					.accessibilityIdentifier("automation-resume-\(client.id)")
				} else {
					Button(String.localized(.appUI.automation.pause)) {
						store.send(.automation(.ui(.stopClient(client.id))))
					}
					.accessibilityIdentifier("automation-pause-\(client.id)")
				}
			}
			.settingsGroupRow()
		}
	}

	/// The client's open sessions, each with Disconnect, so a person can free one without turning
	/// the server off (DEV-1456). Shown only while it has any.
	@ViewBuilder
	private var sessions: some View {
		let sessions = store.automation.sessions(of: client.id)
		if !sessions.isEmpty {
			SettingsSection(
				String.localized(.appUI.automation.sessions.title),
				content: {
					// One row each, so the section divides them; each refreshes "last call 2 minutes
					// ago" while the page is open.
					ForEach(sessions) { session in
						TimelineView(.periodic(from: .now, by: 30)) { context in
							AgentSessionRow(session: session, now: context.date) {
								store.send(.automation(.ui(.disconnectSession(session.id))))
							}
						}
					}
				},
				footer: {
					Text(localized: .appUI.automation.sessions.footer)
				}
			)
		}
	}

	/// What the person allowed the client from a refusal's note (DEV-1459), each with Remove.
	/// Shown only while it has any.
	@ViewBuilder
	private var allowances: some View {
		let allowances = store.automationPreferences.allowances.filter { allowance in
			allowance.clientID == client.id && allowance.isCurrent(at: Date())
		}
		if !allowances.isEmpty {
			SettingsSection(String.localized(.appUI.automation.allowances.title)) {
				ForEach(allowances, id: \.self) { allowance in
					SettingsRow(
						allowanceTitle(allowance),
						detail: allowanceDetail(allowance)
					) {
						Button(String.localized(.appUI.automation.passwordSiteRemove)) {
							store.send(.automation(.ui(.removeAllowance(allowance))))
						}
					}
				}
			}
		}
	}

	/// What the person let the client do without asking, from approval cards (DEV-1474,
	/// DEV-1560), each with its scope, what it covers, Remove and, for a timed one, the time left.
	/// A tab rule goes with its tab. Shown only while it has any.
	@ViewBuilder
	private var approvalRules: some View {
		TimelineView(.periodic(from: .now, by: 60)) { context in
			let rules = store.automationPreferences.approvalRules.filter { rule in
				rule.clientID == client.id
				&& rule.isCurrent(at: context.date)
				&& rule.scope.tabID.map { store.state.automationTab($0) != nil } != false
			}
			if !rules.isEmpty {
				SettingsSection(
					String.localized(.appUI.automation.approvalRules.title),
					footer: String.localized(.appUI.automation.approvalRules.footer)
				) {
					ForEach(rules) { rule in
						SettingsRow(approvalRuleTitle(rule), detail: approvalRuleDetail(rule, now: context.date)) {
							Button(String.localized(.appUI.automation.passwordSiteRemove)) {
								store.send(.automation(.ui(.removeApprovalRule(rule.id))))
							}
						}
					}
				}
			}
		}
	}

	private func approvalRuleTitle(_ rule: AutomationApprovalRule) -> String {
		let profile = rule.scope.profileID.flatMap { store.workspace.profiles[id: $0]?.name } ?? ""
		switch rule.scope {
		case let .tab(_, tabID, origin):
			let tab = store.state.automationTab(tabID)?.displayTitle ?? AgentDenialText.siteName(origin)
			return String.localized(.appUI.automation.approvalRules.tab(tab, AgentDenialText.siteName(origin), profile))
		case let .site(_, origin):
			return String.localized(.appUI.automation.preset.detail.inProfile(AgentDenialText.siteName(origin), profile))
		case let .space(_, spaceID):
			let space = store.workspace.spaces[id: spaceID]?.name ?? ""
			return String.localized(.appUI.automation.preset.detail.inProfile(space, profile))
		case .profile:
			return String.localized(.appUI.automation.wholeProfile(profile))
		case .everywhere:
			return String.localized(.appUI.automation.approvalRules.everywhere)
		}
	}

	private func approvalRuleDetail(
		_ rule: AutomationApprovalRule,
		now: Date
	) -> String {
		let tier = String.localized(.appUI.automation.approvalRules.allows(
			AutomationApprovalView.actionName(rule.action, tier: rule.tier)
		))
		guard let expiresAt = rule.expiresAt else { return tier }
		let left = Duration.seconds(max(60, expiresAt.timeIntervalSince(now)))
			.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
		return tier + "\n" + String.localized(.appUI.automation.approvalRules.left(left))
	}

	private func allowanceTitle(_ allowance: AutomationAllowance) -> String {
		let site = allowance.origin.map(AgentDenialText.siteName)
		let profile = store.workspace.profiles[id: allowance.profileID]?.name
		switch (site, profile) {
		case let (site?, profile?): return String.localized(.appUI.automation.preset.detail.inProfile(site, profile))
		case let (site?, nil): return site
		case let (nil, profile?): return String.localized(.appUI.automation.wholeProfile(profile))
		case (nil, nil): return ""
		}
	}

	private func allowanceDetail(_ allowance: AutomationAllowance) -> String {
		let classes = allowance.capabilities.map(AgentDenialText.capabilityName).formatted(.list(type: .and))
		guard let expiresAt = allowance.expiresAt else { return classes }
		let until = String.localized(.appUI.automation.allowances.until(expiresAt.formatted(date: .omitted, time: .shortened)))
		return classes + "\n" + until
	}

	@ViewBuilder
	private var temporaryAccess: some View {
		switch store.automation.mutationGrant(for: client, now: Date()) {
		case .none:
			HStack(spacing: 10) {
				rowIcon("timer")
				Text(localized: .appUI.automation.temporary)
				Spacer(minLength: 12)
				Button(String.localized(.appUI.automation.temporaryAllow)) {
					change { $0.mutationGrantUntil = Date().addingTimeInterval(900) }
				}
				.disabled(!canGrantTemporaryAccess)
			}
			.capabilityRow()

		case let .temporary(until):
			HStack(spacing: 10) {
				rowIcon("timer")
				Text(localized: .appUI.automation.grantUntil)
				Text(until, style: .time)
				Spacer()
				revokeGrantButton
			}
			.capabilityRow()

		case let .headlessRun(until):
			HStack(spacing: 10) {
				rowIcon("timer")
				if let until {
					Text(localized: .appUI.automation.headlessRunGrantUntil)
					Text(until, style: .time)
				} else {
					Text(localized: .appUI.automation.headlessRunGrant)
				}
				Spacer()
				revokeGrantButton
			}
			.capabilityRow()
		}
	}

	private func rowIcon(_ symbol: String) -> some View {
		Image(systemName: symbol)
			.font(.system(size: 13))
			.foregroundStyle(.secondary)
			.frame(width: 20)
			.accessibilityHidden(true)
	}

	private var canGrantTemporaryAccess: Bool {
		client.allowsRead
			&& (client.allowsManagement || client.allowsPageInteraction)
			&& client.approvalPolicy != .never
			&& !client.scopes.isEmpty
	}

	/// A developer-tier class can be granted only with developer mode on, and
	/// removed at any time.
	private func developerCapability(
		_ symbol: String,
		_ title: _XCStringResource,
		note: _XCStringResource,
		_ value: AutomationCapability
	) -> some View {
		capability(symbol, title, note: note, capability(value))
			.disabled(!store.settings.general.developerModeEnabled && !client.capabilities.contains(value))
	}

	private func capability(_ capability: AutomationCapability) -> Binding<Bool> {
		Binding(
			get: { client.capabilities.contains(capability) },
			set: { granted in
				change { client in
					if granted {
						client.capabilities.insert(capability)
					} else {
						client.capabilities.remove(capability)
					}
				}
			}
		)
	}

	/// One access class: its icon, its name and a switch. What it allows is the row's tooltip and
	/// VoiceOver hint, so the list stays short.
	private func capability(
		_ symbol: String,
		_ title: _XCStringResource,
		note: _XCStringResource,
		_ isOn: Binding<Bool>
	) -> some View {
		HStack(spacing: 10) {
			rowIcon(symbol)
			Text(localized: title)
			Spacer(minLength: 12)
			Toggle(String.localized(title), isOn: isOn)
				.toggleStyle(.switch)
				.controlSize(.small)
				.labelsHidden()
		}
		.capabilityRow()
		.help(String.localized(note))
		.accessibilityElement(children: .combine)
		.accessibilityHint(Text(localized: note))
	}

	private var revokeGrantButton: some View {
		Button(String.localized(.appUI.automation.revokeTemporary)) {
			change { $0.mutationGrantUntil = nil }
		}
	}

	private func binding(_ keyPath: WritableKeyPath<AutomationClient, Bool>) -> Binding<Bool> {
		Binding(
			get: { client[keyPath: keyPath] },
			set: { value in change { $0[keyPath: keyPath] = value } }
		)
	}

	private func change(_ edit: (inout AutomationClient) -> Void) {
		var client = client
		edit(&client)
		store.send(.automation(.ui(.updateClient(client))))
	}
}

// MARK: - Permitted context

/// A client's Permitted context as a tree (DEV-1435): each profile, then its Favorites and spaces,
/// then their tabs. Every row with children opens and closes; a space starts closed and says how
/// many tabs it has and how many are chosen. The switches set the same scopes the flat list did.
internal struct AgentContextTree: View {
	internal let store: StoreOf<AppFeature>
	internal let client: AutomationClient

	internal var body: some View {
		// One row for the whole tree, so the card draws no line between profiles: their rows and
		// indentation group them.
		let tree: AutomationContextTree = .init(store.workspace)
		VStack(alignment: .leading, spacing: 8) {
			ForEach(tree.profiles) { row in
				profile(row)
			}
		}
		.padding(.vertical, 8)
	}

	private func profile(_ row: AutomationContextTree.ProfileRow) -> some View {
		let wholeProfile: Bool = client.scopes.contains(.profile(row.profile.id))
		return AgentContextRow(isExpanded: expanded(.profile(row.profile.id))) {
			Toggle(
				String.localized(.appUI.automation.wholeProfile(row.profile.name)),
				isOn: scope(.profile(row.profile.id))
			)

			// All profiles holds each of them; its own switch lets go (DEV-1428).
			.disabled(client.reachesAllProfiles)
			Spacer(minLength: 12)
			caption(.appUI.automation.context.spaceCount(row.spaces.count))
		} children: {
			if !row.favorites.isEmpty {
				AgentContextRow(isExpanded: expanded(.favorites(row.profile.id))) {
					// Favorites have no grant of their own: a star where the others have a switch.
					Image(systemName: "star")
						.foregroundStyle(.secondary)
						.frame(width: 16)
						.accessibilityHidden(true)
					Text(localized: .appUI.sidebar.favorites)
					Spacer(minLength: 12)
					summary(favorites: row.favorites, wholeProfile: wholeProfile)
				} children: {
					tabs(row.favorites, disabled: wholeProfile)
				}
			}
			ForEach(row.spaces) { space in
				AgentContextRow(isExpanded: space.tabs.isEmpty ? nil : expanded(.space(space.id))) {
					Toggle(space.space.name, isOn: scope(.space(space.id, profileID: space.space.profileID)))
						.disabled(wholeProfile)
					Spacer(minLength: 12)
					summary(space)
				} children: {
					tabs(space.tabs, disabled: wholeProfile)
				}
			}
		}
	}

	private func tabs(
		_ items: [AutomationContextTree.Item],
		disabled: Bool
	) -> some View {
		ForEach(items) { item in
			AgentContextRow(isExpanded: nil) {
				Toggle(
					item.tab.displayTitle,
					isOn: scope(.tab(item.id, profileID: item.tab.profileID, location: item.location))
				)
				.font(.caption)
				.lineLimit(1)
				.disabled(disabled)
				Spacer(minLength: 0)
			} children: {
				EmptyView()
			}
		}
	}

	private func caption(_ resource: _XCStringResource) -> some View {
		Text(localized: resource)
			.font(.caption)
			.foregroundStyle(.secondary)
	}

	private func summary(_ space: AutomationContextTree.SpaceRow) -> some View {
		Group {
			switch AutomationContextTree.summary(of: space, scopes: client.scopes) {
			case let .tabs(count): Text(localized: .appUI.automation.context.tabCount(count))
			case let .included(count) where count > 0: Text(localized: .appUI.automation.context.allTabs(count))
			case let .included(count): Text(localized: .appUI.automation.context.tabCount(count))
			case let .chosen(chosen, of: count): Text(localized: .appUI.automation.context.chosenTabs(chosen, count))
			}
		}
		.font(.caption)
		.foregroundStyle(.secondary)
	}

	private func summary(
		favorites: [AutomationContextTree.Item],
		wholeProfile: Bool
	) -> some View {
		let chosen: Int = AutomationContextTree.chosen(favorites, scopes: client.scopes)
		return Group {
			if wholeProfile {
				Text(localized: .appUI.automation.context.allTabs(favorites.count))
			} else if chosen > 0 {
				Text(localized: .appUI.automation.context.chosenTabs(chosen, favorites.count))
			} else {
				Text(localized: .appUI.automation.context.tabCount(favorites.count))
			}
		}
		.font(.caption)
		.foregroundStyle(.secondary)
	}

	private func expanded(_ node: AutomationContextOutline.Node) -> Binding<Bool> {
		Binding(
			get: { store.automation.contextOutline.isExpanded(node) },
			set: { store.send(.automation(.ui(.contextExpanded(node, $0)))) }
		)
	}

	private func scope(_ scope: AutomationScope) -> Binding<Bool> {
		Binding(
			get: { client.scopes.contains(scope) },
			set: { enabled in
				var client = client
				client.scopes.removeAll { $0 == scope }
				if enabled { client.scopes.append(scope) }
				store.send(.automation(.ui(.updateClient(client))))
			}
		)
	}
}

/// A row of the Permitted context: a disclosure arrow when it has children, then its label, and
/// its children under it, indented one level. A row without children keeps the arrow's room, so
/// every label at one level starts at the same place.
private struct AgentContextRow<Label: View, Children: View>: View {
	private let isExpanded: Binding<Bool>?
	private let label: Label
	private let children: Children

	init(
		isExpanded: Binding<Bool>?,
		@ViewBuilder label: () -> Label,
		@ViewBuilder children: () -> Children
	) {
		self.isExpanded = isExpanded
		self.label = label()
		self.children = children()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: 6) {
				if let isExpanded {
					Button {
						withAnimation(.snappy(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
					} label: {
						Image(systemName: "chevron.right")
							.font(.system(size: 10, weight: .semibold))
							.foregroundStyle(.secondary)
							.rotationEffect(isExpanded.wrappedValue ? .degrees(90) : .zero)
							.frame(width: AgentContextRowMetrics.arrow, height: AgentContextRowMetrics.arrow)
							.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.accessibilityLabel(
						Text(localized: isExpanded.wrappedValue ? .appUI.automation.context.hideContents : .appUI.automation.context.showContents)
					)
				} else {
					Color.clear
						.frame(width: AgentContextRowMetrics.arrow, height: AgentContextRowMetrics.arrow)
						.accessibilityHidden(true)
				}
				label
			}
			.padding(.vertical, 4)
			if isExpanded?.wrappedValue == true {
				VStack(alignment: .leading, spacing: 0) {
					children
				}
				.padding(.leading, AgentContextRowMetrics.arrow + 6)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

private enum AgentContextRowMetrics {
	/// The disclosure arrow's square, and the room a row without one keeps.
	static let arrow: CGFloat = 14
}

extension View {
	/// A compact Settings row, for the long list of access classes.
	fileprivate func capabilityRow() -> some View {
		padding(.vertical, 6)
			.frame(minHeight: 34)
	}
}

// MARK: - Saving files

/// Where a client that may save files saves them (DEV-1461): each folder it may use, the folder
/// the person picked, whether a file may be replaced, and the largest file.
private struct AgentFileSavingSection: View {
	fileprivate let saving: AutomationFileSaving
	fileprivate let change: (AutomationFileSaving) -> Void

	fileprivate var body: some View {
		SettingsSection(
			String.localized(.appUI.automation.saveFilesSection),
			content: {
				folder(.downloads, symbol: "arrow.down.circle")
				folder(.temporary, symbol: "clock.arrow.circlepath")
				chosenFolder
				HStack(spacing: 10) {
					icon("doc.on.doc")
					Text(localized: .appUI.automation.saveFilesReplace)
					Spacer(minLength: 12)
					Toggle(String.localized(.appUI.automation.saveFilesReplace), isOn: Binding(
						get: { saving.allowsReplacing },
						set: { value in edit { $0.allowsReplacing = value } }
					))
					.toggleStyle(.switch)
					.controlSize(.small)
					.labelsHidden()
				}
				.capabilityRow()
				.help(String.localized(.appUI.automation.saveFilesReplaceNote))
				HStack(spacing: 10) {
					icon("scalemass")
					Text(localized: .appUI.automation.saveFilesLimit)
					Spacer(minLength: 12)
					Picker(
						String.localized(.appUI.automation.saveFilesLimit),
						selection: Binding(
							get: { saving.maximumBytes },
							set: { value in edit { $0.maximumBytes = value } }
						)
					) {
						ForEach(AutomationFileSaving.sizeLimits, id: \.self) { limit in
							Text(Int64(limit).formatted(.byteCount(style: .file))).tag(limit)
						}
					}
					.labelsHidden()
					.fixedSize()
				}
				.capabilityRow()
			},
			footer: {
				Text(localized: .appUI.automation.saveFilesFooter)
			}
		)
	}

	private func folder(_ folder: AutomationSaveFolder, symbol: String) -> some View {
		HStack(spacing: 10) {
			icon(symbol)
			Text(folder.title)
			Spacer(minLength: 12)
			Toggle(folder.title, isOn: allows(folder))
				.toggleStyle(.switch)
				.controlSize(.small)
				.labelsHidden()
		}
		.capabilityRow()
	}

	/// The picked folder's path under its name, and Choose… to pick one; its switch waits for a folder.
	private var chosenFolder: some View {
		HStack(spacing: 10) {
			icon("folder")
			VStack(alignment: .leading, spacing: 2) {
				Text(AutomationSaveFolder.chosen.title)
				if let path = saving.chosenFolder {
					Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
			Spacer(minLength: 12)
			Button(String.localized(.appUI.automation.saveFolderChoose)) {
				chooseFolder()
			}
			Toggle(AutomationSaveFolder.chosen.title, isOn: allows(.chosen))
				.toggleStyle(.switch)
				.controlSize(.small)
				.labelsHidden()
				.disabled(saving.chosenFolder == nil)
		}
		.capabilityRow()
	}

	private func allows(_ folder: AutomationSaveFolder) -> Binding<Bool> {
		Binding(
			get: { saving.allows(folder) },
			set: { isOn in
				edit { saving in
					if isOn {
						saving.folders.insert(folder)
					} else {
						saving.folders.remove(folder)
					}
				}
			}
		)
	}

	private func chooseFolder() {
		let panel: NSOpenPanel = .init()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		panel.allowsMultipleSelection = false
		panel.prompt = String.localized(.appUI.automation.saveFolderChoose)
		panel.begin { response in
			guard response == .OK, let url = panel.url else { return }

			let path = url.standardizedFileURL.path(percentEncoded: false)
			MainActor.assumeIsolated {
				edit { saving in
					saving.chosenFolder = path
					saving.folders.insert(.chosen)
				}
			}
		}
	}

	private func edit(_ update: (inout AutomationFileSaving) -> Void) {
		var saving = saving
		update(&saving)
		change(saving)
	}

	private func icon(_ symbol: String) -> some View {
		Image(systemName: symbol)
			.font(.system(size: 13))
			.foregroundStyle(.secondary)
			.frame(width: 20)
			.accessibilityHidden(true)
	}
}

// MARK: - A session

/// One open session: what the agent is and where it works, when it connected and last called,
/// and Disconnect (DEV-1456).
private struct AgentSessionRow: View {
	fileprivate let session: AutomationSession
	fileprivate let now: Date
	fileprivate let disconnect: () -> Void

	fileprivate var body: some View {
		HStack(spacing: 10) {
			Image(systemName: "terminal")
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.frame(width: 20)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.lineLimit(1)
					.truncationMode(.middle)
				if let activity {
					Text(activity)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				if let processID = session.helper?.processID {
					Text(localized: .appUI.automation.session.process(Int(processID)))
						.font(.caption)
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}
			.accessibilityElement(children: .combine)
			.help(session.helper?.workingDirectory ?? "")
			Spacer(minLength: 12)
			Button(String.localized(.appUI.automation.session.disconnect), action: disconnect)
				.accessibilityIdentifier("automation-disconnect-\(session.id)")
		}
		.settingsGroupRow()
	}

	/// "claude in arx-browser": the parent process and the last part of its folder, either alone
	/// when the other is unknown.
	private var title: String {
		let name = session.helper?.parentName
		let folder = session.helper?.workingDirectory.map { URL(fileURLWithPath: $0).lastPathComponent }
		switch (name, folder) {
		case let (name?, folder?): return String.localized(.appUI.automation.session.named(name, folder))
		case let (name?, nil): return name
		case let (nil, folder?): return folder
		case (nil, nil): return String.localized(.appUI.automation.session.unnamed)
		}
	}

	private var activity: String? {
		guard session.connectedAt != .distantPast else { return nil }
		let connected = Calendar.current.isDate(session.connectedAt, inSameDayAs: now)
			? session.connectedAt.formatted(date: .omitted, time: .shortened)
			: session.connectedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
		guard let lastCall = session.lastCallAt else {
			return String.localized(.appUI.automation.session.idle(connected))
		}
		let formatter = RelativeDateTimeFormatter()
		formatter.dateTimeStyle = .named
		formatter.unitsStyle = .full
		let ago = formatter.localizedString(for: min(lastCall, now), relativeTo: now)
		return String.localized(.appUI.automation.session.activity(connected, ago))
	}
}
