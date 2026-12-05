import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import Foundation
import _ComposableArchitecture

// MARK: - Pages with no window (DEV-866)

extension BrowserAutomation {
	/// `setViewport`: gives a loaded tab that isn't shown a viewport, or with none ends it. Runs
	/// once the request is approved under the client's policy, as other tab changes do.
	internal func setViewport(
		_ id: UUID,
		command: AutomationCommand,
		state: inout State
	) -> Effect<Action> {
		let tabID = BrowserCore.Tab.ID(rawValue: command.targetID)
		guard let pending = state.automation.pending[id] else { return .none }
		guard let tab = state.workspace.tabs[id: tabID]
		else { return finish(id, result: .failure(.staleTarget), state: &state) }
		guard let snapshot = pending.snapshots[tabID], !snapshot.navigation.isUnloaded
		else { return finish(id, result: .failure(.notLoaded), state: &state) }

		if command.viewport != nil {
			// The window a shown tab is in decides its size.
			guard !state.tabsOnScreen.contains(tabID)
			else { return finish(id, result: .failure(.notInteractable), state: &state) }
			guard !state.automationViewportLimitReached(in: tab.profileID, besides: tabID)
			else { return finish(id, result: .failure(.limitExceeded), state: &state) }
		}

		state.automation.pending[id]?.executing = true
		let hadViewport = state.automation.viewports[tabID] != nil
		return .run { [control, browserCapture] send in
			guard await control.authorize(id) else {
				await send(.automation(.event(.finished(id, .failure(.denied)))))
				return
			}
			guard await browserCapture.viewportIsAvailable() else {
				await send(.automation(.event(.finished(id, .failure(.unsupported)))))
				return
			}

			let result: AutomationResult
			do {
				let applied = try await browserCapture.setViewport(tabID, command.viewport)
				await send(.automation(.event(.viewportChanged(tabID, applied))))
				result = .command(.init(
					operationID: command.operationID,
					status: command.viewport == nil && !hadViewport ? .alreadyCommitted : .committed,
					targetID: command.targetID,
					viewport: applied
				))
			} catch let failure as PageViewportFailure {
				result = .failure(failure.automationFailure)
			} catch is CancellationError {
				result = .failure(.cancelled)
			} catch {
				result = .failure(.engineFailed)
			}
			await send(.automation(.event(.finished(id, result))))
		}
		.cancellable(id: id)
	}

	/// Gives the page `openTab` just opened its viewport, before it's added to the space.
	/// Throws the failure the request ends with; the caller closes the page then.
	internal static func applyViewport(
		_ viewport: PageViewport,
		to tabID: BrowserCore.Tab.ID,
		capture: BrowserCaptureClient,
		send: Send<Action>
	) async throws {
		guard await capture.viewportIsAvailable() else { throw AutomationFailure.unsupported }
		do {
			let applied = try await capture.setViewport(tabID, viewport)
			await send(.automation(.event(.viewportChanged(tabID, applied))))
		} catch let failure as PageViewportFailure {
			throw failure.automationFailure
		}
	}
}

extension AppFeature.State {
	/// Whether the profile already has as many viewports as it may, not counting `tabID`'s own.
	internal func automationViewportLimitReached(
		in profileID: Profile.ID,
		besides tabID: BrowserCore.Tab.ID? = nil
	) -> Bool {
		let count = automation.viewports.keys.count { id in
			id != tabID && workspace.tabs[id: id]?.profileID == profileID
		}
		return count >= PageViewport.maximumPerProfile
	}

	/// Each tab's viewport joins its inventory item while the engine still has it: a page the
	/// engine ended one for itself (DevTools opened, the page closed or crashed) has none.
	internal func automationTabViewports(_ items: [AutomationInventoryItem]) -> [AutomationInventoryItem] {
		guard !automation.viewports.isEmpty else { return items }

		@Dependency(\.browserCapture.viewport)
		var dependency

		let engineViewport = dependency
		return items.map { item in
			let tabID = BrowserCore.Tab.ID(rawValue: item.id)
			guard item.kind == .tab, automation.viewports[tabID] != nil else { return item }

			var item = item
			item.viewport = MainActor.assumeIsolated { engineViewport(tabID) }
			return item
		}
	}
}

extension Reducer where State == AppFeature.State, Action == AppFeature.Action {
	/// Ends the viewport of a tab that's shown, where the window decides its size, and forgets
	/// that of a tab that closed (DEV-866). The engine ends a shown page's viewport itself; asking
	/// it too keeps the two in step whichever comes first.
	internal func endingShownViewports() -> some Reducer<State, Action> {
		self
			.onChange(of: { $0.tabsOnScreen }, reduce: { state, previous, current in
				let shown = current.subtracting(previous).filter { state.automation.viewports[$0] != nil }
				guard !shown.isEmpty else { return .none }

				@Dependency(\.browserCapture)
				var capture

				for id in shown { state.automation.viewports[id] = nil }
				return .run { _ in
					for id in shown { _ = try? await capture.setViewport(id, nil) }
				}
			})
			// Background tabs keep theirs while they last (DEV-867).
			.onChange(of: { $0.automation.viewports.isEmpty ? [] : $0.automationTabIDs }, reduce: { state, previous, current in
				for id in previous.subtracting(current) { state.automation.viewports[id] = nil }
				return .none
			})
	}
}
