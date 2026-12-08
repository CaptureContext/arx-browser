#if DEBUG
// The pointer's arrival on a folder is traced only in Debug builds.
import AppKit
@testable import AppUI
import Foundation
import Observation
import SwiftUI
import Testing

/// DEV-1405: the spaces' rows stay laid out under the open Library, in a hosting view of their
/// own that the pointer still reaches, so a folder there opened its hover preview over the
/// Library. No row opens one while the Library is open or sliding, and one that is open or
/// waiting to open goes when the Library opens.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct SidebarLibraryHoverPreviewTests {
	/// The harness itself: with the Library shut, resting on a folder opens its preview.
	@Test
	internal func aFolderOpensItsPreviewWithTheLibraryShut() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		try await pager.pointAtAFolder()
		#expect(await pager.waits { pager.showsPreview })
	}

	@Test
	internal func noPreviewOpensUnderTheOpenLibrary() async throws {
		let pager = HostedLibraryPager(libraryProgress: 1)
		defer { pager.close() }

		try await pager.pointAtAFolder()
		await pager.outwaitThePreview()
		#expect(!pager.showsPreview)
	}

	/// A swipe rests the Library part of the way open without opening it.
	@Test
	internal func noPreviewOpensWhileTheLibrarySlides() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		pager.update { $0.libraryProgress = 0.4 }
		try await pager.pointAtAFolder()
		await pager.outwaitThePreview()
		#expect(!pager.showsPreview)
	}

	@Test
	internal func openingTheLibraryClosesAnOpenPreview() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		try await pager.pointAtAFolder()
		try #require(await pager.waits { pager.showsPreview })

		pager.update { $0.isLibraryOpen = true }
		#expect(await pager.waits { !pager.showsPreview })
	}

	/// The hover delay is long here, so the Library opens while the preview still waits.
	@Test
	internal func openingTheLibraryDropsAPreviewWaitingToOpen() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0, hoverPreviewDelay: .seconds(3))
		defer { pager.close() }

		try await pager.pointAtAFolder()
		try #require(!pager.showsPreview, "The pointer took the whole hover delay to arrive")

		pager.update { $0.isLibraryOpen = true }
		await pager.outwaitThePreview()
		#expect(!pager.showsPreview)
	}

	/// The row that ends up under a pointer that never moved stays shut.
	@Test
	internal func closingTheLibraryOpensNoPreviewUnderAStillPointer() async throws {
		let pager = HostedLibraryPager(libraryProgress: 1)
		defer { pager.close() }

		try await pager.pointAtAFolder()
		pager.update {
			$0.isLibraryOpen = false
			$0.libraryProgress = 0
		}
		try #require(pager.isOnAFolder)
		await pager.outwaitThePreview()
		#expect(!pager.showsPreview)
	}
}

/// DEV-1490: a space the pager moves away keeps its rows mounted, and a row the pointer rested
/// on hears no exit while the pointer stays still. At launch, as the window's space was selected,
/// a folder of another space opened its preview with nobody pointing at it. A preview never opens
/// or stays open for a folder whose space isn't the one on screen.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct SidebarSpaceHoverPreviewTests {
	@Test
	internal func selectingAnotherSpaceClosesAnOpenPreview() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		try await pager.pointAtAFolder()
		try #require(await pager.waits { pager.showsPreview })

		pager.update { $0.selectedSpaceID = LibraryPagerRoot.otherSpaceID }
		#expect(await pager.waits { !pager.showsPreview })
	}

	/// The hover delay is long here, so the space changes while the preview still waits, as the
	/// window's space is selected at launch under a pointer that never moved.
	@Test
	internal func selectingAnotherSpaceDropsAPreviewWaitingToOpen() async throws {
		let pager = HostedLibraryPager(libraryProgress: 0, hoverPreviewDelay: .seconds(3))
		defer { pager.close() }

		try await pager.pointAtAFolder()
		try #require(!pager.showsPreview, "The pointer took the whole hover delay to arrive")

		pager.update { $0.selectedSpaceID = LibraryPagerRoot.otherSpaceID }
		try #require(pager.isOnAFolder, "The folder heard the pointer leave")
		await pager.outwaitThePreview()
		#expect(!pager.showsPreview)
	}
}

private func uuid(_ index: Int) -> UUID {
	UUID(uuidString: String(format: "00000000-0000-0000-1405-%012x", index))!
}

/// What the window hands the pager: whether the Library is open and how far it has slid.
@MainActor
@Observable
private final class LibraryInputs {
	internal var isLibraryOpen: Bool

