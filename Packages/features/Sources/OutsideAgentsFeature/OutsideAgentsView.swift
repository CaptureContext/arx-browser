import AgentToolsClient
import AppUI
import BrowserAutomationClient
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// The command, the MCP switch and the agent apps, as one scrolling column: onboarding's
/// "Outside agents" page shows it inside its page layout.
///
/// Settings › MCP shows the same parts as grouped sections instead (`OutsideAgentsSwitchSection`,
/// `OutsideAgentsAppsSection`, `OutsideAgentsToolSection`, `OutsideAgentsPermissionsSection`).
/// Every control is a standard button or toggle, so it works with the keyboard and VoiceOver;
/// what Add… opens is a sheet with Cancel on Escape.
public struct OutsideAgentsView: View {
	public let store: StoreOf<OutsideAgents>

	public init(store: StoreOf<OutsideAgents>) {
		self.store = store
	}

	public var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			toolSection
			Divider()
			mcpSection
			Divider()
			agentsSection
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.outsideAgentsChecks(store)
	}

	// MARK: - Command-line tool

	private var toolSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: .appUI.outsideAgents.tool.title)
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					Text(localized: .appUI.outsideAgents.tool.detail)
						.foregroundStyle(.secondary)
					OutsideAgentsToolStatus(store: store)
				}
				.font(.callout)
				.accessibilityElement(children: .combine)

				Spacer(minLength: 12)
				OutsideAgentsToolButtons(store: store)
			}
			OutsideAgentsPathAdvice(store: store)
		}
	}

	// MARK: - MCP

	private var mcpSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			// The switch at the row's trailing edge, as Settings draws every switch.
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: .appUI.outsideAgents.mcp.toggle)
						.font(.headline)
					OutsideAgentsMCPStatus(store: store)
						.font(.callout)
				}
				Spacer(minLength: 12)
				OutsideAgentsMCPSwitch(store: store)
			}
			.accessibilityElement(children: .combine)

			VStack(alignment: .leading, spacing: 4) {
				Text(localized: .appUI.outsideAgents.permissions.title)
					.font(.callout.weight(.semibold))
				ForEach(OutsideAgentsPermissionsSection.permissions, id: \.self) { permission in
					OutsideAgentsPermissionLabel(permission)
						.font(.callout)
				}
			}
			.accessibilityElement(children: .combine)
		}
	}

	// MARK: - Agent apps

	private var agentsSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(localized: .appUI.outsideAgents.agents.title)
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			OutsideAgentsBlockerNote(store: store)
				.font(.callout)

			if let apps = store.apps {
				ForEach(apps) { app in
					OutsideAgentsAppRow(store: store, app: app)
				}
			} else {
				Text(localized: .appUI.outsideAgents.agents.checking)
					.font(.callout)
					.foregroundStyle(.secondary)
			}
		}
	}
}

// MARK: - Settings › MCP

/// Let outside agents use Arx, as a Settings row: the switch at its trailing edge and the
/// server's state under its title.
public struct OutsideAgentsSwitchSection: View {
	private let store: StoreOf<OutsideAgents>

	public init(store: StoreOf<OutsideAgents>) {
		self.store = store
	}

	public var body: some View {
		SettingsSection {
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: .appUI.outsideAgents.mcp.toggle)
					OutsideAgentsMCPStatus(store: store)
						.font(.caption)
				}
				Spacer(minLength: 16)

				// Small, as every Settings switch.
				OutsideAgentsMCPSwitch(store: store)
					.controlSize(.small)
			}
			.settingsGroupRow()
			.accessibilityElement(children: .combine)
		}
	}
}

/// The agent apps, one row each: its name and state, a checkmark once Arx is in it, and Add…,
/// which opens the review with its setup to copy.
public struct OutsideAgentsAppsSection: View {
	private let store: StoreOf<OutsideAgents>

	public init(store: StoreOf<OutsideAgents>) {
		self.store = store
	}

	public var body: some View {
		SettingsSection(String.localized(.appUI.outsideAgents.agents.title)) {
			if let apps = store.apps {
				ForEach(apps) { app in
					OutsideAgentsAppRow(store: store, app: app)
						.settingsGroupRow()
				}
				ForEach(store.offeredFxTools, id: \.self) { tool in
					OutsideAgentsFxToolRow(tool: tool) { store.send(.ui(.copy(tool.installCommand))) }
						.settingsGroupRow()
				}
			} else {
				Text(localized: .appUI.outsideAgents.agents.checking)
					.foregroundStyle(.secondary)
					.settingsGroupRow()
			}
		} footer: {
			OutsideAgentsBlockerNote(store: store)
		}
	}
}

