import BrowserCore
import SwiftUI

/// How Arx tells the person it refused an agent (DEV-1459): what refused it, in the words of the
/// switches and presets in Settings.
public enum AgentDenialText {
	/// "Arx didn't let Claude Code do this".
	public static func title(clientName: String) -> String {
		String.localized(.appUI.automation.denial.title(clientName))
	}

	/// What refused it: the access or preset that leaves out which switches, its reach, or a rule.
	public static func detail(_ denial: AutomationDenial) -> String {
		let missing = denial.missing.map(capabilityName).formatted(.list(type: .and))
		switch denial.source {
		case .clientGrant:
			return String.localized(.appUI.automation.denial.grant(missing))

		case .profilePreset:
			let profiles = denial.profiles.formatted(.list(type: .and))
			guard let preset = denial.preset, !profiles.isEmpty
			else { return String.localized(.appUI.automation.denial.grant(missing)) }
			return String.localized(.appUI.automation.denial.preset(presetName(preset), profiles, missing))

		case .outOfReach:
			return String.localized(.appUI.automation.denial.reach)

		case .grantChanged:
			return String.localized(.appUI.automation.denial.changed)

		case .rule:
			return String.localized(.appUI.automation.denial.rule)

		case .siteRule:
			guard let press = denial.press, let site = denial.site
			else { return String.localized(.appUI.automation.denial.rule) }
			return String.localized(.appUI.automation.denial.siteRule(press.capitalized, siteName(site)))
		}
	}

	/// A site as the note names it: its host, without the scheme.
	public static func siteName(_ origin: String) -> String {
		URLComponents(string: origin)?.host ?? origin
	}

	/// The class as its switch in Settings › MCP › Clients names it.
	public static func capabilityName(_ capability: AutomationCapability) -> String {
		switch capability {
		case .read: String.localized(.appUI.automation.read)
		case .screenshots: String.localized(.appUI.automation.screenshots)
		case .recording: String.localized(.appUI.automation.recording)
		case .pageContent: String.localized(.appUI.automation.pageContent)
		case .interact: String.localized(.appUI.automation.pageInteraction)
		case .organize: String.localized(.appUI.automation.manageBrowser)
		case .browserAdmin: String.localized(.appUI.automation.browserAdmin)
		case .history: String.localized(.appUI.automation.history)
		case .downloads: String.localized(.appUI.automation.downloads)
		case .files: String.localized(.appUI.automation.files)
		case .saveFiles: String.localized(.appUI.automation.saveFiles)
		case .devtools: String.localized(.appUI.automation.devtools)
		case .networkDetails: String.localized(.appUI.automation.networkDetails)
		case .script: String.localized(.appUI.automation.script)
		case .signIn: String.localized(.appUI.automation.signInGrant)
		}
	}

	public static func presetName(_ preset: AutomationPreset) -> String {
		switch preset {
		case .readOnly: String.localized(.appUI.automation.preset.name.readOnly)
		case .askFirst: String.localized(.appUI.automation.preset.name.askFirst)
		case .standard: String.localized(.appUI.automation.preset.name.standard)
		case .extensive: String.localized(.appUI.automation.preset.name.extensive)
		case .full: String.localized(.appUI.automation.preset.name.full)
		}
	}
}

/// The buttons on a refusal's note: Allow once, Allow on the site, and Change Access…. Shared by
/// the page's note and the assistant's chat, so both offer the same answers.
public struct AgentDenialActions: View {
	private let site: String?
	private let canAllow: Bool
	private let onAllowOnce: () -> Void
	private let onAllowOnSite: () -> Void
	private let onOpenSettings: () -> Void

	public init(
		site: String?,
		canAllow: Bool,
		onAllowOnce: @escaping () -> Void,
		onAllowOnSite: @escaping () -> Void,
		onOpenSettings: @escaping () -> Void
	) {
		self.site = site
		self.canAllow = canAllow
		self.onAllowOnce = onAllowOnce
		self.onAllowOnSite = onAllowOnSite
		self.onOpenSettings = onOpenSettings
	}

	public var body: some View {
		if canAllow {
			Button(action: onAllowOnce) {
				Text(localized: .appUI.automation.approve).padding(.horizontal, 3)
			}
			.help(String.localized(.appUI.automation.denial.allowOnceHelp))
			.accessibilityIdentifier("agent-denial-allow-once")

			if let site {
				let name = AgentDenialText.siteName(site)
				Button(action: onAllowOnSite) {
					Text(localized: .appUI.automation.denial.allowOnSite(name)).padding(.horizontal, 3)
				}
				.help(String.localized(.appUI.automation.denial.allowOnSiteHelp(name)))
				.accessibilityIdentifier("agent-denial-allow-site")
			}
		}
		Button(action: onOpenSettings) {
			Text(localized: .appUI.automation.denial.openSettings).padding(.horizontal, 3)
		}
		.accessibilityIdentifier("agent-denial-settings")
	}
}

/// The note on a page an outside agent was refused on (DEV-1459), where the agent pill shows. It
/// sits in the window, never in the page, takes no focus and blocks nothing; it fades by itself.
public struct AgentDenialPill: View {
	private let clientName: String
	private let denial: AutomationDenial
	private let canAllow: Bool
	private let fadesAt: Date
	private let onAllowOnce: () -> Void
	private let onAllowOnSite: () -> Void
	private let onOpenSettings: () -> Void
	private let onDismiss: () -> Void

	@SwiftUI.State
	private var isFaded: Bool

	public init(
		clientName: String,
		denial: AutomationDenial,
		canAllow: Bool,
		fadesAt: Date,
		onAllowOnce: @escaping () -> Void,
		onAllowOnSite: @escaping () -> Void,
		onOpenSettings: @escaping () -> Void,
		onDismiss: @escaping () -> Void
	) {
		self.clientName = clientName
		self.denial = denial
		self.canAllow = canAllow
		self.fadesAt = fadesAt
		self.onAllowOnce = onAllowOnce
		self.onAllowOnSite = onAllowOnSite
		self.onOpenSettings = onOpenSettings
		self.onDismiss = onDismiss
		self._isFaded = .init(initialValue: fadesAt <= Date())
	}

	public var body: some View {
		ZStack(alignment: .top) {
			if !isFaded {
				ArxToast(
					AgentDenialText.title(clientName: clientName),
					detail: AgentDenialText.detail(denial),
					systemImage: "hand.raised"
				) {
					AgentDenialActions(
						site: denial.site,
						canAllow: canAllow,
						onAllowOnce: onAllowOnce,
						onAllowOnSite: onAllowOnSite,
						onOpenSettings: onOpenSettings
					)
					.buttonStyle(.arxRaised(size: .small))

					Button(action: onDismiss) {
						Image(systemName: "xmark")
					}
					.buttonStyle(.borderless)
					.help(String.localized(.appUI.common.close))
					.accessibilityLabel(String.localized(.appUI.common.close))
					.accessibilityIdentifier("agent-denial-dismiss")
				}
				.accessibilityIdentifier("agent-denial")
				.padding(.top, ArxToastMetrics.edgeInset)
				.transition(.opacity.combined(with: .move(edge: .top)))
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.animation(.easeOut(duration: 0.2), value: isFaded)
		.task(id: fadesAt) {
			let delay = fadesAt.timeIntervalSinceNow
			guard delay > 0 else {
				isFaded = true
				return
			}
			isFaded = false
			try? await Task.sleep(for: .seconds(delay))
			guard !Task.isCancelled else { return }
			isFaded = true
		}
	}
}