	/// The space the window has selected (DEV-1490).
	internal var selectedSpaceID: UUID = LibraryPagerRoot.spaceID

	@ObservationIgnored
	internal let libraryMotion: SidebarLibraryMotion

	/// Where the window has the Library's slide, at rest.
	internal var libraryProgress: CGFloat {
		get { libraryMotion.untrackedProgress }
		set { libraryMotion.set(newValue, isAtRest: true) }
	}

	internal init(libraryProgress: CGFloat) {
		self.isLibraryOpen = libraryProgress >= 1
		self.libraryMotion = .init(progress: libraryProgress)
	}
}

/// Spaces of nothing but folders, so the pointer rests on one wherever it is on the list, with
/// the Library the window gives the pager. The first is selected until a test selects another.
private struct LibraryPagerRoot: View {
	internal let inputs: LibraryInputs
	internal let hoverPreviewDelay: Duration

	internal static let spaceID: UUID = uuid(0xFFFF)
	internal static let otherSpaceID: UUID = uuid(0xFFFE)

	private static let spaces: [SidebarSpace] = [
		space(id: spaceID, name: "Space", offset: 0),
		space(id: otherSpaceID, name: "Other", offset: 0x100),
	]

	private static func space(
		id: UUID,
		name: String,
		offset: Int
	) -> SidebarSpace {
		.init(
			id: id,
			name: name,
			favorites: [],
			savedItems: (0..<24).map { index in
				SidebarItem(
					id: .folder(uuid(offset + index)),
					title: "Folder \(index)",
					children: [.init(id: .tab(uuid(0x1000 + offset + index)), title: "Page \(index)")]
				)
			},
			unpinnedTabs: [],
			selectedID: nil,
			url: nil
		)
	}

	internal var body: some View {
		SidebarPager(
			spaces: Self.spaces,
			selectedSpaceID: inputs.selectedSpaceID,
			library: .init(
				isOpen: inputs.isLibraryOpen,
				motion: inputs.libraryMotion,
				sections: [.downloads],
				selection: .downloads,
				setOpen: { [inputs] in inputs.isLibraryOpen = $0 },
				select: { _ in }
			),
			onSelectSpace: { [inputs] in inputs.selectedSpaceID = $0 },
			onAction: { _, _ in },
			onCopyURL: {}
		) {
			Color.clear.frame(height: 40)
		} libraryPanel: {
			// Solid, as the Library's lists are: it covers the rows it's drawn over.
			Color.black
		}
		.environment(\.sidebarWidths, .init(base: HostedLibraryPager.size.width, expanded: 560))
		.environment(\.sidebarHoverPreviews, .init(tabs: { _ in [:] }))
		.environment(\.sidebarInteraction, .init(
			hoverPreviewDelay: hoverPreviewDelay,
			shiftOpensPreviews: false
		))
	}
}

/// The pager in a borderless window far off every screen, so a preview that opens shows nowhere.
@MainActor
private final class HostedLibraryPager {
	internal static let size: CGSize = .init(width: 260, height: 700)

	private let inputs: LibraryInputs
	private let hoverPreviewDelay: Duration
	private let window: NSWindow
	private let host: NSHostingView<LibraryPagerRoot>

	internal init(
		libraryProgress: CGFloat,
		hoverPreviewDelay: Duration = .milliseconds(100)
	) {
		SidebarHoverPreviewTrace.reset()
		self.inputs = .init(libraryProgress: libraryProgress)
		self.hoverPreviewDelay = hoverPreviewDelay
		self.host = NSHostingView(rootView: LibraryPagerRoot(inputs: inputs, hoverPreviewDelay: hoverPreviewDelay))
		host.frame = CGRect(origin: .zero, size: .init(width: 560, height: Self.size.height))
		// A window that can become key, like Arx's own: a hover panel never opens over one that can't.
		self.window = KeyableWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		window.orderFrontRegardless()
		settle()
	}

	/// Whether the window shows a hover preview.
	internal var showsPreview: Bool {
		SidebarHoverPreviewOwner.owner(for: window).shown != nil
	}

	internal func update(_ change: (LibraryInputs) -> Void) {
		change(inputs)
		settle()
	}

	/// Whether a folder has heard the pointer arrive and not heard it leave.
	internal var isOnAFolder: Bool {
		!SidebarHoverPreviewTrace.hovered.isEmpty
	}

