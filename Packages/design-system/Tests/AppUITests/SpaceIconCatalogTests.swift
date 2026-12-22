@testable import AppUI
import BrowserCore
import Testing

/// What the shared icon picker lists: an icon chosen before the catalog changed, such as an AI
/// command's from its old short list, still shows and stays selected.
@Suite
internal struct SpaceIconCatalogTests {
	@Test
	internal func aChosenSymbolTheCatalogDoesNotListComesFirst() {
		#expect(!SpaceIconCatalog.symbols.contains("text.quote"))
		let symbols = SpaceIconCatalog.symbols(matching: "", keeping: "text.quote")
		#expect(symbols.first == "text.quote")
		#expect(symbols.count == SpaceIconCatalog.symbols.count + 1)
	}

	@Test
	internal func aChosenSymbolTheCatalogListsKeepsItsPlace() {
		#expect(SpaceIconCatalog.symbols(matching: "", keeping: "sparkles") == SpaceIconCatalog.symbols)
		#expect(SpaceIconCatalog.symbols(matching: "", keeping: nil) == SpaceIconCatalog.symbols)
	}

	@Test
	internal func aSearchFindsTheChosenSymbolOnlyWhenItMatches() {
		#expect(SpaceIconCatalog.symbols(matching: "quote", keeping: "text.quote") == ["text.quote"])
		#expect(!SpaceIconCatalog.symbols(matching: "home", keeping: "text.quote").contains("text.quote"))
	}

	@Test
	internal func theDefaultAICommandSymbolIsOneThePickerCanShow() {
		// Reset stores no symbol, and rows draw the default; choosing it explicitly stores none too.
		#expect(SpaceIconCatalog.symbols(matching: "", keeping: AICommand.defaultSymbol).contains(AICommand.defaultSymbol))
	}
}
