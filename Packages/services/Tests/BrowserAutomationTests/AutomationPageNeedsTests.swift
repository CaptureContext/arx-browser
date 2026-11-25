import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _MCP

@testable import BrowserMCPServer

/// DEV-1377: an inspection answer says what the page asks of the person, only when it asks
/// something, and the needs survive the app's IPC.
@Suite
internal struct AutomationPageNeedsTests {
	@Test
	internal func theAnswerListsNeedsOnlyWhenThePageHasSome() throws {
		var result = AutomationInspectionTests.result()
		result.needs = [.password, .captcha]
		let structured = try #require(try BrowserMCPServer.toolResult(.inspection(result)).structuredContent)
		guard case let .object(envelope) = structured, case let .object(fields) = envelope["result"] else {
			Issue.record("An inspection answer is an object with a result")
			return
		}
		expectNoDifference(fields["needs"], .array([.string("password"), .string("captcha")]))

		for needs: [AutomationPageNeed]? in [nil, []] {
			result.needs = needs
			let plain = try #require(try BrowserMCPServer.toolResult(.inspection(result)).structuredContent)
			guard case let .object(envelope) = plain, case let .object(fields) = envelope["result"] else {
				Issue.record("An inspection answer is an object with a result")
				return
			}
			#expect(fields["needs"] == nil)
		}
	}

	@Test
	internal func needsSurviveTheAppsIPC() throws {
		var result = AutomationInspectionTests.result()
		result.needs = [.oneTimeCode]
		let decoded = try JSONDecoder().decode(AutomationInspectionResult.self, from: JSONEncoder().encode(result))
		expectNoDifference(decoded, result)

		// An answer from an app without needs decodes with none.
		result.needs = nil
		let older = try JSONDecoder().decode(AutomationInspectionResult.self, from: JSONEncoder().encode(result))
		expectNoDifference(older.needs, nil)
	}

	@Test
	internal func theScriptsAnswerParsesKnownNeedsInOrder() {
		expectNoDifference(AutomationPageNeeds.parse(#"["captcha","password","later"]"#), [.password, .captcha])
		expectNoDifference(AutomationPageNeeds.parse("[]"), [])
		expectNoDifference(AutomationPageNeeds.parse(#"{"password":true}"#), nil)
	}
}