	/// Brings the pointer into the window over the toolbar and down onto the list of folders,
	/// where it rests, and returns once a folder has heard it.
	///
	/// An arrival doesn't always reach a row. SwiftUI takes no notice of a pointer that arrives
	/// where the last one it heard of was, in whichever window of the process that was, so each
	/// arrival takes a path of its own. And for stretches of up to twenty seconds no row in the
	/// process hears any pointer at all: every one seen so far was while another app's screen
	/// test had the installed Arx in front, and nothing done to the window ended one. So the
	/// pointer comes again until a folder answers, and a test whose pointer never arrived fails
	/// saying so, where it used to pass with nothing proved or fail as if no preview had opened.
	internal func pointAtAFolder() async throws {
		let arrived: Bool = await waits {
			let x: CGFloat = Self.nextPath()
			arrive(at: .init(x: x, y: Self.size.height - 10))
			arrive(at: .init(x: x, y: Self.size.height / 2 + 60))
			arrive(at: .init(x: x, y: Self.size.height / 2))
			return isOnAFolder
		}
		try #require(arrived, "No folder heard the pointer")
	}

	private static var paths: Int = 0

	/// Where the next arrival comes down the sidebar: across the middle of the spaces' width,
	/// seven points from the last, so no two arrivals near each other share a spot.
	private static func nextPath() -> CGFloat {
		paths += 1
		return 50 + CGFloat(paths * 7 % 160)
	}

	/// Waits until `condition` holds, for as long as a slow machine may need, and returns
	/// whether it came to hold.
	internal func waits(
		upTo limit: Duration = .seconds(20),
		until condition: () -> Bool
	) async -> Bool {
		let deadline: ContinuousClock.Instant = .now.advanced(by: limit)
		while true {
			if condition() { return true }
			guard ContinuousClock.now < deadline else { return false }

			// The preview's own tasks run only while the test is suspended.
			try? await Task.sleep(for: .milliseconds(10))
			settle()
		}
	}

	/// Waits twice the hover delay: a preview that was going to open has opened by then. Its
	/// task set out before this wait and takes its turn on the main actor first.
	internal func outwaitThePreview() async {
		try? await Task.sleep(for: hoverPreviewDelay * 2)
		settle()
	}

	/// The window server tells the owner of every tracking area the pointer comes into that it
	/// came and moved, whatever is drawn over that area and whatever hit-testing says. A window
	/// off screen hears nothing from it, so this says the same to the same owners.
	private func arrive(at point: CGPoint) {
		for (area, view) in trackingAreas(in: host) {
			let rect: CGRect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
			guard
				rect.contains(view.convert(point, from: nil)),
				let owner = area.owner as? NSResponder
			else { continue }

			if area.options.contains(.mouseEnteredAndExited) {
				owner.mouseEntered(with: TrackingEvent(.mouseEntered, at: point, in: window, area: area))
			}
			if area.options.contains(.mouseMoved) {
				owner.mouseMoved(with: TrackingEvent(.mouseMoved, at: point, in: window, area: area))
			}
		}
		settle()
	}

	private func trackingAreas(in view: NSView) -> [(NSTrackingArea, NSView)] {
		view.trackingAreas.map { ($0, view) } + view.subviews.flatMap(trackingAreas)
	}

	internal func close() {
		window.close()
	}

	private func settle() {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}

/// A pointer event as a tracking area's owner gets it: SwiftUI takes hover only from an event
/// that names its tracking area, which an event made with `NSEvent`'s own constructors can't.
private final class TrackingEvent: NSEvent {
	private let kind: NSEvent.EventType
	private let location: CGPoint
	private let target: NSWindow
	private let targetNumber: Int
	private let area: NSTrackingArea

	@MainActor
	internal init(
		_ kind: NSEvent.EventType,
		at location: CGPoint,
		in target: NSWindow,
		area: NSTrackingArea
	) {
		self.kind = kind
		self.location = location
		self.target = target
		self.targetNumber = target.windowNumber
		self.area = area
		super.init()
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override var type: NSEvent.EventType { kind }
	internal override var locationInWindow: CGPoint { location }
	internal override var window: NSWindow? { target }
	internal override var windowNumber: Int { targetNumber }
	internal override var trackingArea: NSTrackingArea? { area }
	internal override var trackingNumber: Int { 0 }
	internal override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
	internal override var modifierFlags: NSEvent.ModifierFlags { [] }
	internal override var userData: UnsafeMutableRawPointer? { nil }
	internal override var eventNumber: Int { 0 }
}
#endif

private final class KeyableWindow: NSWindow {
	override var canBecomeKey: Bool { true }
}
