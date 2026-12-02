#if DEBUG
import AppKit
import AppUI
import BrowserCore
import Foundation
import MainFeature
import PeekFeature
import _ComposableArchitecture

/// The app smoke's overnight `space-transition` phase, run only when the runner sets
/// `ARX_SPACE_TRANSITION_SMOKE`: the page area moving with the sidebar when the space changes
/// (the space transitions ticket, DEV-1433).
///
/// Two neighbouring spaces each show a fixture page, and a Peek is open over the first one's.
/// For each of Scroll, Lightweight and Magnetic, chosen in Settings as a person would:
/// 1. ⌥⌘→ (Next Space) slides to the second space: the page area leaving is drawn from its
///    pages, the Peek among them and inside the page card, the page coming in is drawn once it
///    has drawn, and the live page takes over once the window has selected the second space.
/// 2. The switcher's slide to the first space (`SidebarSpaceSwitch.select`, what its buttons
///    call) comes back the same way, and the Peek is over its tab again.
/// 3. A trackpad swipe over the sidebar to the second space moves the page area under the
///    fingers before it lands, and a swipe that turns back lands where it began.
///
/// Instant, the default, draws no transition. Every space, tab and Peek the phase made is
/// removed at the end and the style goes back to Instant. The transition's own record
/// (`MainSpaceTransitionProbe`) says what each drew; the `SpaceTransition` signposts time them.
@MainActor
internal enum SpaceTransitionSmoke {
	internal static let page: String = "space-transition.html"
	private static let marker: String = "ARX_SPACE_TRANSITION_SMOKE"
	private static let styles: [SpaceTransitionStyle] = [.scroll, .lightweight, .magnetic]

