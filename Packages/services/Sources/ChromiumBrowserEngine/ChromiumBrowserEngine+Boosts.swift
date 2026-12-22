import BoostsStore
import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import ElementPicker

/// Boosts on Chromium pages (DEV-1555): each page gets its profile's Boost sheet with its other
/// document-start scripts, so a picked element's factor holds as a document loads, and a change
/// goes to every page of the profile, and to the document it shows now, at once. Only while
/// transparent pages are active: today a Boost sets only background factors, which Blink's
/// translucency rule reads. Private pages take none: their script only keeps them opaque.
extension ChromiumBrowserEngine {
	/// Keeps the profiles' Boosts in `store` and applies them to every page.
	public func keepBoosts(_ store: BoostsStore) {
		boostsStore = store
		boostsObservation = store.observe { [weak self] profile in
			self?.boostsChanged(profile)
		}
		for id in openPageIDs { setDocumentStartScripts(on: id) }
	}

	/// Whether the tab's page takes Boost background factors.
	internal func boostsAreAvailable(on id: Tab.ID) -> Bool {
		guard
			boostsStore != nil,
			transparentPagesAreActive,
			let page = chromiumPage(id),
			!page.isPrivate
		else { return false }

		return page.navigation.url.flatMap(ElementPicker.site(of:)) != nil
	}

	/// The tab's page's Boost sheet as a document-start script, if its profile has Boosts.
	internal func boostScript(
		for id: Tab.ID,
		page: ChromiumPage
	) -> String? {
		guard transparentPagesAreActive else { return nil }
		guard
			let store = boostsStore,
			let profile = pageProfiles[id],
			!page.isPrivate
		else {
			// A private page, or one without Boosts, is opaque: Blink fades nothing on it.
			return BoostStyles.documentStartScript(boosts: [:], page: .init(isOpaque: true))
		}

		let boosts = store.boosts(for: profile)
		let style = transparentPageStyle(for: id, profile: profile)
		return boosts.isEmpty && style == .none ? nil : BoostStyles.documentStartScript(boosts: boosts, page: style)
	}

	/// The element overrides that apply on the tab's site.
	internal func boostElements(on id: Tab.ID) -> [BrowserBoostElement]? {
		guard
			let store = boostsStore,
			let profile = pageProfiles[id],
			let site = chromiumPage(id)?.navigation.url.flatMap(ElementPicker.site(of:))
		else { return nil }

		return store.elements(for: profile, site: site).map {
			.init(site: $0.site, selector: $0.element.selector, transparentFactor: $0.element.transparentFactor)
		}
	}

	/// Sets or takes away a background factor in the tab's profile.
	internal func setBoostTransparency(
		on id: Tab.ID,
		site: String,
		selector: String,
		factor: Double?
	) -> Bool {
		guard let store = boostsStore, let profile = pageProfiles[id] else { return false }

		return factor == nil
			? store.remove(selector: selector, site: site, from: profile)
			: store.setTransparentFactor(factor, selector: selector, site: site, in: profile)
	}

	/// The profile's Boosts changed: its pages get them as each document starts, and now, with
	/// the sites kept opaque, the blur and each page's base color (DEV-1505 round 3).
	internal func boostsChanged(_ profile: Profile.ID) {
		guard transparentPagesAreActive else { return }

		let boosts = boostsStore?.boosts(for: profile) ?? [:]
		for id in openPageIDs where pageProfiles[id] == profile {
			guard let page = chromiumPage(id), !page.isPrivate else { continue }

			let style = transparentPageStyle(for: id, profile: profile)
			setDocumentStartScripts(on: id)
			applyTransparentBackground(to: id)
			Task { @MainActor [runtime] in await runtime.applyBoosts(boosts, page: style, on: page) }
		}
	}
}
