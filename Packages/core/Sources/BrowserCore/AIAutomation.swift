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

	/// The person's own words for the assistant, such as "start with the project's name". Optional.
	public var instructions: String

	/// The site a "page finished loading" automation runs on (DEV-1518), such as `github.com`:
	/// that host and its subdomains. Empty for every other trigger.
	public var site: String

	/// Ask Before Applying (DEV-1518): the run's change waits in Activity as a suggestion the
	/// person applies or dismisses, as an agent's would under the "always ask" approval policy.
	/// Off, a change the person can undo applies straight away. A notification never asks.
	public var asksFirst: Bool

	public init(
		id: UUID,
		name: String,
		trigger: Trigger,
		action: Action = .renameTab,
		isEnabled: Bool = false,
		instructions: String = "",
		site: String = "",
		asksFirst: Bool = false
	) {
		self.id = id
		self.name = name
		self.trigger = trigger
		self.action = action
		self.isEnabled = isEnabled
		self.instructions = instructions
		self.site = site
		self.asksFirst = asksFirst
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try values.decode(UUID.self, forKey: .id)
		self.name = try values.decode(String.self, forKey: .name)
		self.trigger = try values.decode(Trigger.self, forKey: .trigger)
		self.action = try values.decode(Action.self, forKey: .action)
		self.isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
		self.instructions = try values.decodeIfPresent(String.self, forKey: .instructions) ?? ""
		self.site = try values.decodeIfPresent(String.self, forKey: .site) ?? ""
		self.asksFirst = try values.decodeIfPresent(Bool.self, forKey: .asksFirst) ?? false
	}

	/// When an automation runs.
	public enum Trigger: String, CaseIterable, Codable, Sendable {
		/// An open tab became a pinned tab, by any means: its menu, ⌘D, a drag, a selection's Pin
		/// Tabs. A tab opened straight into the pinned tabs or moved between pinned folders isn't one.
		case tabPinned

		/// The person chose the automation in a tab's context menu.
		case tabMenu

		/// An open or pinned tab became a Favorite (DEV-1518). A tab opened straight into the
		/// Favorites isn't one.
		case tabFavorited

		/// A page on ``AIAutomation/site`` finished loading in a window, once per address: a
		/// reload of the same address doesn't run it again (DEV-1518).
		case pageLoaded

		/// A download finished (DEV-1518). Its subject is the file, not a tab, so the only action
		/// is a notification.
		case downloadFinished

		/// The actions an automation with this trigger may take.
		public var actions: [Action] {
			switch self {
			case .tabPinned, .tabMenu, .pageLoaded: Action.allCases
			// Moving a tab the person just made a Favorite would take it out of the Favorites.
			case .tabFavorited: [.renameTab, .notify]
			case .downloadFinished: [.notify]
			}
		}

		/// What a run needs to read its subject: a tab's title and address are `read`, a finished
		/// download is `downloads` (``AutomationCapability``).
		public var capabilities: Set<AutomationCapability> {
			switch self {
			case .tabPinned, .tabMenu, .tabFavorited, .pageLoaded: [.read]
			case .downloadFinished: [.downloads]
			}
		}

		/// Whether a run is about a tab, rather than a download.
		public var isAboutATab: Bool { self != .downloadFinished }
	}

	/// What an automation may do with the assistant's answer. Each action is narrow and names the
	/// one tab its run is for.
	public enum Action: String, CaseIterable, Codable, Sendable {
		/// The tab's title becomes the assistant's short answer.
		case renameTab

		/// The tab moves to the space or folder of its profile the assistant names, from the list
		/// it's given (DEV-1518). An answer that names none of them leaves the tab where it is.
		case moveTab

		/// Arx shows a notification with the assistant's one-line note (DEV-1518). Nothing in the
		/// browser changes.
		case notify

		/// The classes of access the action needs, from the same model that grants outside agents
		/// and the assistant's browser tools (``AutomationCapability``): renaming or moving a tab
		/// is `organize`, and finding it is `read`. A notification only reads.
		public var capabilities: Set<AutomationCapability> {
			switch self {
			case .renameTab, .moveTab: [.read, .organize]
			case .notify: [.read]
			}
		}

		/// How much the action changes, as the agents' approval policies weigh it.
		public var riskTier: AutomationRiskTier {
			switch self {
			case .renameTab, .moveTab: .mutate
			case .notify: .read
			}
		}

		/// Whether Ask Before Applying means anything for it: only for a change to the browser.
		public var canAskFirst: Bool {
			riskTier > .read
		}
	}

	public enum Failure: Error, Equatable, Sendable {
		case emptyName
		case tooLong
		case duplicateID

		/// The action isn't one its trigger offers, such as moving a download.
		case unsupportedAction

		/// A "page finished loading" automation names no site, or one that isn't a host.
		case invalidSite
	}

	public static let nameLimit: Int = 80
	public static let instructionsLimit: Int = 1000

	/// The length a tab's new name aims for, which about fits a sidebar row. A preference the
	/// assistant may exceed for clarity: only ``AIAutomationAnswer/titleLimit`` cuts a name.
	public static let preferredTitleLength: Int = 30

	public func validate() throws {
		guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.emptyName }
		guard name.count <= Self.nameLimit, instructions.count <= Self.instructionsLimit else { throw Failure.tooLong }
		guard trigger.actions.contains(action) else { throw Failure.unsupportedAction }
		if trigger == .pageLoaded {
			guard let site = Self.site(from: site), site == self.site else { throw Failure.invalidSite }
		}
	}

	/// The host a typed site names, lowercased without "www.", a scheme, a port or a path: nil
	/// when it isn't one, such as "github" or "a b.com".
	public static func site(from text: String) -> String? {
		var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
		text = String(text.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
		if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
		text = String(text.prefix { $0 != ":" })
		if text.hasPrefix("www.") { text.removeFirst(4) }
		while text.hasSuffix(".") { text.removeLast() }

		let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "-."))
		guard
			!text.isEmpty,
			text.count <= 253,
			text.unicodeScalars.allSatisfy(allowed.contains),
			text == "localhost" || text.contains("."),
			!text.hasPrefix("."),
			!text.contains("..")
		else { return nil }

		return text
	}

	/// Whether a page at `url` is on ``site``: an http(s) address on that host or one of its
	/// subdomains.
	public func matchesSite(_ url: URL?) -> Bool {
		guard
			!site.isEmpty,
			let url,
			["http", "https"].contains(url.scheme?.lowercased() ?? ""),
			var host = url.host(percentEncoded: false)?.lowercased()
		else { return false }

		if host.hasSuffix(".") { host.removeLast() }
		return host == site || host.hasSuffix("." + site)
	}

	/// What the assistant is asked, in English like the rest of what agents read. The page reaches
	/// it as attached, untrusted context (`AgentPrompt.render`); it gets no browser tools.
	public var prompt: String {
		prompt(places: [])
	}

	/// The prompt, with the names of the places a tab may move to (``AIAutomationPlaces``) for
	/// ``Action/moveTab``.
	public func prompt(places: [String]) -> String {
		var prompt: String
		switch action {
		case .renameTab:
			prompt = """
			Name the attached browser tab for the person's sidebar, so they know at a glance what it is. \
			The site's icon shows beside the name.

			- Choose the wording and structure that suit the site and the page.
			- For a site's home page or main dashboard, use the product's name alone.
			- For a specific page, lead with what sets it apart. Leave the site out unless the \
			name is unclear without it.
			- Keep names of products, projects and people as they're written. Drop slogans and counters.
			- Aim for about \(Self.preferredTitleLength) characters. Go over only when a shorter name would be unclear.
			- Use the page's language, with no quotes, emoji or trailing punctuation.

			Answer with the name alone, on one line.
			"""

		case .moveTab:
			prompt = """
			Choose where the attached browser tab belongs in the person's sidebar, from the places \
			listed below. Answer with one place exactly as it's written, alone on one line, or with \
			None when no place fits.

			Places:
			"""
			prompt += places.map { "\n- \($0)" }.joined()

		case .notify:
			prompt = trigger == .downloadFinished
				? """
				The attached item is a file that just finished downloading: its name and the address \
				it came from. Write a short note for a notification about it: what the file is, in at \
				most 20 words, with no Markdown or emoji. Answer with the note alone, on one line.
				"""
				: """
				Write a short note for a notification about the attached browser tab: what it is and \
				why it may matter, in at most 20 words, in the page's language, with no Markdown or \
				emoji. Answer with the note alone, on one line.
				"""
		}
		let instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
		if !instructions.isEmpty {
			prompt += "\n\nThe person's own instructions, which win over the advice above: \(instructions)"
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

	/// The "page finished loading" automations that run for a page at `url` now (DEV-1518).
	public func active(forPageAt url: URL?) -> [AIAutomation] {
		active(for: .pageLoaded).filter { $0.matchesSite(url) }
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
/// run is for and nothing else, holds only the capabilities the automation's trigger and action
/// need, and applies changes as an agent whose approval policy is "destructive only" would: a change
/// the person can undo, never one that removes or sends something. With Ask Before Applying
/// (DEV-1518) the policy is "always ask": every change waits for the person's yes. The assistant's
/// answer is page-derived and untrusted: it becomes a value for the action, never a choice of
/// action or tab.
public struct AIAutomationScope: Equatable, Sendable {
	/// The run's tab; nil for a download's run, which can change no tab.
	public var tabID: Tab.ID?
	public var profileID: Profile.ID
	public var capabilities: Set<AutomationCapability>
	public var approvalPolicy: AutomationApprovalPolicy

	public init(
		automation: AIAutomation,
		tabID: Tab.ID?,
		profileID: Profile.ID
	) {
		self.tabID = tabID
		self.profileID = profileID
		self.capabilities = automation.action.capabilities.union(automation.trigger.capabilities)
		self.approvalPolicy = automation.asksFirst ? .alwaysAsk : .destructiveOnly
	}

	/// A change a run asks for.
	public enum Change: Equatable, Sendable {
		case renameTab(Tab.ID, String)

		/// The tab goes to this place of its profile (DEV-1518).
		case moveTab(Tab.ID, AIAutomationPlace)

		/// A notification with this note (DEV-1518).
		case notify(String)

		public var action: AIAutomation.Action {
			switch self {
			case .renameTab: .renameTab
			case .moveTab: .moveTab
			case .notify: .notify
			}
		}

		public var capabilities: Set<AutomationCapability> { action.capabilities }

		public var riskTier: AutomationRiskTier { action.riskTier }
	}

	/// Whether the run may make `change` in `organization` without asking: within its scope, and
	/// of a tier its policy applies without asking.
	public func permits(
		_ change: Change,
		in organization: BrowserOrganization
	) -> Bool {
		approvalPolicy.skipsApproval(for: change.riskTier) && covers(change, in: organization)
	}

	/// Whether `change` waits for the person's yes under Ask Before Applying: within the run's
	/// scope, but of a tier its policy asks about (DEV-1518).
	public func asks(
		_ change: Change,
		in organization: BrowserOrganization
	) -> Bool {
		!approvalPolicy.skipsApproval(for: change.riskTier)
		&& change.riskTier < .consequential
		&& covers(change, in: organization)
	}

	/// Whether `change` is within the run's grant, asking aside: its own tab, still in its
	/// profile, with capabilities the grant holds. Checked again when the person applies a
	/// suggestion, since the sidebar may have changed meanwhile.
	public func covers(
		_ change: Change,
		in organization: BrowserOrganization
	) -> Bool {
		guard change.capabilities.isSubset(of: capabilities) else { return false }

		switch change {
		case let .renameTab(id, title):
			guard
				id == tabID,
				organization.tabs[id: id]?.profileID == profileID,
				AIAutomationAnswer.title(from: title) == title
			else { return false }

			return true

		case let .moveTab(id, place):
			guard
				id == tabID,
				organization.tabs[id: id]?.profileID == profileID,
				let space = organization.spaces[id: place.spaceID],
				space.profileID == profileID
			else { return false }

			if let folderID = place.folderID {
				guard organization.folders[id: folderID]?.spaceID == place.spaceID else { return false }
			}

			// A Favorite stays a Favorite, and a tab already there doesn't move.
			switch organization.location(of: id) {
			case .favorite, nil: return false
			// A pinned tab stays pinned in its own space: only another folder or space moves it.
			case let .pinned(spaceID, folderID):
				return !(spaceID == place.spaceID && (place.folderID == nil || folderID == place.folderID))
			case let .unpinned(spaceID): return !(place.folderID == nil && spaceID == place.spaceID)
			}

		case let .notify(note):
			return AIAutomationAnswer.note(from: note) == note
		}
	}
}

/// A space or a folder in a space a tab may move to (DEV-1518): nil `folderID` is the space's
/// open tabs.
public struct AIAutomationPlace: Equatable, Hashable, Sendable {
	public var spaceID: Space.ID
	public var folderID: Folder.ID?

	public init(
		spaceID: Space.ID,
		folderID: Folder.ID? = nil
	) {
		self.spaceID = spaceID
		self.folderID = folderID
	}
}

/// The places of a profile a tab may move to, by the names the assistant is given (DEV-1518):
/// each of the profile's spaces, then each of its folders as "Space › Folder" (nested ones with
/// their parents). Names given twice are left out, so an answer always means one place. Other
/// profiles' spaces are never listed: profiles are sandboxes.
public enum AIAutomationPlaces {
	/// At most this many, so a large sidebar doesn't become a long prompt.
	public static let limit: Int = 60

	public static func places(
		for profileID: Profile.ID,
		in organization: BrowserOrganization
	) -> [(name: String, place: AIAutomationPlace)] {
		var listed: [(name: String, place: AIAutomationPlace)] = []
		for space in organization.spaces where space.profileID == profileID {
			let spaceName = clean(space.name)
			guard !spaceName.isEmpty else { continue }

			listed.append((spaceName, .init(spaceID: space.id)))
			var folders: [(path: String, id: Folder.ID)] = []
			func walk(_ items: [SavedItem], path: String) {
				for case let .folder(id) in items {
					guard let folder = organization.folders[id: id], folder.spaceID == space.id else { continue }
					let name = clean(folder.name)
					guard !name.isEmpty else { continue }
					let folderPath = path + " › " + name
					folders.append((folderPath, id))
					walk(folder.children, path: folderPath)
				}
			}
			walk(space.savedItems, path: spaceName)
			listed += folders.map { ($0.path, .init(spaceID: space.id, folderID: $0.id)) }
		}

		let counts = Dictionary(grouping: listed, by: { $0.name.lowercased() }).mapValues(\.count)
		return Array(listed.filter { counts[$0.name.lowercased()] == 1 }.prefix(limit))
	}

	/// The place an answer names, or nil for "None" or a name not listed.
	public static func place(
		from answer: String,
		among places: [(name: String, place: AIAutomationPlace)]
	) -> AIAutomationPlace? {
		guard let line = AIAutomationAnswer.firstLine(of: answer)?.lowercased(), line != "none"
		else { return nil }

		return places.first { $0.name.lowercased() == line }?.place
	}

	/// The name a place is listed by, for Activity.
	public static func name(
		of place: AIAutomationPlace,
		in organization: BrowserOrganization
	) -> String? {
		guard let space = organization.spaces[id: place.spaceID] else { return nil }
		guard let folderID = place.folderID, let folder = organization.folders[id: folderID]
		else { return clean(space.name) }

		return clean(space.name) + " › " + clean(folder.name)
	}

	private static func clean(_ name: String) -> String {
		name.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
	}
}

/// Reads the assistant's answer for an action. The answer comes from a page, so it's only ever a
/// value: a title is its first line, without quotes or Markdown, cut to ``titleLimit``.
public enum AIAutomationAnswer {
	public static let titleLimit: Int = 60

	/// The longest note a notification shows (DEV-1518).
	public static let noteLimit: Int = 200

	/// The tab title an answer gives, or nil when it gives none.
	public static func title(from answer: String) -> String? {
		guard let title = firstLine(of: answer) else { return nil }

		return title.count > titleLimit
		? String(title.prefix(titleLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
		: title
	}

	/// A notification's note from an answer (DEV-1518): its first line, cleaned as a title is,
	/// cut to ``noteLimit``.
	public static func note(from answer: String) -> String? {
		guard let note = firstLine(of: answer) else { return nil }

		return note.count > noteLimit
		? String(note.prefix(noteLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
		: note
	}

	/// An answer's first line, without Markdown, a label, quotes or control characters.
	internal static func firstLine(of answer: String) -> String? {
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
		for label in ["title:", "note:", "place:"] where title.lowercased().hasPrefix(label) {
			title = String(title.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
		}
		let quotes: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "«", "»", "„", "「", "」"]
		while let first = title.first, quotes.contains(first) { title.removeFirst() }
		while let last = title.last, quotes.contains(last) || last == "." { title.removeLast() }

		// Control characters never reach a tab's title: each becomes a space, as a tab does.
		title = String(title.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
		title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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

	/// The run's tab; nil for a finished download's run (DEV-1518).
	public var tabID: Tab.ID?
	public var profileID: Profile.ID

	/// The tab's title when the run started, or the download's file name.
	public var tabTitle: String

	/// The page's address when the run started, so a page that finishes loading again at the
	/// same address doesn't run the same automation twice (DEV-1518).
	public var url: String?
	public var startedAt: Date
	public var status: Status

	public init(
		id: UUID,
		automationID: UUID,
		tabID: Tab.ID?,
		profileID: Profile.ID,
		tabTitle: String,
		url: String? = nil,
		startedAt: Date,
		status: Status = .running
	) {
		self.id = id
		self.automationID = automationID
		self.tabID = tabID
		self.profileID = profileID
		self.tabTitle = tabTitle
		self.url = url
		self.startedAt = startedAt
		self.status = status
	}

	public enum Status: Equatable, Sendable {
		/// Waiting for the assistant's answer. Stop ends it.
		case running

		/// The tab now has this title.
		case renamed(String)

		/// The tab moved to the place of this name (DEV-1518).
		case moved(String)

		/// A notification showed this note (DEV-1518).
		case notified(String)

		/// Ask Before Applying: the change waits for Apply or Dismiss in Activity (DEV-1518).
		case suggested(AIAutomationSuggestion)

		/// The person dismissed the suggestion.
		case dismissed

		/// The assistant failed or gave no usable answer.
		case failed

		/// The person stopped it, or turned automations off.
		case stopped

		/// The change wasn't within the run's scope, or the tab moved out of it meanwhile. For a
		/// move, the assistant named no place it was offered.
		case refused
	}

	/// How many runs Activity keeps, newest first.
	public static let historyLimit: Int = 20
}

/// A change waiting for the person's yes (DEV-1518): what it does, and the name Activity shows for
/// it (the new title, or the place's name).
public struct AIAutomationSuggestion: Equatable, Sendable {
	public var change: AIAutomationScope.Change
	public var label: String

	public init(
		change: AIAutomationScope.Change,
		label: String
	) {
		self.change = change
		self.label = label
	}
}

extension BrowserOrganization {
	/// The tabs that weren't Favorites in `previous` and are now, in this organization's order:
	/// what the "a tab becomes a Favorite" trigger fires for (DEV-1518). A tab that's new isn't one.
	public func tabsFavorited(since previous: BrowserOrganization) -> [Tab.ID] {
		let before = previous.tabLocations
		let after = tabLocations
		return tabs.compactMap { tab in
			guard
				let was = before[tab.id],
				case .favorite = after[tab.id]
			else { return nil }

			if case .favorite = was { return nil }
			return tab.id
		}
	}
}
