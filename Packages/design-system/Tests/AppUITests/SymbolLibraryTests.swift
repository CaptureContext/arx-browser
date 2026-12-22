@testable import AppUI
import BrowserCore
import CustomDump
import Foundation
import Testing

/// Every SF Symbol in the icon picker: what macOS's own list gives, what's left out, the order,
/// search, the fallback for a synced symbol this Mac lacks, and that reading and searching
/// thousands of symbols stays fast.
@Suite
internal struct SymbolLibraryTests {
	private static func fixture(
		order: [String]?,
		search: [String: [String]] = [:],
		restricted: [String: String] = [:]
	) throws -> URL {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("SymbolLibraryTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		if let order {
			try PropertyListSerialization.data(fromPropertyList: order, format: .binary, options: 0)
				.write(to: directory.appendingPathComponent("symbol_order.plist"))
		}
		try PropertyListSerialization.data(fromPropertyList: search, format: .binary, options: 0)
			.write(to: directory.appendingPathComponent("symbol_search.plist"))
		try (restricted as NSDictionary).write(to: directory.appendingPathComponent("symbol_restrictions.strings"))
		return directory
	}

	@Test
	internal func itKeepsApplesOrderAndLeavesOutRestrictedSymbolsAndScriptVariants() throws {
		let directory = try Self.fixture(
			order: ["star", "character", "character.ar", "character.hi", "arrow.turn.up.left.rtl", "airplay.video", "bolt.car", "bolt", "character.mni"],
			search: ["star": ["favorite"]],
			restricted: ["airplay.video": "Apple’s AirPlay only."]
		)
		let library = try #require(SymbolLibrary.load(from: directory))
		expectNames(library, ["star", "character", "bolt.car", "bolt"])
		#expect(library.entries.first?.searchText.contains("favorite") == true)
	}

	@Test
	internal func aLanguageCodeIsAVariantOnlyBesideItsBaseSymbol() {
		let names: Set<String> = ["character", "bolt"]
		#expect(SymbolLibrary.isScriptVariant("character.ja", among: names))
		#expect(SymbolLibrary.isScriptVariant("text.rtl", among: names))
		// "car" and "up" aren't two-letter language codes, and "nosuch" has no base.
		#expect(!SymbolLibrary.isScriptVariant("bolt.car", among: names))
		#expect(!SymbolLibrary.isScriptVariant("arrow.up", among: names))
		#expect(!SymbolLibrary.isScriptVariant("nosuch.ar", among: names))
	}

	@Test
	internal func aMissingOrUnreadableOrderMeansTheCatalogAlone() throws {
		#expect(SymbolLibrary.load(from: try Self.fixture(order: nil)) == nil)
		#expect(SymbolLibrary.load(from: try Self.fixture(order: [])) == nil)

		let unreadable = try Self.fixture(order: nil)
		try Data("not a plist".utf8).write(to: unreadable.appendingPathComponent("symbol_order.plist"))
		#expect(SymbolLibrary.load(from: unreadable) == nil)

		expectNoDifference(SpaceIconCatalog.entries(library: nil).map(\.name), SpaceIconCatalog.symbols)
	}

	@Test
	internal func theCatalogsOwnSymbolsComeFirstThenTheRestWithoutRepeats() throws {
		let library = SymbolLibrary(
			entries: [
				.init(name: "zzz.custom", keywords: ["sleep"]),
				.init(name: "star.fill", keywords: ["favorite"]),
				.init(name: "document.fill"),
			],
			aliases: ["doc.fill": "document.fill"]
		)
		let names = SpaceIconCatalog.entries(library: library).map(\.name)
		expectNoDifference(Array(names.prefix(SpaceIconCatalog.symbols.count)), SpaceIconCatalog.symbols)
		expectNoDifference(Array(names.dropFirst(SpaceIconCatalog.symbols.count)), ["zzz.custom"])

		let entries = SpaceIconCatalog.entries(library: library)
		// Apple's search words reach the catalog's symbols too, and synonyms still work.
		#expect(SpaceIconCatalog.symbols(matching: "favorite", in: entries, keeping: nil) == ["star.fill"])
		#expect(SpaceIconCatalog.symbols(matching: "sleep", in: entries, keeping: nil) == ["zzz.custom"])
		#expect(SpaceIconCatalog.symbols(matching: "home", in: entries, keeping: nil).contains("house.fill"))
	}

	@Test
	internal func aSymbolThisMacLacksDrawsAFallbackAndKeepsItsName() {
		#expect(SymbolAvailability.canDraw("star.fill"))
		#expect(!SymbolAvailability.canDraw("arx.symbol.from.a.newer.mac"))
		#expect(SymbolAvailability.drawable("arx.symbol.from.a.newer.mac", fallback: "square.stack") == "square.stack")

		let icon = SpaceIcon(symbol: "arx.symbol.from.a.newer.mac")
		#expect(icon.rawValue == "arx.symbol.from.a.newer.mac")
		let command = AICommand(id: UUID(), name: "Test", prompt: "Test {page}", symbol: "arx.symbol.from.a.newer.mac")
		#expect(command.displaySymbol == AICommand.defaultSymbol)
		#expect(command.symbol == "arx.symbol.from.a.newer.mac")
	}

	/// The real list on this Mac, read where the picker reads it.
	@Test(.enabled(if: FileManager.default.fileExists(atPath: SymbolLibrary.systemDirectory.path)))
	internal func thisMacsSymbolsLoadQuicklyAndSearchStaysInstant() async throws {
		let clock = ContinuousClock()
		var library: SymbolLibrary?
		let loading = clock.measure { library = SymbolLibrary.load() }
		let symbols = try #require(library)
		let entries = SpaceIconCatalog.entries(library: symbols)

		#expect(symbols.entries.count > 3000)
		#expect(!symbols.entries.contains { $0.name.hasSuffix(".ar") || $0.name.hasSuffix(".hi") || $0.name.hasSuffix(".rtl") })
		#expect(!symbols.entries.contains { $0.name == "airplay.video" })
		// The default AI command symbol is an old name macOS still draws, and lists by its new one.
		#expect(symbols.aliases[AICommand.defaultSymbol] == "wand.and.sparkles")
		#expect(SymbolAvailability.canDraw(AICommand.defaultSymbol))
		#expect(!entries.contains { $0.name == "document.fill" })
		#expect(Set(entries.map(\.name)).count == entries.count)

		// Typing one letter at a time, the slowest query a person types.
		var slowest: Duration = .zero
		for query in ["s", "st", "sta", "star", "star f", "arrow", "a", "zzzz", ""] {
			let elapsed = clock.measure { _ = SpaceIconCatalog.symbols(matching: query, in: entries, keeping: "text.quote") }
			slowest = max(slowest, elapsed)
		}
		print("SymbolLibrary: \(symbols.entries.count) symbols, \(entries.count) listed; loaded in \(loading), slowest search \(slowest)")
		#expect(loading < .seconds(1))
		#expect(slowest < .milliseconds(30))

		// The shared library is read once, off the main thread.
		let shared = await SymbolLibrary.shared()
		#expect(shared == symbols)
	}

	private func expectNames(
		_ library: SymbolLibrary,
		_ names: [String],
		sourceLocation: SourceLocation = #_sourceLocation
	) {
		#expect(library.entries.map(\.name) == names, sourceLocation: sourceLocation)
	}
}
