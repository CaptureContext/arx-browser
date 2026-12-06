import BrowserCore
import Foundation

public enum AutomationIPC {
	public static let maximumRequestBytes: Int = 65_536
	public static let maximumResponseBytes: Int = 262_144

	/// Replies that carry an image: a capture or a batch with captures.
	public static let maximumImageResponseBytes: Int = 6_291_456

	/// The largest frame either side reads or writes.
	public static let maximumFrameBytes: Int = maximumImageResponseBytes
	public static let maximumConnections: Int = 32

	/// Open sessions across all clients. A client has no limit of its own: every Claude Code or
	/// Codex session runs its own `arx mcp` helper, and a person may keep many open (DEV-1456).
	/// This bound only keeps the host's tables finite should an authenticated helper open
	/// sessions in a loop; each session holds a table entry, up to 256 cancelled request IDs and
	/// its kept replies until it ends or goes 45 seconds without a call. The work sessions send
	/// stays bounded by the pending-request limits.
	public static let maximumSessions: Int = 256
	public static let protocolVersion: Int = 1

	public struct Envelope: Codable, Sendable {
		public var version: Int
		public var clientID: UUID
		public var credential: String
		public var sessionID: UUID
		public var epoch: UUID?
		public var payload: Payload

		/// Who the helper is, sent with `hello` so Settings can tell sessions apart. Optional, so
		/// helpers and apps from before it still understand each other.
		public var helper: AutomationHelperInfo?

		public init(
			clientID: UUID,
			credential: String,
			sessionID: UUID,
			epoch: UUID? = nil,
			payload: Payload,
			helper: AutomationHelperInfo? = nil
		) {
			self.version = AutomationIPC.protocolVersion
			self.clientID = clientID
			self.credential = credential
			self.sessionID = sessionID
			self.epoch = epoch
			self.payload = payload
			self.helper = helper
		}
	}

	/// The bound a reply carrying `result` must fit in.
	public static func maximumResponseBytes(for result: AutomationResult) -> Int {
		switch result {
		case .capture, .recording, .pdf: return maximumImageResponseBytes
		default: return maximumResponseBytes
		}
	}

	public enum Payload: Codable, Sendable {
		case hello
		case ping
		case request(UUID, AutomationOperation)
		case cancel(UUID)
		case disconnect

		/// The client's current grant, polled so the helper can follow changes without reconnecting.
		case grants

		/// Resolves the focused-tab alias for a client that opted into it.
		case focusedTab

		/// The granted tabs' current revisions, polled only while the client has resource subscriptions.
		case changes

		/// Waits up to `seconds` (1...20) for a request that went on waiting for the user: its
		/// result, or `waitingForUser` again (DEV-1024).
		case wait(UUID, seconds: Int)
	}

	public enum Reply: Codable, Sendable {
		case hello(UUID)
		case result(AutomationResult)
		case failure(AutomationFailure)
		case acknowledged
		case grants(AutomationGrantSummary)
		case focusedTab(AutomationFocusedTab)
		case changes(AutomationChangeDigest)

		/// The request waits for the user in Arx and stays open; `wait` collects its result.
		case waitingForUser(AutomationUserWait)

		/// A result that reports `denied` or `deniedByProfile`, with why (DEV-1459). Sent only to
		/// a helper that said it reads it (`AutomationHelperInfo.readsDenials`); every other one
		/// gets the plain `result`.
		case denied(AutomationResult, AutomationDenial)
	}
}

/// What a request waits for the user to do in Arx, for the agent to tell its user (DEV-1024).
public struct AutomationUserWait: Codable, Equatable, Sendable {
	/// Approving or declining a change, or another answer only the user gives in Arx.
	public enum Kind: String, Codable, Sendable {
		case approval
		case extensionReview

		/// A tab handed to the person, or a question put to them (DEV-1467).
		case handoff
		case question
	}

	public var kind: Kind

	/// One short line, as Arx's own prompt names the request.
	public var question: String

	public init(
		kind: Kind,
		question: String
	) {
		self.kind = kind
		self.question = question
	}

	/// How long a request may wait for the user before Arx ends it.
	public static let limit: Duration = .seconds(15 * 60)
}

/// The `arx mcp` helper process behind a session, as the helper reports it. Shown in Settings
/// only, to tell sessions apart; nothing is authorized by it.
public struct AutomationHelperInfo: Codable, Equatable, Hashable, Sendable {
	public static let maximumPathBytes: Int = 1024
	public static let maximumNameBytes: Int = 64

	public var processID: Int32

	/// The process that started the helper: the agent app's session, as a rule.
	public var parentProcessID: Int32

	/// The parent's short process name, such as `claude`.
	public var parentName: String?

	/// The helper's working folder: the folder the agent session works in, as a rule.
	public var workingDirectory: String?

	/// Whether the helper reads `AutomationIPC.Reply.denied` (DEV-1459). Nil from a helper made
	/// before it, which then gets plain results.
	public var readsDenials: Bool?

	public init(
		processID: Int32,
		parentProcessID: Int32,
		parentName: String? = nil,
		workingDirectory: String? = nil,
		readsDenials: Bool? = nil
	) {
		self.processID = processID
		self.parentProcessID = parentProcessID
		self.parentName = parentName
		self.workingDirectory = workingDirectory
		self.readsDenials = readsDenials
	}

	/// The same, with a name or folder over its bound, or holding control characters, left out.
	public var bounded: Self {
		var info = self
		if let name = info.parentName, !Self.fits(name, bytes: Self.maximumNameBytes) { info.parentName = nil }
		if let path = info.workingDirectory, !Self.fits(path, bytes: Self.maximumPathBytes) { info.workingDirectory = nil }
		return info
	}

	private static func fits(
		_ text: String,
		bytes: Int
	) -> Bool {
		!text.isEmpty
		&& text.utf8.count <= bytes
		&& !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
	}
}

/// A session as the host saw it open.
public struct AutomationSessionInfo: Equatable, Hashable, Sendable {
	public var clientID: UUID
	public var sessionID: UUID
	public var helper: AutomationHelperInfo?

	public init(
		clientID: UUID,
		sessionID: UUID,
		helper: AutomationHelperInfo? = nil
	) {
		self.clientID = clientID
		self.sessionID = sessionID
		self.helper = helper
	}
}

public enum AutomationHostEvent: Sendable {
	case connected(clientID: UUID, sessionID: UUID, helper: AutomationHelperInfo? = nil)
	case disconnected(sessionID: UUID)
	case request(AutomationRequest)
	case inspectionReleased(AutomationRequest, AutomationInspectionResult, grantRevision: UUID)
	case clickSubmitted(UUID)
	case formSubmitted(UUID)
	case scrollSubmitted(UUID)
	case cancel(UUID)
}
