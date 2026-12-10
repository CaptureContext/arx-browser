import CustomDump
@testable import SettingsFeature
import Testing

/// DEV-871: with no working AI commands, a release build neither lists, searches nor opens
/// Assistant › AI Commands, rather than show an empty page.
@MainActor
@Suite(.dependencies)
internal struct SettingsAICommandsTests {
	/// The pages every build lists: the lists' own (DEV-1114), Acknowledgments, then MCP's
	/// clients and a client's own page (DEV-1435).
	private static let lists: [SettingsPage] = [
		.searchShortcuts,
		.signInSources,
		.profileSignIn,
		.proxyLinks,
		.routing,
		.appLinks,
		.keptLoadedSites,
		.webKitSites,
		.featureFlags,
		.acknowledgments,
		.agentClients,
		.agentClient,
		.iCloudData,
	]

	@Test
	internal func releaseLeavesOutAICommandsWhileNoneWorks() async throws {
		let pages = SettingsPage.available(
			showingPendingOptions: false,
			hasAICommands: false
		)
		expectNoDifference(pages, [.profile] + Self.lists)

		let index = SettingsView.assistantSearchIndex(listing: pages)
		#expect(!index.contains { $0.destination == .page(.aiCommands) })
		#expect(!index.contains { $0.destination == .page(.assistantFeatures) })
		#expect(index.contains { $0.destination == .row(.assistant, .assistantProviders) })
	}

	@Test
	internal func releaseListsAICommandsOnceOneWorks() async throws {
		let pages = SettingsPage.available(
			showingPendingOptions: false,
			hasAICommands: true
		)
		expectNoDifference(pages, [.aiCommands, .profile] + Self.lists)

		let index = SettingsView.assistantSearchIndex(listing: pages)
		#expect(index.contains { $0.destination == .page(.aiCommands) })
	}

	@Test
	internal func debugListsEveryPageWithItsUnfinishedOptions() async throws {
		let pages = SettingsPage.available(
			showingPendingOptions: true,
			hasAICommands: false
		)
		expectNoDifference(pages, SettingsPage.allCases)
	}
}
