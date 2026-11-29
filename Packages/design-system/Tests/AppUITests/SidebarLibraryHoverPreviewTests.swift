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
	internal func aFolderOpensItsPreviewWithTheLibraryShut() async {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		pager.pointAtAFolder()
		await pager.wait(.milliseconds(200))
		#expect(pager.showsPreview)
	}

	@Test
	internal func noPreviewOpensUnderTheOpenLibrary() async {
		let pager = HostedLibraryPager(libraryProgress: 1)
		defer { pager.close() }

		pager.pointAtAFolder()
		await pager.wait(.milliseconds(200))
		#expect(!pager.showsPreview)
	}

	/// A swipe rests the Library part of the way open without opening it.
	@Test
	internal func noPreviewOpensWhileTheLibrarySlides() async {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		pager.update { $0.libraryProgress = 0.4 }
		pager.pointAtAFolder()
		await pager.wait(.milliseconds(200))
		#expect(!pager.showsPreview)
	}

	@Test
	internal func openingTheLibraryClosesAnOpenPreview() async {
		let pager = HostedLibraryPager(libraryProgress: 0)
		defer { pager.close() }

		pager.pointAtAFolder()
		await pager.wait(.milliseconds(200))
		#expect(pager.showsPreview)

		pager.update { $0.isLibraryOpen = true }
		await pager.wait(.milliseconds(50))
		#expect(!pager.showsPreview)
	}

	@Test
	internal func openingTheLibraryDropsAPreviewWaitingToOpen() async {
		let pager = HostedLibraryPager(libraryProgress: 0, hoverPreviewDelay: .milliseconds(300))
		defer { pager.close() }

		pager.pointAtAFolder()
		await pager.wait(.milliseconds(50))
		pager.update { $0.isLibraryOpen = true }
		await pager.wait(.milliseconds(500))
		#expect(!pager.showsPreview)
	}

	/// The row that ends up under a pointer that never moved stays shut.
	@Test
	internal func closingTheLibraryOpensNoPreviewUnderAStillPointer() async {
		let pager = HostedLibraryPager(libraryProgress: 1)
		defer { pager.close() }

		pager.pointAtAFolder()
		await pager.wait(.milliseconds(100))
		pager.update {
			$0.isLibraryOpen = false
			$0.libraryProgress = 0
		}
		await pager.wait(.milliseconds(300))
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

/// One space of nothing but folders, so the pointer rests on one wherever it is on the list,
/// with the Library the window gives the pager.
private struct LibraryPagerRoot: View {
	internal let inputs: LibraryInputs
	internal let hoverPreviewDelay: Duration

	private static let spaceID: UUID = uuid(0xFFFF)

	private static let space: SidebarSpace = .init(
		id: spaceID,
		name: "Space",
		favorites: [],
		savedItems: (0..<24).map { index in
			SidebarItem(
				id: .folder(uuid(index)),
				title: "Folder \(index)",
				children: [.init(id: .tab(uuid(0x1000 + index)), title: "Page \(index)")]
			)
		},
		unpinnedTabs: [],
		selectedID: nil,
		url: nil
	)

	internal var body: some View {
		SidebarPager(
			spaces: [Self.space],
			selectedSpaceID: Self.spaceID,
			library: .init(
				isOpen: inputs.isLibraryOpen,
				motion: inputs.libraryMotion,
				sections: [.downloads],
				selection: .downloads,
				setOpen: { [inputs] in inputs.isLibraryOpen = $0 },
				select: { _ in }
			),
			onSelectSpace: { _ in },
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
	private let window: NSWindow
	private let host: NSHostingView<LibraryPagerRoot>

	internal init(
		libraryProgress: CGFloat,
		hoverPreviewDelay: Duration = .milliseconds(20)
	) {
		self.inputs = .init(libraryProgress: libraryProgress)
		self.host = NSHostingView(rootView: LibraryPagerRoot(inputs: inputs, hoverPreviewDelay: hoverPreviewDelay))
		host.frame = CGRect(origin: .zero, size: .init(width: 560, height: Self.size.height))
		self.window = NSWindow(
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

	/// Brings the pointer into the window over the toolbar and then onto the list of folders, in
	/// the middle of the spaces' width, where it rests.
	internal func pointAtAFolder() {
		let x: CGFloat = Self.size.width / 2
		arrive(at: .init(x: x, y: Self.size.height - 10))

		// Over one folder and on to the next: the first arrival over the rows only tells
		// SwiftUI where the pointer is.
		arrive(at: .init(x: x, y: Self.size.height / 2 + 60))
		arrive(at: .init(x: x, y: Self.size.height / 2))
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

	internal func wait(_ duration: Duration) async {
		try? await Task.sleep(for: duration)
		settle()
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
