import AppKit
import Testing

@testable import ChromiumBrowserEngine

/// DEV-1427: Media PiP's window keeps one collection behaviour on every path.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct PictureInPictureWindowTests {
	/// What Chromium's window had in the app smoke's log before the fix: every OS workspace,
	/// managed, in the window cycle, full-screen auxiliary, every application.
	private static let chromiumBehavior: NSWindow.CollectionBehavior = .init(rawValue: 262_437)

	@Test
	internal func theRuleNamesOneBehaviourOfEachGroup() {
		let rule = PictureInPictureWindow.collectionBehavior
		#expect(rule.contains(.canJoinAllSpaces))
		#expect(rule.contains(.transient))
		#expect(rule.contains(.fullScreenAuxiliary))
		#expect(rule.contains(.canJoinAllApplications))
		#expect(rule.isDisjoint(with: PictureInPictureWindow.excludedBehavior))
	}

	@Test
	internal func chromiumsManagedWindowBecomesTransient() {
		#expect(Self.chromiumBehavior.contains(.managed))
		let settled = PictureInPictureWindow.settled(Self.chromiumBehavior)
		#expect(!settled.contains(.managed))
		#expect(settled.isSuperset(of: PictureInPictureWindow.collectionBehavior))
		// What the rule doesn't cover stays as Chromium set it.
		#expect(settled.contains(.participatesInCycle))
		#expect(PictureInPictureWindow.settled(settled) == settled)
	}

	@Test
	internal func aWindowAsChromiumMakesItDoesNotJoinUntilSettled() {
		let window = Self.window()
		defer { window.close() }
		#expect(!PictureInPictureWindow.joinsEverySpace(window))
		#expect(PictureInPictureWindow.settle(window))
		#expect(PictureInPictureWindow.joinsEverySpace(window))
		#expect(window.level == .floating)
		#expect(!PictureInPictureWindow.settle(window))
	}

	@Test
	internal func theKeeperSettlesTheWindowWhenItComesOnScreen() {
		let fixture = Fixture()
		defer { fixture.close() }
		fixture.center.post(name: NSWindow.didChangeOcclusionStateNotification, object: fixture.window)
		#expect(PictureInPictureWindow.joinsEverySpace(fixture.window))
		#expect(fixture.other.collectionBehavior == Self.chromiumBehavior)
	}

	@Test(arguments: Path.allCases)
	internal func theKeeperPutsTheRuleBackAfterChromiumResetsIt(_ path: Path) {
		let fixture = Fixture()
		defer { fixture.close() }
		fixture.keeper.settleAll()
		#expect(PictureInPictureWindow.joinsEverySpace(fixture.window))

		for reset in Reset.allCases {
			reset.apply(to: fixture.window)
			#expect(!PictureInPictureWindow.joinsEverySpace(fixture.window))
			fixture.post(path)
			#expect(PictureInPictureWindow.joinsEverySpace(fixture.window))
			#expect(fixture.window.collectionBehavior.contains(.participatesInCycle))
		}
		#expect(fixture.other.collectionBehavior == Self.chromiumBehavior)
	}

	@Test
	internal func aReleasedKeeperStopsObserving() {
		let fixture = Fixture()
		defer { fixture.close() }
		fixture.release()
		fixture.post(.osWorkspace)
		#expect(fixture.window.collectionBehavior == Self.chromiumBehavior)
	}

	/// A move by the person after which the window must still follow.
	internal enum Path: CaseIterable, Sendable {
		case shown
		case osWorkspace
		case applicationResigned
		case applicationActivated
	}

	/// What Chromium does to the window after it's created.
	internal enum Reset: CaseIterable {
		/// `SetWindowLevel` and `SetParent(0)`: managed again.
		case managed
		/// `MoveToActiveFullscreenSpace`, before its restore.
		case movesToActiveSpace
		/// `SetCanAppearInExistingFullscreenSpaces(false)`.
		case primary
		case hidesOnDeactivate

		@MainActor
		internal func apply(to window: NSWindow) {
			switch self {
			case .managed:
				window.collectionBehavior = window.collectionBehavior.subtracting(.transient).union(.managed)

			case .movesToActiveSpace:
				window.collectionBehavior = window.collectionBehavior
					.subtracting(.canJoinAllSpaces)
					.union(.moveToActiveSpace)

			case .primary:
				window.collectionBehavior = window.collectionBehavior
					.subtracting([.fullScreenAuxiliary, .canJoinAllApplications])
					.union([.primary, .fullScreenPrimary])

			case .hidesOnDeactivate:
				window.hidesOnDeactivate = true
			}
		}
	}

	private static func window() -> NSWindow {
		let window = ShownWindow(
			contentRect: .init(x: 0, y: 0, width: 320, height: 180),
			styleMask: [.borderless, .fullSizeContentView],
			backing: .buffered,
			defer: true
		)
		window.isReleasedWhenClosed = false
		window.level = .floating
		window.collectionBehavior = chromiumBehavior
		return window
	}

	/// Reports itself as showing without coming on screen: the keeper settles only visible
	/// windows when the person moves.
	private final class ShownWindow: NSWindow {
		override internal var isVisible: Bool { true }
	}

	@MainActor
	private final class Fixture {
		internal let window: NSWindow = PictureInPictureWindowTests.window()
		internal let other: NSWindow = PictureInPictureWindowTests.window()
		internal let center: NotificationCenter = .init()
		internal let workspaceCenter: NotificationCenter = .init()
		internal private(set) var keeper: PictureInPictureWindowKeeper!

		internal init() {
			keeper = .init(
				isPictureInPictureWindow: { [window] in $0 === window },
				windows: { [window, other] in [window, other] },
				center: center,
				workspaceCenter: workspaceCenter
			)
		}

		internal func post(_ path: Path) {
			switch path {
			case .shown:
				center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)

			case .osWorkspace:
				workspaceCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

			case .applicationResigned:
				center.post(name: NSApplication.didResignActiveNotification, object: nil)

			case .applicationActivated:
				center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
			}
		}

		internal func release() {
			keeper = nil
		}

		internal func close() {
			window.close()
			other.close()
		}
	}
}