	internal static func run(
		store: StoreOf<AppFeature>,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let originalSpace = store.main.sidebar.spaceID
		let profile = store.main.sidebar.space.profileID
		let second = Space.ID(rawValue: UUID())
		store.send(.settings(.organization(.delegate(.changeOrganization(.createSpace(
			second,
			profileID: profile,
			name: "Transition smoke",
			icon: .stack
		))))))
		try await HandCheckSmoke.wait("the second space is made") {
			store.main.sidebar.organization.spaces.ids.contains(second)
		}
		let spaces = store.main.sidebar.organization.spaces.ids
		guard let secondIndex = spaces.firstIndex(of: second), secondIndex > 0
		else { throw HandCheckSmoke.Failure("the second space has no space before it") }

		let first = spaces[secondIndex - 1]
		var peek: UUID?
		defer {
			if let peek { store.send(.peeks(.element(id: peek, action: .ui(.close)))) }
			store.send(.settings(.appearance(.ui(.spaceTransition(.instant)))))
			store.send(.main(.sidebar(.ui(.spaceSelected(originalSpace)))))
			store.send(.settings(.organization(.delegate(.changeOrganization(.removeSpace(second))))))
		}

		store.send(.main(.sidebar(.ui(.spaceSelected(first)))))
		try await HandCheckSmoke.wait("the first space is selected") { store.main.sidebar.spaceID == first }
		let firstTab = try await OvernightHandCheck.openTab(
			OvernightHandCheck.fixture(page, query: [.init(name: "space", value: "first")], baseURL: baseURL),
			title: "Arx space transition first",
			store: store
		)
		store.send(.main(.sidebar(.ui(.spaceSelected(second)))))
		try await HandCheckSmoke.wait("the second space is selected") { store.main.sidebar.spaceID == second }
		_ = try await OvernightHandCheck.openTab(
			OvernightHandCheck.fixture(page, query: [.init(name: "space", value: "second")], baseURL: baseURL),
			title: "Arx space transition second",
			store: store
		)
		store.send(.main(.sidebar(.ui(.spaceSelected(first)))))
		try await HandCheckSmoke.wait("back on the first space's page") {
			store.main.sidebar.spaceID == first && store.main.viewer.item.tab?.id == firstTab
		}

		// A Peek over the first space's page, which belongs to that space (DEV-1426).
		guard let source = store.state.peekSource(windowID: store.main.id, paneID: store.main.viewer.activePaneID)
		else { throw HandCheckSmoke.Failure("no Peek source in the first space") }
		store.send(.peekPresentation(.ui(.peekURLFromSource(
			OvernightHandCheck.fixture(page, query: [.init(name: "space", value: "peek")], baseURL: baseURL),
			source
		))))
		try await HandCheckSmoke.wait("the Peek opens", seconds: 20) {
			store.peeks.contains { $0.source == source && $0.phase == .idle && !$0.isHidden }
		}
		peek = store.peeks.first { $0.source == source }?.id
		try await OvernightHandCheck.makeKey(window)

		// Instant draws nothing.
		let before = MainSpaceTransitionProbe.records.count
		try HandCheckSmoke.press(.nextSpace, store: store, window: window)
		try await landed(on: second, store: store)
		guard MainSpaceTransitionProbe.records.count == before
		else { throw HandCheckSmoke.Failure("Instant drew a transition") }
		store.send(.main(.sidebar(.ui(.spaceSelected(first)))))
		try await landed(on: first, store: store)
		print("\(marker) instant drew nothing")

		for style in styles {
			store.send(.settings(.appearance(.ui(.spaceTransition(style)))))
			try await HandCheckSmoke.wait("\(style) is chosen") { store.settings.general.spaceTransition == style }

			// SwiftUI hands the window the style on its next update.
			try await Task.sleep(for: .milliseconds(200))

			// 1. The key.
			try HandCheckSmoke.press(.nextSpace, store: store, window: window)
			let key = try await transition(style, from: first, to: second, store: store)
			guard key.landings > 0 else { throw HandCheckSmoke.Failure("\(style): the key handed over no landing") }
			try requirePeek(in: key, style: style)
			print("\(marker) \(style.rawValue) key slid with the Peek")

			// 2. The switcher's slide.
			guard let firstIndex = store.main.sidebar.organization.spaces.ids.firstIndex(of: first),
				SidebarSpaceSwitch.select(spaceAt: firstIndex, in: window)
			else { throw HandCheckSmoke.Failure("\(style): the switcher's slide wasn't taken") }
			let button = try await transition(style, from: second, to: first, store: store)
			guard button.landings > 0 else { throw HandCheckSmoke.Failure("\(style): the switcher handed over no landing") }
			try await HandCheckSmoke.wait("\(style): the Peek is back over its tab") {
				store.peeks.contains { $0.id == peek && !$0.isHidden }
			}
			print("\(marker) \(style.rawValue) switcher slid back")

			// 3. The fingers, there and, turning back, nowhere.
			try await swipe(steps: [(-24, 20)], in: window, store: store)
			let swiped = try await transition(style, from: first, to: second, store: store)
			guard swiped.shownFrames > 0 else { throw HandCheckSmoke.Failure("\(style): the swipe moved nothing under the fingers") }
			try await swipe(steps: [(24, 8), (-24, 16)], in: window, store: store)
			let reversed = try await transition(style, from: second, to: first, landsOn: second, store: store)
			guard reversed.shownFrames > 0 else { throw HandCheckSmoke.Failure("\(style): the reversed swipe moved nothing") }
			store.send(.main(.sidebar(.ui(.spaceSelected(first)))))
			try await landed(on: first, store: store)
			print("\(marker) \(style.rawValue) swipe followed and reversed")
		}
		print("\(marker)_SUCCESS")
	}

	/// The window rests on `space`, its page shown.
	private static func landed(
		on space: Space.ID,
		store: StoreOf<AppFeature>
	) async throws {
		try await HandCheckSmoke.wait("lands on the space", context: { "space=\(store.main.sidebar.spaceID)" }) {
			store.main.sidebar.spaceID == space
		}
		try await Task.sleep(for: .milliseconds(400))
	}

