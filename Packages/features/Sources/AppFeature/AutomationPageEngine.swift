import BrowserAutomationClient
import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

// MARK: - An agent switches a site's engine (DEV-1373)

extension BrowserAutomation {
	/// `setPageEngine`: lists the tab's site for WebKit or takes it off Settings › Advanced ›
	/// WebKit's list, and shows the tab's page in that engine, as the site menu's Open in WebKit
	/// does. The site's other tabs follow the list as they next navigate. Runs once the request is
	/// approved under the client's policy, as other browser admin changes do.
	internal func setPageEngine(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let tabID = BrowserCore.Tab.ID(rawValue: command.targetID)
		guard let engine = command.engine, let pending = state.automation.pending[id]
		else { return finish(id, result: .failure(.invalidRequest), state: &state) }
		guard state.workspace.tabs[id: tabID] != nil
		else { return finish(id, result: .failure(.staleTarget), state: &state) }
		guard let snapshot = pending.snapshots[tabID], !snapshot.navigation.isUnloaded
		else { return finish(id, result: .failure(.notLoaded), state: &state) }

		// WebKit pages are on in Settings, and WebKit takes only secure sites, or this Mac's own.
		guard state.settings.webKitPages.isEnabled
		else { return finish(id, result: .failure(.disabled), state: &state) }
		guard let url = snapshot.navigation.url, WebKitPagePreferences.isSecure(url)
		else { return finish(id, result: .failure(.unsupported), state: &state) }

		state.automation.pending[id]?.executing = true
		let preferences = state.settings.$webKitPages
		let fairPlayOrigins = state.fairPlayOrigins
		let current = snapshot.navigation.engine
		return .run { [control, pageEngines] send in
			guard await control.authorize(id) else {
				await send(.automation(.event(.finished(id, .failure(.denied)))))
				return
			}

			// The same change the site menu makes: a FairPlay site's choice is Settings' Protected
			// media too (DEV-1144), and a site that stays WebKit's in any other way comes off the list.
			preferences.withLock { preferences in
				if FairPlayInChromium.origin(of: url) != nil {
					preferences.protectedMedia = engine == .webKit ? .webKitPage : .fairPlayInTab
				}
				if engine == .webKit {
					preferences.add(url)
				} else if preferences
					.keepingInChromium(preferences.bridgedOrigins(fairPlayOrigins.sorted()))
					.opensInWebKit(url)
				{
					preferences.remove(url)
				}
			}
			guard current != engine else {
				let result = AutomationCommandResult(
					operationID: command.operationID,
					status: .alreadyCommitted,
					targetID: command.targetID
				)
				await send(.automation(.event(.finished(id, .command(result)))))
				return
			}

			// The page's before-unload may keep it where it is, as it does for the site menu.
			let moved = await pageEngines.move(tabID, engine, nil)
			let result: AutomationResult = moved
			? .command(.init(operationID: command.operationID, status: .acceptedLoading, targetID: command.targetID))
			: .failure(.cancelled)
			await send(.automation(.event(.finished(id, result))))
		}
		.cancellable(id: id)
	}
}
