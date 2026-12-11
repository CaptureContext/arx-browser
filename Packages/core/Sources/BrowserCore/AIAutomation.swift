import Foundation

/// Something the assistant does by itself when a tab event happens (DEV-1513): a trigger, the
/// assistant's answer about the tab, and one narrow action applied from that answer, such as
/// renaming the tab.
///
/// Off by default: Settings › Assistant › AI Commands has a switch for all automations and one for
/// each. Like AI commands they're app-wide and stay on this Mac. A run happens in the tab's own
/// profile, with that profile's assistant, and touches that tab only.
public struct AIAutomation: Codable, Equatable, Identifiable, Sendable {
	public var id: UUID
	public var name: String
	public var trigger: Trigger
	public var action: Action
	public var isEnabled: Bool

	/// The person's own words for the assistant, such as "keep it to two words". Optional.
	public var instructions: String

	public init(
		id: UUID,
		name: String,
		trigger: Trigger,
		action: Action = .renameTab,
		isEnabled: Bool = false,
		instructions: String = ""
	) {
		self.id = id
		self.name = name
		self.trigger = trigger
		self.action = action
		self.isEnabled = isEnabled
		self.instructions = instructions
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try values.decode(UUID.self, forKey: .id)
		self.name = try values.decode(String.self, forKey: .name)
		self.trigger = try values.decode(Trigger.self, forKey: .trigger)
		self.action = try values.decode(Action.self, forKey: .action)
		self.isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
		self.instructions = try values.decodeIfPresent(String.self, forKey: .instructions) ?? ""
	}

	/// When an automation runs.
	public enum Trigger: String, CaseIterable, Codable, Sendable {
		/// An open tab became a pinned tab, by any means: its menu, ⌘D, a drag, a selection's Pin
		/// Tabs. A tab opened straight into the pinned tabs or moved between pinned folders isn't one.
		case tabPinned

		/// The person chose the automation in a tab's context menu.
		case tabMenu
	}

	/// What an automation may do with the assistant's answer. Each action is narrow and names the
	/// one tab its run is for.
	public enum Action: String, CaseIterable, Codable, Sendable {
		/// The tab's title becomes the assistant's short answer.
		case renameTab

		/// The classes of access the action needs, from the same model that grants outside agents
		/// and the assistant's browser tools (``AutomationCapability``): renaming a tab is
		/// `organize`, and finding it is `read`.
		public var capabilities: Set<AutomationCapability> {
			switch self {
			case .renameTab: [.read, .organize]
			}
		}

		/// How much the action changes, as the agents' approval policies weigh it.
		public var riskTier: AutomationRiskTier {
			switch self {
			case .renameTab: .mutate
			}
		}
	}

	public enum Failure: Error, Equatable, Sendable {
		case emptyName
		case tooLong
		case duplicateID
	}

	public static let nameLimit: Int = 80
	public static let instructionsLimit: Int = 1000

	public func validate() throws {
		guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.emptyName }
		guard name.count <= Self.nameLimit, instructions.count <= Self.instructionsLimit else { throw Failure.tooLong }
	}

	/// What the assistant is asked, in English like the rest of what agents read. The page reaches
	/// it as attached, untrusted context (`AgentPrompt.render`); it gets no browser tools.
	public var prompt: String {
		var prompt: String = switch action {
		case .renameTab:
			"""
			Suggest a short title for the attached browser tab, so the person can tell it apart in \
			their sidebar: at most five words, in the page's language, with no quotes, emoji or \
			trailing punctuation. Answer with the title alone, on one line.
			"""
		}
		let instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
		if !instructions.isEmpty {
			prompt += "\n\nThe person's own instructions for this title: \(instructions)"
		}
		return prompt
	}

	/// Rename Pinned Tabs and Rename with Assistant: the automations every Mac starts with, both
	/// off. Their IDs are fixed, so a Mac never lists one twice.
	public static let defaults: [Self] = [
		.init(
			id: UUID(uuidString: "6B6E1D2A-1513-4E5B-9A51-0000000000A1")!,
			name: "Rename pinned tabs",
			trigger: .tabPinned
		),
		.init(
			id: UUID(uuidString: "6B6E1D2A-1513-4E5B-9A51-0000000000A2")!,
			name: "Rename with Assistant",
			trigger: .tabMenu
		),
	]

	/// Whether it's one of ``defaults``, which can be turned off but not deleted.
	public var isDefault: Bool {
		Self.defaults.contains { $0.id == id }
	}
}

/// Every automation and the switch for all of them, off by default.
public struct AIAutomationPreferences: Codable, Equatable, Sendable {
	/// Automations run only while this is on, whatever their own switches say.
	public var isEnabled: Bool
	public var automations: [AIAutomation]

	public init(
		isEnabled: Bool = false,
		automations: [AIAutomation] = AIAutomation.defaults
	) {
		self.isEnabled = isEnabled
		self.automations = automations
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
		var automations = try values.decodeIfPresent([AIAutomation].self, forKey: .automations) ?? []

		// A default this Mac doesn't have yet joins, off.
		for automation in AIAutomation.defaults where !automations.contains(where: { $0.id == automation.id }) {
			automations.append(automation)
		}
		self.automations = automations
	}

	/// The automations that run for `trigger` now: none while the switch for all is off.
	public func active(for trigger: AIAutomation.Trigger) -> [AIAutomation] {
		guard isEnabled else { return [] }
		return automations.filter { $0.isEnabled && $0.trigger == trigger }
	}