	/// The newest transition, once it has ended, checked to be one from `from` to `to` that
	/// rested on `landsOn` and drew both page areas.
	private static func transition(
		_ style: SpaceTransitionStyle,
		from: Space.ID,
		to: Space.ID,
		landsOn: Space.ID? = nil,
		store: StoreOf<AppFeature>
	) async throws -> MainSpaceTransitionProbe.Record {
		let landsOn = landsOn ?? to
		try await HandCheckSmoke.wait(
			"\(style): a transition from \(from) ends on \(landsOn)",
			context: { MainSpaceTransitionProbe.records.last.map { "\($0)" } ?? "none" }
		) {
			guard let record = MainSpaceTransitionProbe.records.last else { return false }
			return record.from == from.rawValue && record.ended && store.main.sidebar.spaceID == landsOn
		}
		guard let record = MainSpaceTransitionProbe.records.last else { throw HandCheckSmoke.Failure("no transition") }
		guard record.style == style, record.to == to.rawValue
		else { throw HandCheckSmoke.Failure("\(style): drew \(record)") }
		guard !record.outgoingPages.isEmpty
		else { throw HandCheckSmoke.Failure("\(style): the page area leaving had no page") }
		guard record.incomingDrawn || landsOn != to
		else { throw HandCheckSmoke.Failure("\(style): the page coming in was never drawn") }
		try await Task.sleep(for: .milliseconds(300))
		return record
	}

	/// The Peek was drawn with the page area leaving: a second, smaller page inside the card.
	private static func requirePeek(
		in record: MainSpaceTransitionProbe.Record,
		style: SpaceTransitionStyle
	) throws {
		let card = CGRect(origin: .zero, size: record.cardSize).insetBy(dx: -1, dy: -1)
		let peek = record.outgoingPages.dropFirst().first {
			card.contains($0) && $0.width < record.cardSize.width - 2
		}
		guard record.outgoingPages.count >= 2, peek != nil
		else { throw HandCheckSmoke.Failure("\(style): the Peek wasn't drawn over its tab: \(record.outgoingPages)") }
	}

	// MARK: - Swipe

	private enum Phase: Int64 {
		case began = 1
		case changed = 2
		case ended = 4
	}

	private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
	private static let setWindowLocation: SetWindowLocation? = dlsym(
		UnsafeMutableRawPointer(bitPattern: -2),
		"CGEventSetWindowLocation"
	).map { unsafeBitCast($0, to: SetWindowLocation.self) }

	/// A trackpad swipe over the middle of the sidebar: each step is `count` moves of `points`,
	/// 16 ms apart (negative goes to a later space), through the app as the trackpad's events go.
	private static func swipe(
		steps: [(points: Double, count: Int)],
		in window: NSWindow,
		store: StoreOf<AppFeature>
	) async throws {
		let width = CGFloat(store.main.sidebarWidth)
		let x = store.settings.general.sidebarPosition == .right ? window.frame.width - width / 2 : width / 2
		let location = NSPoint(x: x, y: window.frame.height / 2)
		try deliver(.began, deltaX: 0, at: location, in: window)
		try await Task.sleep(for: .milliseconds(16))
		for step in steps {
			for _ in 0 ..< step.count {
				try deliver(.changed, deltaX: step.points, at: location, in: window)
				try await Task.sleep(for: .milliseconds(16))
			}
		}
		try deliver(.ended, deltaX: 0, at: location, in: window)
	}

	private static func deliver(
		_ phase: Phase,
		deltaX: Double,
		at location: NSPoint,
		in window: NSWindow
	) throws {
		let screenPoint = window.convertPoint(toScreen: location)
		let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
		let globalPoint = CGPoint(x: screenPoint.x, y: primaryHeight - screenPoint.y)
		let windowTop = primaryHeight - window.frame.maxY
		guard let event = CGEvent(
			scrollWheelEvent2Source: nil,
			units: .pixel,
			wheelCount: 2,
			wheel1: 0,
			wheel2: Int32(deltaX.rounded()),
			wheel3: 0
		) else { throw HandCheckSmoke.Failure("no scroll event") }

		event.flags = []
		event.location = globalPoint
		event.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
		event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
		event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
		event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
		event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(deltaX.rounded()))
		event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: deltaX)
		for field in [51, 52] {
			if let key = CGEventField(rawValue: UInt32(field)) {
				event.setIntegerValueField(key, value: Int64(window.windowNumber))
			}
		}
		setWindowLocation?(event, CGPoint(x: globalPoint.x - window.frame.minX, y: globalPoint.y - windowTop))
		guard let scroll = NSEvent(cgEvent: event), scroll.window === window
		else { throw HandCheckSmoke.Failure("the swipe's event isn't the window's") }
		NSApp.sendEvent(scroll)
	}
}
#endif
