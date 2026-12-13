import AppKit
import BrowserCore
import BrowserEngineClient
import ElementPicker

/// Hide Element on WebKit pages (DEV-1019): the same picker as Chromium's, saving to the same
/// per-profile store, so a site moved to WebKit keeps what was hidden on it and its site menu
/// lists it.
extension PageEngineRouter {
	internal func routeHideElement(_ client: inout BrowserEngineClient) {
		let chromium = client
		client.elementHidingIsAvailable = { [self] in
			chromium.elementHidingIsAvailable() || pages.hiddenElements != nil
		}
		client.hiddenElements = { [self] id in
			guard engine(id) == .webKit else { return await chromium.hiddenElements(id) }
			guard let store = pages.hiddenElements, let page = pages.page(id), !page.isPrivate else { return nil }
			return BrowserHiddenElements(lines: store.lines(for: page.profileID))
		}
		client.showHiddenElement = { [self] id, filter in
			guard engine(id) == .webKit else { return chromium.showHiddenElement(id, filter) }
			guard let store = pages.hiddenElements, let page = pages.page(id) else { return false }
			return store.remove(filter, from: page.profileID)
		}
		client.hideElements = { [self] id, accent, cursor in
			guard engine(id) == .webKit else { return chromium.hideElements(id, accent, cursor) }
			return AsyncStream { continuation in
				guard
					let store = pages.hiddenElements,
					let page = pages.page(id),
					page.canPickElements
				else {
					continuation.yield(.unavailable)
					continuation.finish()
					return
				}

				let style = ElementPicker.Style.hiding(accent: accent, zoom: page.zoom)
				let profile = page.profileID
				let task = Task { @MainActor in
					let opened = await ElementPicker.hideElements(
						on: page,
						style: style,
						cursor: cursor(),
						save: { store.add($0, to: profile) },
						events: { continuation.yield(BrowserElementHidingEvent($0)) }
					)
					if !opened { continuation.yield(.unavailable) }
					continuation.finish()
				}
				continuation.onTermination = { _ in task.cancel() }
			}
		}
		client.elementHidingCommand = { [self] id, command in
			guard engine(id) == .webKit else { return chromium.elementHidingCommand(id, command) }
			guard let page = pages.page(id) else { return false }
			return ElementPicker.send(command.picker, over: page.webView)
		}

		// Boosts (DEV-1555): the same per-profile store, so a site moved to WebKit keeps them.
		client.boostsAreAvailable = { [self] id in
			guard engine(id) == .webKit else { return chromium.boostsAreAvailable(id) }
			guard pages.boosts != nil, let page = pages.page(id) else { return false }
			return page.isTransparent && page.canPickElements
		}
		client.boostElements = { [self] id in
			guard engine(id) == .webKit else { return chromium.boostElements(id) }
			guard
				let store = pages.boosts,
				let page = pages.page(id),
				!page.isPrivate,
				let site = page.webView.url.flatMap(ElementPicker.site(of:))
			else { return nil }

			return store.elements(for: page.profileID, site: site).map {
				.init(site: $0.site, selector: $0.element.selector, transparentFactor: $0.element.transparentFactor)
			}
		}
		client.setBoostTransparency = { [self] id, site, selector, factor in
			guard engine(id) == .webKit else { return chromium.setBoostTransparency(id, site, selector, factor) }
			guard let store = pages.boosts, let page = pages.page(id) else { return false }
			return factor == nil
				? store.remove(selector: selector, site: site, from: page.profileID)
				: store.setTransparentFactor(factor, selector: selector, site: site, in: page.profileID)
		}
	}
}
