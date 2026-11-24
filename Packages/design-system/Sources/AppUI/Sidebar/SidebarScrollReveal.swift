import Foundation

/// Asks a space's list to scroll a row into view: the tab a person chose on purpose, from a
/// shortcut, the recent tab switcher, the command bar or a new tab, or a copy just made. Switching
/// spaces never asks, so a space comes back scrolled where it was left.
///
/// Each request has its own `serial`, so asking for the same row twice scrolls twice.
public struct SidebarScrollReveal: Hashable, Sendable {
	public var id: SidebarItem.ID
	public var spaceID: UUID
	public var serial: Int

	public init(
		id: SidebarItem.ID,
		spaceID: UUID,
		serial: Int
	) {
		self.id = id
		self.spaceID = spaceID
		self.serial = serial
	}
}