	public func validate() throws {
		var ids: Set<UUID> = []
		for automation in automations {
			try automation.validate()
			guard ids.insert(automation.id).inserted else { throw AIAutomation.Failure.duplicateID }
		}
	}
}

/// What one automation run may do: the run's grant, in the agents' own terms. It covers the tab the
/// run is for and nothing else, holds only the capabilities the automation's action needs, and
/// applies changes as an agent whose approval policy is "destructive only" would: a change the
/// person can undo, never one that removes or sends something. The assistant's answer is page-derived
/// and untrusted: it becomes a value for the action, never a choice of action or tab.
public struct AIAutomationScope: Equatable, Sendable {
	public var tabID: Tab.ID
	public var profileID: Profile.ID
	public var capabilities: Set<AutomationCapability>
	public var approvalPolicy: AutomationApprovalPolicy

	public init(
		automation: AIAutomation,
		tabID: Tab.ID,
		profileID: Profile.ID
	) {
		self.tabID = tabID
		self.profileID = profileID
		self.capabilities = automation.action.capabilities
		self.approvalPolicy = .destructiveOnly
	}

	/// A change a run asks for.
	public enum Change: Equatable, Sendable {
		case renameTab(Tab.ID, String)

		public var capabilities: Set<AutomationCapability> {
			switch self {
			case .renameTab: AIAutomation.Action.renameTab.capabilities
			}
		}

		public var riskTier: AutomationRiskTier {
			switch self {
			case .renameTab: AIAutomation.Action.renameTab.riskTier
			}
		}
	}

	/// Whether the run may make `change` in `organization`: its own tab, still in its profile, with
	/// capabilities the grant holds and a tier its policy applies without asking.
	public func permits(
		_ change: Change,
		in organization: BrowserOrganization
	) -> Bool {
		guard
			change.capabilities.isSubset(of: capabilities),
			approvalPolicy.skipsApproval(for: change.riskTier)
		else { return false }

		switch change {
		case let .renameTab(id, title):
			guard
				id == tabID,
				organization.tabs[id: id]?.profileID == profileID,
				AIAutomationAnswer.title(from: title) == title
			else { return false }

			return true
		}
	}
}

/// Reads the assistant's answer for an action. The answer comes from a page, so it's only ever a
/// value: a title is its first line, without quotes or Markdown, cut to ``titleLimit``.
public enum AIAutomationAnswer {
	public static let titleLimit: Int = 60

	/// The tab title an answer gives, or nil when it gives none.
	public static func title(from answer: String) -> String? {
		let line = answer
			.split(whereSeparator: \.isNewline)
			.lazy
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.first { !$0.isEmpty }
		guard var title = line else { return nil }

		// Markdown a model may add: a heading, a bullet, bold, a "Title:" label.
		while let first = title.first, "#*-•>`".contains(first) {
			title.removeFirst()
			title = title.trimmingCharacters(in: .whitespaces)
		}
		title = title.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
		if title.lowercased().hasPrefix("title:") {
			title = String(title.dropFirst("title:".count)).trimmingCharacters(in: .whitespaces)
		}
		let quotes: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "«", "»", "„", "「", "」"]
		while let first = title.first, quotes.contains(first) { title.removeFirst() }
		while let last = title.last, quotes.contains(last) || last == "." { title.removeLast() }

		// Control characters never reach a tab's title: each becomes a space, as a tab does.
		title = String(title.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
		title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
		if title.count > titleLimit {
			title = String(title.prefix(titleLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
		}
		return title.isEmpty ? nil : title
	}
}

extension BrowserOrganization {
	/// The tabs that were open, unpinned tabs in `previous` and are pinned tabs now, in this
	/// organization's order: what the "a tab is pinned" trigger fires for (DEV-1513). A tab that's
	/// new, became a Favorite, or moved between pinned places isn't one.
	public func tabsPinned(since previous: BrowserOrganization) -> [Tab.ID] {
		let before = previous.tabLocations
		let after = tabLocations
		return tabs.compactMap { tab in
			guard
				case .unpinned = before[tab.id],
				case .pinned = after[tab.id]
			else { return nil }

			return tab.id
		}
	}
}

/// One automation run, as Settings' Activity lists it (DEV-1513). Kept in memory for this launch.
public struct AIAutomationRun: Equatable, Identifiable, Sendable {
	public var id: UUID
	public var automationID: UUID
	public var tabID: Tab.ID
	public var profileID: Profile.ID

	/// The tab's title when the run started.
	public var tabTitle: String
	public var startedAt: Date
	public var status: Status

	public init(
		id: UUID,
		automationID: UUID,
		tabID: Tab.ID,
		profileID: Profile.ID,
		tabTitle: String,
		startedAt: Date,
		status: Status = .running
	) {
		self.id = id
		self.automationID = automationID
		self.tabID = tabID
		self.profileID = profileID
		self.tabTitle = tabTitle
		self.startedAt = startedAt
		self.status = status
	}

	public enum Status: Equatable, Sendable {
		/// Waiting for the assistant's answer. Stop ends it.
		case running

		/// The tab now has this title.
		case renamed(String)

		/// The assistant failed or gave no usable answer.
		case failed

		/// The person stopped it, or turned automations off.
		case stopped

		/// The change wasn't within the run's scope, or the tab moved out of it meanwhile.
		case refused
	}

	/// How many runs Activity keeps, newest first.
	public static let historyLimit: Int = 20
}
