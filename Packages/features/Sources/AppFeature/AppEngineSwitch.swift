import BrowserCore
import Foundation

// MARK: - Switch Engine (ARX_ENGINE_HOT_SWAP)

extension AppFeature.State {
	/// Every window's site menu follows the engine switch, so its WebKit key swaps the tab and its
	/// command context offers Switch Engine; windows opened later get it too.
	internal mutating func publishEngineSwitch() {
		let swaps = engineSwitchEnabled
		if main.siteMenu.swapsTabEngines != swaps { main.siteMenu.swapsTabEngines = swaps }
		for id in windows.ids where windows[id: id]?.siteMenu.swapsTabEngines != swaps {
			windows[id: id]?.siteMenu.swapsTabEngines = swaps
		}
		for id in floatingSiteMenus.ids where floatingSiteMenus[id: id]?.siteMenu.swapsTabEngines != swaps {
			floatingSiteMenus[id: id]?.siteMenu.swapsTabEngines = swaps
		}
	}

	/// The tab Switch Engine moves from `target`, a window's pane or a Little Arx, and the engine
	/// it moves to: nil without the switch, with WebKit pages off, for a Peek, a chat, a page that
	/// isn't on the web or one WebKit can't take.
	internal func engineSwitch(for target: AppFeature.CommandTarget) -> (tabID: BrowserCore.Tab.ID, engine: PageEngine)? {
		guard
			engineSwitchEnabled,
			settings.webKitPages.isEnabled,
			case .window = target,
			let item = hideElementPage(for: target)?.item,
			let tab = item.tab,
			!tab.isChat
		else { return nil }

		let navigation = item.navigation
		let url = navigation.url ?? workspace.tabs[id: tab.id]?.restoration.url
		guard case let .success(engine) = EngineSwap.target(
			from: navigation.engine,
			url: url,
			isUnloaded: navigation.isUnloaded,
			webKitPagesEnabled: true
		) else { return nil }

		return (tab.id, engine)
	}
}
