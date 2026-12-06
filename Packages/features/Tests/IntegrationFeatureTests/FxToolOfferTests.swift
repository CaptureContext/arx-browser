import AgentToolsClient
import BrowserAutomationClient
import BrowserCore
import Foundation
import OutsideAgentsFeature
import Testing
import _ComposableArchitecture

/// Settings › MCP offers fxclaude and fxcodex for several accounts of an app found on this Mac
/// (DEV-1450), and stops once they're installed. Every client is a double.
@Suite(.dependencies)
@MainActor
internal struct FxToolOfferTests {
	private static func app(
		_ agent: AgentSetup.Agent,
		isInstalled: Bool = true
	) -> AgentApp {
		.init(agent: agent, isInstalled: isInstalled, isConfigured: false, change: nil, snippet: "")
	}

	@Test
	internal func aToolIsOfferedOnlyForAnAppOnThisMac() {
		let state: OutsideAgents.State = .init(
			apps: [Self.app(.claudeDesktop), Self.app(.codex, isInstalled: false), Self.app(.cursor)],
			missingFxTools: [.fxclaude, .fxcodex]
		)
		#expect(state.offeredFxTools == [.fxclaude])
	}

	@Test
	internal func anInstalledToolIsNotOffered() {
		let state: OutsideAgents.State = .init(
			apps: [Self.app(.claude), Self.app(.codex)],
			missingFxTools: [.fxcodex]
		)
		#expect(state.offeredFxTools == [.fxcodex])
	}

	@Test
	internal func nothingIsOfferedBeforeTheCheck() {
		let state: OutsideAgents.State = .init(apps: [Self.app(.claude), Self.app(.codex)])
		#expect(state.offeredFxTools.isEmpty)
	}

	@Test
	internal func theCheckRecordsTheMissingTools() async {
		let apps: [AgentApp] = [Self.app(.claude)]
		let store = TestStore(initialState: OutsideAgents.State()) {
			OutsideAgents()
		} withDependencies: {
			$0.agentApps = .init(detect: { apps }, add: { _ in }, installedFxTools: { [.fxcodex] })
			$0.commandLineTool.status = { .init(installation: .notInstalled, isOnPath: false) }
		}
		store.exhaustivity = .off

		await store.send(.ui(.task))
		await store.receive(\.event.appsDetected)
		#expect(store.state.missingFxTools == [.fxclaude])
		#expect(store.state.offeredFxTools == [.fxclaude])
	}

	@Test
	internal func theInstallLineAndPageAreTheTools() {
		#expect(FxTool.fxclaude.installCommand == "curl -fsSL https://capturecontext.dev/tools/fxclaude/install.sh | sh")
		#expect(FxTool.fxcodex.page.absoluteString == "https://capturecontext.dev/tools/fxcodex")
		#expect(FxTool(appLinkScheme: "Claude") == .fxclaude)
		#expect(FxTool(appLinkScheme: "codex") == .fxcodex)
		#expect(FxTool(appLinkScheme: "slack") == nil)
	}
}
