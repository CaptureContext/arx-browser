import Foundation

/// How a window's page area moves when its Arx space changes, from Settings › Appearance ›
/// Sidebar (DEV-1433). Instant by default; Reduce Motion makes every style Instant.
public enum SpaceTransitionStyle: String, Codable, CaseIterable, Sendable {
	/// The page area changes at once, as before the setting.
	case instant

	/// The page areas slide side by side, in step with the sidebar, as macOS slides between
	/// OS workspaces.
	case scroll

	/// The page areas slide and pull back a little on the way (Interspace's Lightweight).
	case lightweight

	/// The page area leaving shrinks and moves aside while the next one moves in and grows
	/// (Interspace's Magnetic).
	case magnetic

	/// The style a window uses: Instant whenever Reduce Motion is on.
	public func effective(reduceMotion: Bool) -> Self {
		reduceMotion ? .instant : self
	}
}
