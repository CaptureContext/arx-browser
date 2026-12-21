import Darwin

/// DEV-1539. The engine's exports for the hidden pages Arx keeps ready, outside the ABI table, so
/// an engine built before them still loads and leaves every hidden page to Chromium. All three
/// or none. Main thread.
internal struct ChromiumPageKeepFunctions {
	/// `bool ArxEngineSetPageKept(uint64_t page, bool running, bool drawn)`.
	internal typealias SetKept = @convention(c) (UInt64, Bool, Bool) -> Bool

	/// `bool ArxEnginePageHoldsFrame(uint64_t page)`.
	internal typealias HoldsFrame = @convention(c) (UInt64) -> Bool

	/// `bool ArxEnginePageHasPainted(uint64_t page)`.
	internal typealias HasPainted = @convention(c) (UInt64) -> Bool

	internal static let setKeptSymbol: String = "ArxEngineSetPageKept"
	internal static let holdsFrameSymbol: String = "ArxEnginePageHoldsFrame"
	internal static let hasPaintedSymbol: String = "ArxEnginePageHasPainted"

	internal let setKept: SetKept
	internal let holdsFrame: HoldsFrame
	internal let hasPainted: HasPainted

	internal init(
		setKept: SetKept,
		holdsFrame: HoldsFrame,
		hasPainted: HasPainted
	) {
		self.setKept = setKept
		self.holdsFrame = holdsFrame
		self.hasPainted = hasPainted
	}

	internal static func load(from handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let setKept = dlsym(handle, setKeptSymbol),
			let holdsFrame = dlsym(handle, holdsFrameSymbol),
			let hasPainted = dlsym(handle, hasPaintedSymbol)
		else { return nil }

		return .init(
			setKept: unsafeBitCast(setKept, to: SetKept.self),
			holdsFrame: unsafeBitCast(holdsFrame, to: HoldsFrame.self),
			hasPainted: unsafeBitCast(hasPainted, to: HasPainted.self)
		)
	}
}

extension ChromiumRuntime {
	/// Whether this engine can keep chosen hidden pages running and drawn (DEV-1539).
	public var supportsKeepingPages: Bool { optionalExports.pageKeep != nil }

	/// Keeps a page out of Chromium's freezing (`running`), and its last frame while it's hidden
	/// (`drawn`), until called again or the page closes. Memory pressure drops the frame. False
	/// for a closed page, or with an engine built before it.
	@discardableResult
	public func keep(
		_ page: ChromiumPage,
		running: Bool,
		drawn: Bool
	) -> Bool {
		guard let functions = optionalExports.pageKeep else { return false }

		return performIfOpen(on: page) { _, id in functions.setKept(id, running, drawn) } ?? false
	}

	/// Whether a hidden page still holds its last frame, so it shows the moment it's in a window.
	public func holdsFrame(_ page: ChromiumPage) -> Bool {
		guard let functions = optionalExports.pageKeep else { return false }

		return performIfOpen(on: page) { _, id in functions.holdsFrame(id) } ?? false
	}

	/// Whether the page's document has painted content of its own, which an unloaded page and one
	/// loading again haven't. Nil when the engine can't say.
	public func hasPainted(_ page: ChromiumPage) -> Bool? {
		guard let functions = optionalExports.pageKeep else { return nil }

		return performIfOpen(on: page) { _, id in functions.hasPainted(id) }
	}
}
