import Foundation

/// The elements hidden on sites in a profile (DEV-1019), by hostname: each a `site##selector`
/// line Hide Element saved, such as `example.com##.banner`, written as uBlock Origin writes its
/// cosmetic filters.
public struct BrowserHiddenElements: Equatable, Sendable {
	public var sites: [String: [String]]

	public init(sites: [String: [String]] = [:]) {
		self.sites = sites
	}

	/// `site##selector` lines grouped by their site, lowercased, in their order.
	public init(lines: [String]) {
		var sites: [String: [String]] = [:]
		for line in lines {
			guard let range = line.range(of: "##"), range.lowerBound != line.startIndex else { continue }
			let site = line[..<range.lowerBound].lowercased()
			if sites[site]?.contains(line) != true { sites[site, default: []].append(line) }
		}
		self.sites = sites
	}

	/// The lines that hide elements on `host`: its own and its parent domains', as uBlock Origin
	/// applies its cosmetic filters, in the order they were saved, each once.
	public func filters(for host: String) -> [String] {
		var labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false)
		var filters: [String] = []
		while !labels.isEmpty {
			for filter in sites[labels.joined(separator: ".")] ?? [] where !filters.contains(filter) {
				filters.append(filter)
			}
			labels.removeFirst()
		}
		return filters
	}

	/// What a filter hides, for the site menu: its selector, without the sites before `##`.
	public static func selector(of filter: String) -> String {
		guard let range = filter.range(of: "##") else { return filter }
		return String(filter[range.upperBound...])
	}
}
