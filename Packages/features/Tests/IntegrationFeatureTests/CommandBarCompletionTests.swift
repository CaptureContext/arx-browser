import AppUI
import BrowserCore
import CommandBarFeature
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture

/// DEV-1343: → at the end of the text fills the field with the highlighted result, and the results
/// follow the new text as if it had been typed.
@Suite(.dependencies)
@MainActor
internal struct CommandBarCompletionTests {
	@Test
	internal func eachKindOfResultFillsWithItsTextAddressOrName() {
		let tabID = BrowserCore.Tab.ID(rawValue: UUID(1))
		let tab = entry(
			"tab",
			title: "Arx",
			intent: .selectTab(tabID),
			siteIcon: .init(profileID: UUID(2), pageURL: URL(string: "https://arx.example/tab")!)
		)
		expectNoDifference(tab.completion, "https://arx.example/tab")

		let page = entry("page", title: "Docs", intent: .open(URL(string: "https://arx.example/docs")!))
		expectNoDifference(page.completion, "https://arx.example/docs")

		let history = entry("history", title: "Old", intent: .openHistory(.init(
			id: UUID(3),
			profileID: .init(rawValue: UUID(4)),
			spaceID: .init(rawValue: UUID(5)),
			url: URL(string: "https://arx.example/old")!
		)))
		expectNoDifference(history.completion, "https://arx.example/old")

		let suggestion = entry(
			"suggestion-arx robotics",
			title: "arx robotics",
			intent: .open(URL(string: "https://search.example/?q=arx+robotics")!),
			isSearch: true
		)
		expectNoDifference(suggestion.completion, "arx robotics")

		let command = entry("command-reload", title: "Reload Page", intent: .command(.reload))
		expectNoDifference(command.completion, "Reload Page")

		let setting = entry("setting", title: "Search Engine", intent: .openSettings("search"))
		expectNoDifference(setting.completion, "Search Engine")
	}

	/// The search for what's typed is the text already: → leaves it, and the caret moves.
	@Test
	internal func theSearchForWhatsTypedFillsNothing() {
		let search = entry(
			"search-typed",
			title: "arx",
			intent: .open(URL(string: "https://search.example/?q=arx")!),
			isSearch: true
		)
		#expect(search.completion == nil)
	}

	@Test
	internal func arrowFillsTheFieldAndTheResultsFollow() async throws {
		let page = entry("page", title: "Docs", intent: .open(URL(string: "https://arx.example/docs")!))
		var state = CommandBarFeature.State(mode: .newTab, candidates: [page])
		state.isPresented = true
		state.query = "arx"
		state.selectedID = "page"
		let store = TestStore(initialState: state) { CommandBarFeature() }
		store.exhaustivity = .off(showSkippedAssertions: false)

		expectNoDifference(store.state.highlightedCompletion, "https://arx.example/docs")
		await store.send(.ui(.completionAccepted))
		await store.receive(\.ui.queryChanged, "https://arx.example/docs")
		expectNoDifference(store.state.query, "https://arx.example/docs")

		// Already filled: nothing more to put in, so → moves the caret.
		#expect(store.state.highlightedCompletion == nil)
	}

	@Test
	internal func withNothingHighlightedArrowFillsNothing() async throws {
		var state = CommandBarFeature.State(mode: .newTab, candidates: [])
		state.isPresented = true
		state.query = "arx"
		state.selectedID = nil
		let store = TestStore(initialState: state) { CommandBarFeature() }

		#expect(store.state.highlightedCompletion == nil)
		await store.send(.ui(.completionAccepted))
	}

	private func entry(
		_ id: String,
		title: String,
		intent: CommandBarFeature.Intent,
		siteIcon: SidebarItem.SiteIcon? = nil,
		isSearch: Bool = false
	) -> CommandBarFeature.Entry {
		.init(
			presentation: .init(
				id: id,
				title: title,
				subtitle: "",
				actionTitle: "",
				symbol: "globe",
				siteIcon: siteIcon
			),
			intent: intent,
			isSearch: isSearch
		)
	}
}