/// The arx command: where it is and Install, Update or Uninstall, and the PATH line when the
/// shell can't find it.
public struct OutsideAgentsToolSection: View {
	private let store: StoreOf<OutsideAgents>

	public init(store: StoreOf<OutsideAgents>) {
		self.store = store
	}

	public var body: some View {
		SettingsSection(String.localized(.appUI.outsideAgents.tool.title)) {
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(localized: .appUI.outsideAgents.tool.detail)
					OutsideAgentsToolStatus(store: store)
						.font(.caption)
				}
				.accessibilityElement(children: .combine)
				Spacer(minLength: 16)
				OutsideAgentsToolButtons(store: store)
			}
			.settingsGroupRow()
			if store.isToolInstalled, store.tool?.isOnPath != true, store.tool != nil {
				OutsideAgentsPathAdvice(store: store)
					.settingsGroupRow()
			}
		}
	}
}

/// What a connected agent can do, in plain words: the standing permissions every client has.
public struct OutsideAgentsPermissionsSection: View {
	public init() {}

	public var body: some View {
		// One row of four lines: it's reference, not four settings.
		SettingsSection(String.localized(.appUI.outsideAgents.permissions.title)) {
			VStack(alignment: .leading, spacing: 6) {
				ForEach(Self.permissions, id: \.self) { permission in
					OutsideAgentsPermissionLabel(permission)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.vertical, 10)
			.accessibilityElement(children: .combine)
		}
	}

	internal static var permissions: [String] {
		[
			String.localized(.appUI.outsideAgents.permissions.scope),
			String.localized(.appUI.outsideAgents.permissions.read),
			String.localized(.appUI.outsideAgents.permissions.change),
			String.localized(.appUI.outsideAgents.permissions.destructive),
		]
	}
}

extension View {
	/// Checks the command and the apps when shown and again when Arx becomes active (the
	/// parent sends that), and presents what Add… opens. Settings › MCP attaches it once.
	public func outsideAgentsChecks(_ store: StoreOf<OutsideAgents>) -> some View {
		modifier(OutsideAgentsChecks(store: store))
	}
}

private struct OutsideAgentsChecks: ViewModifier {
	internal let store: StoreOf<OutsideAgents>

	internal func body(content: Content) -> some View {
		content
			.task { store.send(.ui(.task)) }
			.sheet(
				isPresented: Binding(
					get: { store.reviewedApp != nil },
					set: { isPresented in
						if !isPresented {
							store.send(.ui(.cancelReview))
						}
					}
				)
			) {
				if let app = store.reviewedApp {
					OutsideAgentsReview(
						app: app,
						blocker: store.addBlocker,
						canAdd: store.state.canAdd(app),
						add: { store.send(.ui(.confirmAdd)) },
						copySetup: { store.send(.ui(.copy(app.snippet))) },
						cancel: { store.send(.ui(.cancelReview)) }
					)
				}
			}
	}
}

// MARK: - Parts

private struct OutsideAgentsMCPSwitch: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		Toggle(
			String.localized(.appUI.outsideAgents.mcp.toggle),
			isOn: Binding(
				get: { store.mcp == .on || store.mcp == .starting },
				set: { store.send(.ui(.setMCPEnabled($0))) }
			)
		)
		.toggleStyle(.switch)
		.labelsHidden()
	}
}

private struct OutsideAgentsMCPStatus: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		Text(text)
			.foregroundStyle(store.mcp == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
			.fixedSize(horizontal: false, vertical: true)
	}

	private var text: String {
		switch store.mcp {
		case .off: String.localized(.appUI.outsideAgents.mcp.off)
		case .starting: String.localized(.appUI.outsideAgents.mcp.starting)
		case .on: String.localized(.appUI.outsideAgents.mcp.on)
		case .failed: String.localized(.appUI.outsideAgents.mcp.failed)
		}
	}
}

private struct OutsideAgentsPermissionLabel: View {
	private let text: String

	internal init(_ text: String) {
		self.text = text
	}

	internal var body: some View {
		Label {
			Text(text)
				.fixedSize(horizontal: false, vertical: true)
		} icon: {
			Image(systemName: "checkmark.shield")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
		}
	}
}

