import Foundation

/// Asks the person for something only they can do or decide (DEV-1467): `browser_handoff`
/// hands a tab to them for a captcha, a one-time code or a take-over, and `browser_ask` puts
/// a choice to them. Both wait in the call, as approvals do, and end in words.
///
/// The texts come from the agent and are shown to the person as the agent's words, never as
/// Arx's. Nothing the person types in the page reaches the agent; only an answer to
/// `browser_ask` does.
public struct AutomationPersonRequest: Codable, Equatable, Sendable {
	public var operationID: UUID
	public var kind: Kind

	/// The tab. A handoff always names one; a question may leave it out only for the in-app
	/// assistant, which asks in its chat.
	public var targetID: UUID?

	/// A handoff's one line, such as "Pass the captcha", or the question asked.
	public var text: String

	/// A second, longer line under it.
	public var detail: String?

	/// A question's choices, at most four. The person can always answer in their own words.
	public var options: [String]

	/// How long Arx keeps the line up for the person.
	public var seconds: Int

	/// A handoff the agent doesn't wait for: the line stays with Skip and the call returns at
	/// once. The same call again with `optional` false waits for it.
	public var isOptional: Bool

	public init(
		operationID: UUID,
		kind: Kind,
		targetID: UUID? = nil,
		text: String,
		detail: String? = nil,
		options: [String] = [],
		seconds: Int = Self.defaultSeconds,
		isOptional: Bool = false
	) {
		self.operationID = operationID
		self.kind = kind
		self.targetID = targetID
		self.text = text
		self.detail = detail
		self.options = options
		self.seconds = seconds
		self.isOptional = isOptional
	}

	public enum Kind: String, Codable, Sendable {
		case handoff
		case ask
	}

	public static let defaultSeconds: Int = 300
	public static let secondsRange: ClosedRange<Int> = 10...900
	public static let maximumReason: Int = 60
	public static let maximumQuestion: Int = 200
	public static let maximumDetail: Int = 300
	public static let maximumOptions: Int = 4
	public static let maximumOption: Int = 60

	/// The longest answer in the person's own words that reaches the agent.
	public static let maximumAnswer: Int = 500

	public func validate() throws {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let maximum = kind == .handoff ? Self.maximumReason : Self.maximumQuestion
		guard
			!text.isEmpty,
			text.count <= maximum,
			!text.contains(where: \.isNewline),
			(detail?.count ?? 0) <= Self.maximumDetail,
			Self.secondsRange.contains(seconds),
			kind == .ask || targetID != nil,
			kind == .handoff || !isOptional,
			kind == .ask || options.isEmpty,
			options.count <= Self.maximumOptions,
			Set(options).count == options.count,
			options.allSatisfy({ option in
				let trimmed = option.trimmingCharacters(in: .whitespacesAndNewlines)
				return !trimmed.isEmpty && trimmed.count <= Self.maximumOption && !trimmed.contains(where: \.isNewline)
			})
		else { throw AutomationFailure.invalidRequest }
	}
}

/// How a handoff or a question ended, with what happened and the one next step, in words for
/// the agent (DEV-1467).
public struct AutomationPersonResult: Codable, Equatable, Sendable {
	public var operationID: UUID
	public var kind: AutomationPersonRequest.Kind
	public var ending: Ending

	/// The option the person picked, from 0.
	public var choice: Int?

	/// The picked option's text, or the person's own words.
	public var answer: String?

	/// What happened.
	public var says: String

	/// What to do next.
	public var fix: String

	public init(
		operationID: UUID,
		kind: AutomationPersonRequest.Kind,
		ending: Ending,
		choice: Int? = nil,
		answer: String? = nil,
		seconds: Int? = nil
	) {
		self.operationID = operationID
		self.kind = kind
		self.ending = ending
		self.choice = choice
		self.answer = answer
		let words = ending.words(kind: kind, choice: choice, answer: answer, seconds: seconds)
		self.says = words.says
		self.fix = words.fix
	}

	public enum Ending: String, Codable, Sendable {
		/// An optional handoff's line is up with Skip; the agent goes on meanwhile.
		case shown

		/// The person pressed Done.
		case done

		/// A sign-in handed over came back to the site it started on, by itself.
		case returned

		/// The person pressed Skip.
		case skipped

		/// The person picked an option or answered in their own words.
		case answered

		/// The person took the tab for themselves.
		case tookOver

		/// The person pressed Stop on the agent.
		case stopped

		/// The tab closed first.
		case tabClosed

		/// Nobody answered in time; the line is gone.
		case timedOut

		/// An unattended run: nobody is there to answer.
		case unattended

		/// Whether the call is over for good: an optional line that's still up isn't.
		public var isFinal: Bool { self != .shown }
	}
}

extension AutomationPersonResult.Ending {
	fileprivate func words(
		kind: AutomationPersonRequest.Kind,
		choice: Int?,
		answer: String?,
		seconds: Int?
	) -> (says: String, fix: String) {
		let readAgain = "Read the tab again (browser_inventory, then browser_read or browser_inspect) before you go on: the page has likely changed."
		switch self {
		case .shown:
			return (
				"The line is up at the foot of the tab, with Skip. The person may do it while you carry on.",
				"Carry on with what doesn't need it. To wait for the person, call browser_handoff again with the same operationID and optional false."
			)

		case .done:
			return ("The person said they're done in the tab.", readAgain)

		case .returned:
			return ("The tab came back to the site it started on after the sign-in, so the handoff ended by itself.", readAgain)

		case .skipped:
			return (
				"The person pressed Skip: they won't do it now.",
				"Carry on without it, or say in your reply what you couldn't do and why. Don't hand the same thing over again unasked."
			)

		case .answered:
			if let choice, let answer {
				return ("The person picked option \(choice + 1): “\(answer)”.", "Go on with that choice.")
			}
			return (
				"The person answered in their own words: “\(answer ?? "")”.",
				"Go on as they said. If it isn't clear, ask again with browser_ask or in your reply."
			)

		case .tookOver:
			return (
				"The person took this tab for themselves. It is theirs now, and nothing more happens there for you.",
				"Don't use that tab again. Carry on without it, or open a tab of your own."
			)

		case .stopped:
			return (
				"The person pressed Stop on you in Arx.",
				"Stop now and tell the user. Arx refuses your calls until they press Resume."
			)

		case .tabClosed:
			return (
				"The tab closed before the person finished.",
				"Ask the user in your reply whether to try again in another tab."
			)

		case .timedOut:
			let wait = seconds.map { "within \($0) seconds" } ?? "in time"
			let thing = kind == .ask ? "question" : "handoff"
			return (
				"Nobody answered the \(thing) \(wait), so Arx took the line down.",
				"Tell the user in your reply what you need from them, and call again once they say they're ready."
			)

		case .unattended:
			return (
				"This is an unattended run: nobody is at Arx to answer.",
				"Carry on without it, or end the task and report that it needs a person."
			)
		}
	}
}
