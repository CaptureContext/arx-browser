import BrowserCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import _Dependencies

/// A page as it looked when it last left its window (DEV-1539).
public struct BrowserPageSnapshot: Equatable, Sendable {
	/// The page as a JPEG, `scale` pixels to the point.
	public let data: Data
	public let scale: CGFloat

	public init(
		data: Data,
		scale: CGFloat
	) {
		self.data = data
		self.scale = scale
	}

	/// The picture, decoded: a whole one takes a frame or two, so away from the main actor.
	/// `subsampling` 2 or 4 decodes that much smaller and faster, for a picture on the move.
	public func image(subsampling: Int = 1) -> CGImage? {
		let options: CFDictionary = [
			kCGImageSourceShouldCacheImmediately: true,
			kCGImageSourceSubsampleFactor: subsampling,
		] as CFDictionary
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
		return CGImageSourceCreateImageAtIndex(source, 0, options)
	}

	/// PROVISIONAL (DEV-1539): text stays sharp at this quality, at about 0.5 to 1.5 MB a window.
	internal static let quality: Double = 0.8

	internal static func encode(_ image: CGImage) -> Data? {
		let data = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
			return nil
		}
		CGImageDestinationAddImage(
			destination,
			image,
			[kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
		)
		return CGImageDestinationFinalize(destination) ? data as Data : nil
	}
}

private enum BrowserPageSnapshotsKey: DependencyKey {
	static let liveValue: BrowserPageSnapshots? = nil
	static let testValue: BrowserPageSnapshots? = nil
}

extension DependencyValues {
	/// The app's pictures of hidden pages, for a reducer to drop a profile's (DEV-1539). Nil until
	/// the app sets them.
	public var browserPageSnapshots: BrowserPageSnapshots? {
		get { self[BrowserPageSnapshotsKey.self] }
		set { self[BrowserPageSnapshotsKey.self] = newValue }
	}
}

/// Pictures of the pages that left their windows, which a host shows where the live page would be
/// until the page draws again (DEV-1539): a page that comes back has nothing to show until its
/// first frame, and an unloaded one until it has loaded.
///
/// In memory only, and never of a private page. A picture is for one address: a page that went
/// elsewhere while hidden has none.
@MainActor
public final class BrowserPageSnapshots {
	/// The page a tab has now.
	public struct Page: Equatable, Sendable {
		public var profileID: Profile.ID
		public var url: URL?

		public init(
			profileID: Profile.ID,
			url: URL?
		) {
			self.profileID = profileID
			self.url = url
		}

		/// The same document, wherever in it the address points.
		fileprivate func shows(_ other: Self) -> Bool {
			profileID == other.profileID && Self.document(url) == Self.document(other.url)
		}

		private static func document(_ url: URL?) -> String? {
			url.map { $0.absoluteString.split(separator: "#", maxSplits: 1).first.map(String.init) ?? "" }
		}
	}

	/// PROVISIONAL (DEV-1539): about fifty windows' worth; the longest unused go first.
	public static let byteLimit: Int = 64 * 1024 * 1024

	/// How long a page must have been out of its window before its picture is taken, so moving
	/// between hosts, or straight back, takes none.
	public static let settleDelay: Duration = .milliseconds(250)

	/// Whether pictures are taken and shown at all, as the memory level says.
	public var isEnabled: @MainActor () -> Bool

	/// A tab's page, or nil for one never pictured: private, or no page at all.
	public var page: @MainActor (Tab.ID) -> Page?

	/// Takes a picture of a page out of every window, at most this many pixels wide.
	public var capture: @MainActor (Tab.ID, Int) async -> CGImage?

	private struct Entry {
		var page: Page
		var snapshot: BrowserPageSnapshot
	}

	private let byteLimit: Int
	private let settleDelay: Duration
	private var entries: [Tab.ID: Entry] = [:]

	/// The tabs with a picture, the longest unused first.
	private var order: [Tab.ID] = []
	private var pending: [Tab.ID: (id: UUID, task: Task<Void, Never>)] = [:]

