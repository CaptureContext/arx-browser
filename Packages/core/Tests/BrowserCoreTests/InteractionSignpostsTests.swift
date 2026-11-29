import BrowserCore
import Foundation
import Testing

internal struct InteractionSignpostsTests {
	private enum App {
		case windows(Element)
		case ui(UI)
		case quit
	}

	private enum Element {
		case element(id: UUID, action: Window)
	}

	private enum Window {
		case ui(UI)
	}

	private enum UI {
		case command(BrowserCommand, String)
		case selectTab(UUID)
		case focus
	}

	@Test
	func anActionIsNamedByItsCasesWithoutItsPayload() {
		let action: App = .windows(.element(id: UUID(), action: .ui(.command(.newTab, "window"))))

		#expect(InteractionSignposts.actionName(action) == "windows.ui.command.newTab")
		#expect(InteractionSignposts.actionName(App.ui(.selectTab(UUID()))) == "ui.selectTab")
		#expect(InteractionSignposts.actionName(App.ui(.focus)) == "ui.focus")
		#expect(InteractionSignposts.actionName(App.quit) == "quit")
	}

	@Test
	func aNameStopsAtItsDepth() {
		let action: App = .windows(.element(id: UUID(), action: .ui(.command(.newTab, "window"))))

		#expect(InteractionSignposts.actionName(action, depth: 2) == "windows.ui")
	}

	@Test
	func reducingReturnsWhatItsBodyReturns() {
		#expect(InteractionSignposts.reducing(App.quit) { 42 } == 42)
	}
}
