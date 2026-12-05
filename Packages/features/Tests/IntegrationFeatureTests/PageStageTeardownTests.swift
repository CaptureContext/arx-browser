import AppKit
import BrowserCore
import BrowserSurfaceClient
import Foundation
import SwiftUI
import Testing

/// A page stage freed while it shows a page leaves nothing of itself in AppKit (5 Dec).
///
/// On `main`, `NSView`'s dealloc removed the stage's page, the stage then set its opacity, and
/// AppKit registered the view it was freeing in a table of its own. The next window to lay out a
/// titlebar or a scroll edge reached the freed view there: the features suite crashed with signal
/// 11 on CI's runner and on a Mac, wherever that happened to land. The check runs in a process of
/// its own with zombies on, so a freed view that AppKit reaches ends that process every time.
@Suite(.serialized)
internal struct PageStageTeardownTests {
	@Test
	internal func aStageFreedWhileItShowsAPageLeavesNothingBehind() async {
		setenv("NSZombieEnabled", "YES", 1)
		defer { unsetenv("NSZombieEnabled") }

		await #expect(processExitsWith: .success) {
			await MainActor.run {
				PageStageTeardown.freeAStageShowingAPage()
				PageStageTeardown.growAppKitsTable()
			}
		}
	}
}

@MainActor
private enum PageStageTeardown {
	/// Hosts a stage in a window, shows a page on it, and lets the window and the stage go.
	static func freeAStageShowingAPage() {
		autoreleasepool {
			let tabID = BrowserCore.Tab.ID(rawValue: UUID(1))
			let page = NSView()
			let client = BrowserSurfaceClient(
				attach: { _, _ in },
				detach: { _ in },
				stage: { id, stage in
					if id == tabID {
						page.frame = stage.bounds
						stage.addSubview(page)
					} else {
						page.removeFromSuperview()
					}
				},
				hasFrame: { _ in true }
			)
			let controller = BrowserSurfaceStageController(client: client, waitsForFrame: false)
			let window = NSWindow(
				contentRect: .init(x: -10_000, y: -10_000, width: 400, height: 300),
				styleMask: [.titled],
				backing: .buffered,
				defer: false
			)
			window.isReleasedWhenClosed = false
			let host = NSHostingView(rootView: BrowserSurfaceStage(controller: controller))
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			controller.stage(tabID, isPresented: true)
			settle()
			window.contentView = nil
			window.close()
		}
		settle()
	}

	/// Sets the opacity of enough views that AppKit's table grows and rehashes every entry in it,
	/// reaching any freed view left there.
	static func growAppKitsTable() {
		let views: [NSView] = (0..<4_096).map { _ in NSView() }
		for view in views {
			view.alphaValue = 0.5
		}
		for view in views {
			view.alphaValue = 1
		}
	}

	private static func settle() {
		for _ in 0..<8 {
			RunLoop.main.run(until: .now.addingTimeInterval(0.025))
		}
	}
}