private struct OutsideAgentsToolStatus: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		if let text {
			Text(text)
				.foregroundStyle(store.toolFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var text: String? {
		if store.toolFailed {
			return String.localized(.appUI.outsideAgents.tool.failed)
		}

		guard let tool = store.tool
		else { return nil }

		return switch tool.installation {
		case .unavailable: String.localized(.appUI.outsideAgents.tool.unavailable)
		case .notInstalled: String.localized(.appUI.outsideAgents.tool.notInstalled)
		case .current: String.localized(.appUI.outsideAgents.tool.installed(tool.location))
		case .outdated: String.localized(.appUI.outsideAgents.tool.outdated(tool.location))
		case .blocked: String.localized(.appUI.outsideAgents.tool.blocked(tool.location))
		}
	}
}

private struct OutsideAgentsToolButtons: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		if store.toolActivity != nil {
			ProgressView()
				.controlSize(.small)
				.accessibilityLabel(Text(localized: .appUI.outsideAgents.tool.working))
		} else {
			switch store.tool?.installation {
			case .notInstalled:
				Button(String.localized(.appUI.outsideAgents.tool.install)) {
					store.send(.ui(.installTool))
				}

			case .outdated:
				HStack {
					Button(String.localized(.appUI.outsideAgents.tool.uninstall)) {
						store.send(.ui(.uninstallTool))
					}
					Button(String.localized(.appUI.outsideAgents.tool.update)) {
						store.send(.ui(.installTool))
					}
				}

			case .current:
				Button(String.localized(.appUI.outsideAgents.tool.uninstall)) {
					store.send(.ui(.uninstallTool))
				}

			case .unavailable, .blocked, nil:
				EmptyView()
			}
		}
	}
}

/// The line to add to the shell's profile when `~/.local/bin` isn't on its PATH.
private struct OutsideAgentsPathAdvice: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		if store.isToolInstalled, let tool = store.tool, tool.isOnPath != true {
			VStack(alignment: .leading, spacing: 6) {
				Text(
					localized: tool.isOnPath == false
					? .appUI.outsideAgents.path.missing(tool.pathAdvice.profile)
					: .appUI.outsideAgents.path.unknown(tool.pathAdvice.profile)
				)
				.font(.callout)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)

				OutsideAgentsSnippet(
					text: tool.pathAdvice.line,
					copyTitle: String.localized(.appUI.outsideAgents.copy)
				) {
					store.send(.ui(.copy(tool.pathAdvice.line)))
				}
			}
		}
	}
}

/// Why Add can't write yet, or nothing when it can.
private struct OutsideAgentsBlockerNote: View {
	internal let store: StoreOf<OutsideAgents>

	internal var body: some View {
		switch store.addBlocker {
		case .needsTool:
			Text(localized: .appUI.outsideAgents.agents.needsTool)
				.foregroundStyle(.secondary)

		case .needsMCP:
			Text(localized: .appUI.outsideAgents.agents.needsSwitch)
				.foregroundStyle(.secondary)

		case nil:
			EmptyView()
		}
	}
}

/// An agent app: its name and state, a checkmark once Arx is in it, and one button, Add…, which
/// opens the review. Copying the setup and adding again are in there (DEV-1435).
private struct OutsideAgentsAppRow: View {
	internal let store: StoreOf<OutsideAgents>
	internal let app: AgentApp

	internal var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: app.agent.title)
				Text(status)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			.accessibilityElement(children: .combine)

			Spacer(minLength: 12)

			if app.isConfigured {
				Image(systemName: "checkmark.circle.fill")
					.foregroundStyle(.green)
					.accessibilityLabel(Text(localized: .appUI.outsideAgents.agent.addedLabel))
			}
			Button(String.localized(.appUI.outsideAgents.agent.add)) {
				store.send(.ui(.review(app.agent)))
			}
			.disabled(store.adding != nil)
			.accessibilityLabel(Text(localized: .appUI.outsideAgents.agent.addLabel(app.agent.title)))
		}
		.opacity(app.isInstalled ? 1 : 0.7)
	}

	private var status: String {
		if store.adding == app.agent {
			return String.localized(.appUI.outsideAgents.agent.adding)
		}

		if store.failedAgent == app.agent {
			return String.localized(.appUI.outsideAgents.agent.failed)
		}

		if app.isConfigured {
			return String.localized(.appUI.outsideAgents.agent.added)
		}

		if app.agent.workspace != nil, let tool = AgentWorkspaces.Tool(kind: app.agent.kind) {
			return String.localized(.appUI.outsideAgents.agent.fxWorkspace(tool.rawValue))
		}

		return app.isInstalled
		? String.localized(.appUI.outsideAgents.agent.found)
		: String.localized(.appUI.outsideAgents.agent.notFound)
	}
}

