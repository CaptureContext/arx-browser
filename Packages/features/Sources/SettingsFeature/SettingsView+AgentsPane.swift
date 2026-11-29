import AppUI
import BrowserCore
import SwiftUI

/// What Settings › MCP shows (DEV-1435). AppFeature owns the MCP server, the clients and their
/// grants, so it supplies the pane's sections and the Clients pages; Settings lays them out and
/// navigates between them.
public struct SettingsAgents {
	/// Above the Clients row: an agent's setup request waiting for an answer, and the switch that
	/// lets outside agents use Arx.
	public var overview: AnyView

	/// Under it: the permission presets, the agent apps, the command-line tool and what a
	/// connected agent can do.
	public var details: AnyView

	/// MCP › Clients: Add Client… and a row for each client.
	public var clients: AnyView

	/// A client's own page, or nothing for a client that's gone.
	public var client: (UUID) -> AnyView

	/// A client's name, for its page's title.
	public var clientName: (UUID) -> String?

	/// How many clients there are, for the Clients row.
	public var clientCount: Int

	/// Whether Clients' "+" may add one: outside agents may use Arx and the server runs.
	public var canAddClient: Bool

	public init(
		overview: AnyView,
		details: AnyView,
		clients: AnyView,
		client: @escaping (UUID) -> AnyView,
		clientName: @escaping (UUID) -> String?,
		clientCount: Int,
		canAddClient: Bool = false
	) {
		self.overview = overview
		self.details = details
		self.clients = clients
		self.client = client
		self.clientName = clientName
		self.clientCount = clientCount
		self.canAddClient = canAddClient
	}
}

extension SettingsView {
	/// The Agents pane's entries. Every row is the person's own decision (`SettingsRowIndex`),
	/// so `browser_settings` lists them for reading only.
	internal static var agentsSearchIndex: [SettingsSearchEntry] {
		let agents: [String] = SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.automation))
		return [
			.init(
				String.localized(.appUI.outsideAgents.mcp.toggle),
				// The sheet's old name finds the pane that replaced it.
				keywords: agents + [
					String.localized(.appUI.automation.title),
					String.localized(.appUI.outsideAgents.permissions.title),
				],
				in: .agents,
				destination: .row(.agents, .agentsEnabled)
			),
			.init(
				String.localized(.appUI.automation.clients),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.agentClients))
					+ [String.localized(.appUI.automation.scope), String.localized(.appUI.automation.allProfilesScope)],
				in: .agents,
				destination: .page(.agentClients)
			),
			.init(
				String.localized(.appUI.automation.preset.title),
				keywords: AutomationPreset.allCases.map(\.title),
				in: .agents,
				destination: .row(.agents, .agentPresets)
			),
			.init(
				String.localized(.appUI.outsideAgents.agents.title),
				keywords: agents + [String.localized(.appUI.outsideAgents.agent.copySetup)],
				in: .agents,
				destination: .row(.agents, .agentApps)
			),
			.init(
				String.localized(.appUI.outsideAgents.tool.title),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.commandLineTool)),
				in: .agents,
				destination: .row(.agents, .commandLineTool)
			),
		]
	}

	/// Agents: the switch first, then Clients one level down, then what sets up and limits them.
	/// While the switch is off everything stays, so a client can still be paused, revoked or
	/// narrowed without letting agents in first.
	internal var agentsPane: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			agents?.overview
			SettingsSection {
				pageRow(.agentClients)
			}
			agents?.details
		}
	}
}
