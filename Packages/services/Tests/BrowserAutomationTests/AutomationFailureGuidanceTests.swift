import BrowserAutomationClient
import BrowserCore
@testable import BrowserMCPServer
import CustomDump
import Foundation
import MCP
import Testing

/// Every failure says what happened and the one next step (DEV-1465), naming who refused it and
/// quoting what the person was asked where the call knows.
internal struct AutomationFailureGuidanceTests {
	private static let failures: [AutomationFailure] = [
		.authenticationProtected, .disabled, .denied, .deniedByProfile, .invalidRequest, .invalidCredential,
		.staleSession, .sessionDisconnected, .tooManySessions, .staleReference, .notInteractable, .noScrollableContainer, .invalidDelta,
		.unsupportedControl, .invalidValue, .optionNotFound, .ambiguousOption, .obscured, .noFileChooser,
		.fileUnavailable, .staleTarget, .staleCursor, .appUnavailable, .disconnected, .busy, .timedOut,
		.pageNotAnswering, .cancelled, .unsupported, .notLoaded, .notReady, .engineFailed, .approvalDeclined,
		.userActionRequired, .waitingForUser, .duplicateOperation, .limitExceeded, .crossProfileTransferUnsupported,
		.routeUnresolved, .protectedSetting, .shortcutConflict, .shortcutReserved, .developerModeRequired, .paused,
		.installationUnavailable, .userTyping, .wrongTarget, .fileExists, .folderNotAllowed,
	]

	@Test
	internal func everyFailureSaysWhatHappenedAndWhatToDoNext() throws {
		for failure in Self.failures {
			let result = try Self.result(of: BrowserMCPServer.toolResult(.failure(failure)))
			expectNoDifference(result["code"], .string(failure.rawValue))
			#expect(result["says"]?.stringValue?.isEmpty == false, "\(failure) says nothing")
			#expect(result["fix"]?.stringValue?.isEmpty == false, "\(failure) has no next step")
			#expect(failure.says != failure.fix)
		}
		#expect(AutomationFailure.staleReference.fix.contains("snapshot"))
		#expect(AutomationFailure.userActionRequired.says.contains("nobody is there"))
	}

	@Test
	internal func aDeclineQuotesWhatThePersonWasAsked() throws {
		let wait = Self.asked("approve a click on “Send”")
		let result = try AutomationGateway.$userWait.withValue(wait) {
			try Self.result(of: BrowserMCPServer.toolResult(.failure(.approvalDeclined)))
		}
		#expect(result["says"]?.stringValue?.contains("approve a click on “Send”") == true)
		expectNoDifference(result["fix"], .string(AutomationFailure.approvalDeclined.fix))
	}

	@Test
	internal func aQuestionNobodyAnsweredSaysSoAndToAskBeforeTryingAgain() throws {
		let wait = Self.asked("approve a click")
		let result = try AutomationGateway.$userWait.withValue(wait) {
			try Self.result(of: BrowserMCPServer.toolResult(.failure(.timedOut)))
		}
		#expect(result["says"]?.stringValue?.contains("Nobody answered") == true)
		#expect(result["fix"]?.stringValue?.contains("Ask the user whether to try again") == true)

		// A timeout with no question is the plain one.
		let plain = try Self.result(of: BrowserMCPServer.toolResult(.failure(.timedOut)))
		expectNoDifference(plain["says"], .string(AutomationFailure.timedOut.says))
	}

	@Test
	internal func aRefusalNamesWhoRefusedIt() throws {
		let wait = AutomationGateway.UserWait()
		wait.note.denial.withLock { $0 = .init(source: .profilePreset, missing: [.interact], preset: .readOnly, profiles: ["Work"]) }
		let result = try AutomationGateway.$userWait.withValue(wait) {
			try Self.result(of: BrowserMCPServer.toolResult(.failure(.deniedByProfile)))
		}
		#expect(result["says"]?.stringValue?.contains("Read only preset of the profile “Work”") == true)
		#expect(result["fix"]?.stringValue?.contains("Allow once") == true)
	}

	@Test
	internal func aFailedReceiptSaysWhatHappenedToo() throws {
		let receipt = AutomationClickResult(operationID: UUID(), disposition: .notDispatched, failure: .approvalDeclined)
		let result = try Self.result(of: BrowserMCPServer.toolResult(.click(receipt)))
		expectNoDifference(result["failure"], .string("approvalDeclined"))
		expectNoDifference(result["says"], .string(AutomationFailure.approvalDeclined.says))
		expectNoDifference(result["fix"], .string(AutomationFailure.approvalDeclined.fix))
	}

	@Test
	internal func aCallThatWaitedForAYesSaysItWasApproved() throws {
		let wait = Self.asked("approve a click")
		let receipt = AutomationClickResult(operationID: UUID(), disposition: .dispatched)
		let response = try AutomationGateway.$userWait.withValue(wait) {
			try BrowserMCPServer.toolResult(.click(receipt))
		}
		guard case let .object(fields)? = response.structuredContent else {
			Issue.record("No structured content")
			return
		}
		expectNoDifference(fields["approved"], .bool(true))
		expectNoDifference(fields["asked"], .string("approve a click"))

		// A call that asked nobody says nothing about approval.
		let unasked = try BrowserMCPServer.toolResult(.click(receipt))
		guard case let .object(plain)? = unasked.structuredContent else { return }
		#expect(plain["approved"] == nil)
	}

	// MARK: - Helpers

	private static func asked(_ question: String) -> AutomationGateway.UserWait {
		let wait = AutomationGateway.UserWait()
		wait.note.asked.withLock { $0 = .init(kind: .approval, question: question) }
		return wait
	}

	private static func result(of response: CallTool.Result) throws -> [String: Value] {
		guard
			case let .object(fields)? = response.structuredContent,
			case let .object(result)? = fields["result"]
		else { throw AutomationFailure.invalidRequest }
		return result
	}
}
