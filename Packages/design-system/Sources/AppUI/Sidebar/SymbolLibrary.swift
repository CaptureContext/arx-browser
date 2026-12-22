import AppKit
import Foundation

/// Every SF Symbol this Mac can draw, for the icon picker's Icon tab, with the words a search can
/// find each one by.
///
/// macOS keeps the names, their order and their search words in CoreGlyphs, the bundle SF Symbols
/// are drawn from, so the list always matches the symbols this macOS has. The bundle isn't
/// documented: when its files are missing or read differently, ``load(from:)`` gives nil and the
/// picker offers ``SpaceIconCatalog/symbols`` alone.
///
/// Left out: symbols Apple restricts to its own products and features
/// (`symbol_restrictions.strings`), and the variants drawn for one script, such as `.ar`, `.hi`
/// or `.rtl`, which macOS picks by itself from the base name.
public struct SymbolLibrary: Sendable, Equatable {
	public struct Entry: Sendable, Hashable {
		public let name: String

		/// The name's words and Apple's search words, lowercased, for matching.
		internal let searchText: String

		public init(
			name: String,
			keywords: [String] = []
		) {
			self.name = name
			self.searchText = ([SpaceIconCatalog.title(ofSymbol: name)] + keywords)
				.joined(separator: " ")
				.lowercased()
		}
	}

	public let entries: [Entry]

	/// Old names macOS still draws and the names they became, such as `doc.fill` and
	/// `document.fill` (`name_aliases.strings`).
	public let aliases: [String: String]

	public init(
		entries: [Entry],
		aliases: [String: String] = [:]
	) {
		self.entries = entries
		self.aliases = aliases
	}

	/// Where macOS keeps SF Symbols' names.
	public static let systemDirectory: URL = .init(
		fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources",
		isDirectory: true
	)

	/// Reads the names in `directory`, in Apple's order; nil when its order file is missing or
	/// isn't a list of names. Missing search words or restrictions only mean fewer of them.
	public static func load(from directory: URL = systemDirectory) -> SymbolLibrary? {
		guard
			let data = try? Data(contentsOf: directory.appendingPathComponent("symbol_order.plist")),
			let order = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String],
			!order.isEmpty
		else { return nil }

		let keywords = (try? Data(contentsOf: directory.appendingPathComponent("symbol_search.plist")))
			.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: [String]] }
			?? [:]
		let restricted = NSDictionary(contentsOf: directory.appendingPathComponent("symbol_restrictions.strings"))
			.flatMap { $0 as? [String: String] }
			?? [:]
		let aliases = NSDictionary(contentsOf: directory.appendingPathComponent("name_aliases.strings"))
			.flatMap { $0 as? [String: String] }
			?? [:]

		let names = Set(order)
		var seen: Set<String> = []
		let entries = order.compactMap { name -> Entry? in
			guard
				restricted[name] == nil,
				!isScriptVariant(name, among: names),
				seen.insert(name).inserted
			else { return nil }
			return Entry(name: name, keywords: keywords[name] ?? [])
		}
		return entries.isEmpty ? nil : SymbolLibrary(entries: entries, aliases: aliases)
	}

	/// Whether `name` is a base symbol drawn for one script, such as `character.ar` beside
	/// `character`: its last part is `rtl`, or a language code and the rest is a symbol too.
	internal static func isScriptVariant(
		_ name: String,
		among names: Set<String>
	) -> Bool {
		guard let dot = name.lastIndex(of: ".") else { return false }
		let last = String(name[name.index(after: dot)...])
		if last == "rtl" { return true }
		guard languageCodes.contains(last) else { return false }
		return names.contains(String(name[..<dot]))
	}

	/// Two-letter ISO 639 codes, and the three-letter ones SF Symbols uses (Manipuri, Santali).
	private static let languageCodes: Set<String> = Set(
		Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }
	).union(["mni", "sat"])
}

extension SymbolLibrary {
	/// The library, read once off the main thread the first time a picker asks.
	public static func shared() async -> SymbolLibrary? {
		await SymbolLibraryLoader.shared.library()
	}
}

private actor SymbolLibraryLoader {
	static let shared = SymbolLibraryLoader()

	private var task: Task<SymbolLibrary?, Never>?

	func library() async -> SymbolLibrary? {
		if let task { return await task.value }
		let task = Task.detached(priority: .userInitiated) { SymbolLibrary.load() }
		self.task = task
		return await task.value
	}
}

/// Whether this Mac draws a symbol by name. Icons sync, so a space or tab can name a symbol
/// another Mac has and this one doesn't; those draw a fallback and keep their stored name.
public enum SymbolAvailability {
	// NSCache is safe to use from any thread.
	nonisolated(unsafe) private static let cache = NSCache<NSString, NSNumber>()

	public static func canDraw(_ name: String) -> Bool {
		if let known = cache.object(forKey: name as NSString) { return known.boolValue }
		let drawable = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
		cache.setObject(NSNumber(value: drawable), forKey: name as NSString)
		return drawable
	}

	/// `name` when this Mac draws it, otherwise `fallback`.
	public static func drawable(
		_ name: String,
		fallback: String
	) -> String {
		canDraw(name) ? name : fallback
	}
}