/// An offer of fxclaude or fxcodex for an app found on this Mac (DEV-1450): what it's for, its
/// install line to copy, and its page. Arx never runs the install itself.
private struct OutsideAgentsFxToolRow: View {
	internal let tool: FxTool
	internal let copy: () -> Void

	internal var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.outsideAgents.fx.title(tool.appName))
				Text(localized: .appUI.outsideAgents.fx.detail(tool.rawValue, tool.appName))
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.accessibilityElement(children: .combine)

			Spacer(minLength: 12)

			Link(String.localized(.appUI.outsideAgents.fx.learnMore), destination: tool.page)
			Button(String.localized(.appUI.outsideAgents.fx.copyInstall)) {
				copy()
				AccessibilityNotification.Announcement(String.localized(.appUI.outsideAgents.copied)).post()
			}
			.accessibilityLabel(Text(localized: .appUI.outsideAgents.fx.copyInstallLabel(tool.rawValue)))
		}
	}
}

/// A line of monospaced text a person can select or copy.
private struct OutsideAgentsSnippet: View {
	internal let text: String
	internal let copyTitle: String
	internal let copy: () -> Void

	internal var body: some View {
		HStack(alignment: .top, spacing: 8) {
			Text(verbatim: text)
				.font(.callout.monospaced())
				.textSelection(.enabled)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)

			Button(copyTitle) {
				copy()
				AccessibilityNotification.Announcement(String.localized(.appUI.outsideAgents.copied)).post()
			}
		}
		.padding(8)
		.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
	}
}

/// What Add… opens: the exact file and change, shown before anything is written, and the setup
/// to copy by hand. For an app Arx is already in, adding again replaces its client, which is how
/// a lost credential is repaired.
internal struct OutsideAgentsReview: View {
	internal let app: AgentApp
	internal let blocker: OutsideAgents.AddBlocker?
	internal let canAdd: Bool
	internal let add: () -> Void
	internal let copySetup: () -> Void
	internal let cancel: () -> Void

	internal var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(
				localized: app.isConfigured
				? .appUI.outsideAgents.review.titleAgain(app.agent.title)
				: .appUI.outsideAgents.review.title(app.agent.title)
			)
			.font(.title3.weight(.semibold))
			.accessibilityAddTraits(.isHeader)

			if app.isConfigured {
				note(.appUI.outsideAgents.review.again(app.agent.title))
			}

			switch app.change {
			case let .command(line, file)? where app.isInstalled:
				Text(localized: .appUI.outsideAgents.review.command(file))
				changeText(line)
				note(.appUI.outsideAgents.review.kept)

			case let .file(path, entry)? where app.isInstalled:
				Text(localized: .appUI.outsideAgents.review.file(path))
				changeText(entry)
				note(.appUI.outsideAgents.review.kept)

			case .some:
				note(.appUI.outsideAgents.review.notFound(app.agent.title))

			case nil:
				note(.appUI.outsideAgents.review.manualOnly(app.agent.title))
			}

			if app.isInstalled, app.change != nil {
				switch blocker {
				case .needsTool: note(.appUI.outsideAgents.agents.needsTool)
				case .needsMCP: note(.appUI.outsideAgents.review.needsSwitch)
				case nil: EmptyView()
				}
			}

			Divider()

			Text(localized: .appUI.outsideAgents.review.manual)
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			OutsideAgentsSnippet(
				text: app.snippet,
				copyTitle: String.localized(.appUI.outsideAgents.agent.copySetup),
				copy: copySetup
			)
			.accessibilityLabel(Text(localized: .appUI.outsideAgents.agent.copySetupLabel(app.agent.title)))

			HStack {
				Spacer()
				Button(String.localized(.appUI.outsideAgents.review.cancel), action: cancel)
					.keyboardShortcut(.cancelAction)
				if app.isInstalled, app.change != nil {
					Button(
						app.isConfigured
						? String.localized(.appUI.outsideAgents.review.addAgain)
						: String.localized(.appUI.outsideAgents.review.add),
						action: add
					)
					.keyboardShortcut(.defaultAction)
					.disabled(!canAdd)
				}
			}
		}
		.padding(20)
		.frame(width: 520)
	}

	private func note(_ resource: _XCStringResource) -> some View {
		Text(localized: resource)
			.font(.callout)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private func changeText(_ text: String) -> some View {
		ScrollView {
			Text(verbatim: text)
				.font(.callout.monospaced())
				.textSelection(.enabled)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(8)
		}
		.frame(maxHeight: 180)
		.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
	}
}