	public init(
		byteLimit: Int = BrowserPageSnapshots.byteLimit,
		settleDelay: Duration = BrowserPageSnapshots.settleDelay,
		isEnabled: @escaping @MainActor () -> Bool = { false },
		page: @escaping @MainActor (Tab.ID) -> Page? = { _ in nil },
		capture: @escaping @MainActor (Tab.ID, Int) async -> CGImage? = { _, _ in nil }
	) {
		self.byteLimit = byteLimit
		self.settleDelay = settleDelay
		self.isEnabled = isEnabled
		self.page = page
		self.capture = capture
	}

	/// How much memory the pictures take.
	public var byteCount: Int { entries.values.reduce(0) { $0 + $1.snapshot.data.count } }
	public var count: Int { entries.count }

	/// The tab's picture, if its page is still the one pictured.
	public func snapshot(of tabID: Tab.ID) -> BrowserPageSnapshot? {
		guard isEnabled() else {
			removeAll()
			return nil
		}
		guard let entry = entries[tabID] else { return nil }
		guard let page = page(tabID), page.shows(entry.page) else {
			remove(tabID)
			return nil
		}

		touch(tabID)
		return entry.snapshot
	}

	/// A page left its window: pictures it a moment later, unless it's shown again by then.
	public func pageLeft(
		_ tabID: Tab.ID,
		width: CGFloat,
		scale: CGFloat,
		isShown: @escaping @MainActor () -> Bool
	) {
		guard isEnabled() else { return removeAll() }
		guard width >= 1, page(tabID) != nil else { return }

		pending[tabID]?.task.cancel()
		let id = UUID()
		let task = Task { @MainActor [weak self, settleDelay] in
			try? await Task.sleep(for: settleDelay)
			await self?.take(tabID, request: id, width: Int((width * scale).rounded()), scale: scale, isShown: isShown)
			if self?.pending[tabID]?.id == id { self?.pending[tabID] = nil }
		}
		pending[tabID] = (id, task)
	}

	private func take(
		_ tabID: Tab.ID,
		request: UUID,
		width: Int,
		scale: CGFloat,
		isShown: @MainActor () -> Bool
	) async {
		guard pending[tabID]?.id == request, !isShown(), let page = page(tabID) else { return }
		guard let image = await capture(tabID, width) else { return }

		let data = await Task.detached(priority: .utility) { BrowserPageSnapshot.encode(image) }.value

		// Forgotten, turned off or moved on while the picture was taken.
		guard
			let data,
			pending[tabID]?.id == request,
			isEnabled(),
			self.page(tabID)?.shows(page) == true
		else { return }

		// A closed tab's goes here at the latest.
		for id in Array(entries.keys) where self.page(id) == nil { remove(id) }
		entries[tabID] = .init(page: page, snapshot: .init(data: data, scale: scale))
		touch(tabID)
		while byteCount > byteLimit, let oldest = order.first { remove(oldest) }
	}

	private func forget(_ tabID: Tab.ID) {
		pending.removeValue(forKey: tabID)?.task.cancel()
		remove(tabID)
	}

	/// Drops every picture of a profile's pages, with its history or the profile itself.
	public func forget(profile: Profile.ID) {
		for (tabID, entry) in entries where entry.page.profileID == profile { remove(tabID) }

		// One being taken may be of this profile; it isn't worth keeping either way.
		for tabID in Array(pending.keys) where page(tabID)?.profileID == profile || page(tabID) == nil { forget(tabID) }
	}

	public func removeAll() {
		pending.values.forEach { $0.task.cancel() }
		pending = [:]
		entries = [:]
		order = []
	}

	private func remove(_ tabID: Tab.ID) {
		entries[tabID] = nil
		order.removeAll { $0 == tabID }
	}

	private func touch(_ tabID: Tab.ID) {
		order.removeAll { $0 == tabID }
		order.append(tabID)
	}
}
