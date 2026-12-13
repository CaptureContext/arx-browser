import Foundation

/// An element override of a site's Boost (DEV-1555), as Hide Element's list shows it: the site it
/// was saved for, which may be a parent domain of the page's, its selector and what it sets.
public struct BrowserBoostElement: Equatable, Identifiable, Sendable {
	public var site: String
	public var selector: String

	/// How much of its background color the element keeps while transparent pages are on, 0 to 1.
	public var transparentFactor: Double?

	public init(
		site: String,
		selector: String,
		transparentFactor: Double? = nil
	) {
		self.site = site
		self.selector = selector
		self.transparentFactor = transparentFactor
	}

	/// The site and the selector, `site##selector`, as Hide Element names an element.
	public var id: String { "\(site)##\(selector)" }
}

/// A page look a profile keeps for a site (DEV-1505 round 3): what the site menu's Page look
/// stores in the site's Boost. Automatic is no look, and Light is the profile's dark pages off
/// sites, so neither is one.
public enum BrowserPageLook: String, CaseIterable, Sendable {
	case dark
	case transparent
}
