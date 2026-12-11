import BrowserCore
import CustomDump
import Foundation
import Testing

/// DEV-1515: a loopback page gets Developer Tools, Inspect Element and the JavaScript Console
/// with developer mode off, while Settings › Developer allows it. No other page does.
internal struct LocalDeveloperToolsTests {
	private static let commands: [BrowserCommand] = [.developerTools, .inspectElement, .javaScriptConsole]

	private func context(
		developerMode: Bool,
		localTools: Bool,
		loopback: Bool,
		host: BrowserCommandContext.Host = .main
	) -> BrowserCommandContext {
		.init(
			host: host,
			hasTab: true,
			developerModeEnabled: developerMode,
			localDeveloperToolsEnabled: localTools,
			showsLoopbackPage: loopback
		)
	}

	@Test(arguments: [BrowserCommandContext.Host.main, .little, .peek])
	internal func aLoopbackPageGetsTheDeveloperCommandsWithDeveloperModeOff(
		_ host: BrowserCommandContext.Host
	) {
		let local = context(developerMode: false, localTools: true, loopback: true, host: host)
		#expect(local.developerToolsAvailable)
		for command in Self.commands {
			#expect(command.isEnabled(in: local), "\(command) on a loopback page")
		}
	}

	@Test
	internal func aPublicPageDoesnt() {
		let page = context(developerMode: false, localTools: true, loopback: false)
		#expect(!page.developerToolsAvailable)
		for command in Self.commands {
			#expect(!command.isEnabled(in: page), "\(command) on a public page")
		}
	}

	@Test
	internal func theSwitchOffTakesThemFromLoopbackPages() {
		let local = context(developerMode: false, localTools: false, loopback: true)
		#expect(!local.developerToolsAvailable)
		for command in Self.commands {
			#expect(!command.isEnabled(in: local), "\(command) with the switch off")
		}
	}

	/// Developer mode gives every page the commands, whatever the switch says.
	@Test(arguments: [false, true], [false, true])
	internal func developerModeGivesEveryPageThem(localTools: Bool, loopback: Bool) {
		let any = context(developerMode: true, localTools: localTools, loopback: loopback)
		for command in Self.commands {
			#expect(command.isEnabled(in: any))
		}
	}

	/// Still nothing without a page, or while the window is busy.
	@Test
	internal func aLoopbackContextStillNeedsATab() {
		var local = context(developerMode: false, localTools: true, loopback: true)
		local.hasTab = false
		#expect(!BrowserCommand.developerTools.isEnabled(in: local))
		local.hasTab = true
		local.isBusy = true
		#expect(!BrowserCommand.developerTools.isEnabled(in: local))
	}

	/// On by default, and kept on for preferences saved before the switch existed.
	@Test
	internal func theSwitchIsOnByDefault() throws {
		#expect(BrowserPreferences().localDeveloperToolsEnabled)
		#expect(!BrowserPreferences().developerModeEnabled)
		var off = BrowserPreferences()
		off.localDeveloperToolsEnabled = false
		var older = try #require(
			JSONSerialization.jsonObject(with: JSONEncoder().encode(off)) as? [String: Any]
		)
		older["localDeveloperToolsEnabled"] = nil
		let saved = try JSONDecoder().decode(
			BrowserPreferences.self,
			from: JSONSerialization.data(withJSONObject: older)
		)
		#expect(saved.localDeveloperToolsEnabled)

		let reread = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(off))
		expectNoDifference(reread.localDeveloperToolsEnabled, false)
	}
}
