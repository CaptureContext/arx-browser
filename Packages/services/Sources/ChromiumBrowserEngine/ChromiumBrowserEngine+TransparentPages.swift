import BrowserCore
import ChromiumEngine
import ElementPicker

/// Transparent pages (DEV-1505) on Chromium pages. Blink paints every background color fainter,
/// by a factor of its own alpha (`translucent_backgrounds_overlay.py`), which the engine turns on
/// for `ARX_TRANSPARENT_PAGES` itself; the app gives each page a transparent base color, so the
/// faint root shows the page card behind it. Only on an engine that scales backgrounds: without
/// it, a page whose root paints nothing would show the window with nothing over it.
///
/// Since 23 Dec 2026 only a site whose Transparency is On (`DarkPagesConfiguration.transparentSites`),
/// or a subdomain of one, is transparent. Every other page's Boost sheet sets
/// `--arx-transparent-mode: off`, so Blink fades nothing there, and its page keeps its base
/// color, so a site that paints no background of its own isn't see-through either. The blur
/// behind faint bars and floating boxes is `--arx-transparent-blur` in the same sheet.
///
/// Round 6 (Max, 15 Dec 2026): "disable transparent pages automatically in fullscreen since there
/// is no bg behind". A page whose window is in full screen (`opaquePages`) is opaque on every
/// site the same way, with ``BoostStyles/Page/isOpaque``, and transparent again as it leaves.
extension ChromiumBrowserEngine {
	/// Whether pages are transparent: the flag is on and the engine scales backgrounds and can
	/// clear a page's base color.
	internal var transparentPagesAreActive: Bool {
		transparentPagesAreOn && runtime.supportsTransparentBackgrounds && runtime.hasTranslucentBackgrounds
	}

	/// What the tab's page takes beside its profile's Boosts: the sites kept opaque, the blur, and
	/// the profile's sites whose Transparency is On, the only ones transparent (23 Dec 2026), none
	/// while its window is in full screen. Every other page is opaque.
	internal func transparentPageStyle(for id: Tab.ID, profile: Profile.ID) -> BoostStyles.Page {
		let fullScreen = opaquePages.contains(id)
		return .init(
			opaqueSites: Set(darkPages.opaqueSites(for: profile)),
			blur: transparentPageBlur,
			isOpaque: true,
			transparentSites: fullScreen ? [] : Set(darkPages.transparentSites(for: profile))
		)
	}

	/// Whether the tab's page shows opaque: unless its site's Transparency, or its closest parent
	/// domain's, is On, and its window isn't in full screen. A subdomain kept opaque under a
	/// transparent site is opaque, as its sheet has it.
	internal func showsOpaque(_ id: Tab.ID) -> Bool {
		guard
			!opaquePages.contains(id),
			let profile = pageProfiles[id],
			let host = chromiumPage(id)?.navigation.url?.host()
		else { return true }

		var choices: [String: SitePageTransparency] = [:]
		for site in darkPages.transparentSites(for: profile) { choices[site.lowercased()] = .on }
		for site in darkPages.opaqueSites(for: profile) { choices[site.lowercased()] = .off }
		return !SitePageTransparency.effective(for: host, in: choices).isOn
	}

	/// Sets the tabs whose pages show opaque on every site, their window in full screen: the pages
	/// that came in or left take their sheet and base color now, without a reload.
	public func setOpaquePages(_ ids: Set<Tab.ID>) {
		guard ids != opaquePages else { return }

		let changed = ids.symmetricDifference(opaquePages)
		opaquePages = ids
		guard transparentPagesAreActive else { return }

		for id in changed { transparentPageStyleChanged(on: id) }
	}

	/// One page's sheet, base color and next documents follow its style.
	private func transparentPageStyleChanged(on id: Tab.ID) {
		guard let page = chromiumPage(id), !page.isPrivate, let profile = pageProfiles[id] else { return }

		let boosts = boostsStore?.boosts(for: profile) ?? [:]
		let style = transparentPageStyle(for: id, profile: profile)
		setDocumentStartScripts(on: id)
		applyTransparentBackground(to: id)
		Task { @MainActor [runtime] in await runtime.applyBoosts(boosts, page: style, on: page) }
	}

	/// Gives the tab's page no base color while transparent pages are on, unless its site is kept
	/// opaque; asked again as the page shows each document.
	internal func applyTransparentBackground(to id: Tab.ID) {
		guard transparentPagesAreActive, let page = chromiumPage(id) else { return }

		let transparent = !showsOpaque(id)
		guard transparentBackgrounds[id] != transparent else { return }

		transparentBackgrounds[id] = transparent
		runtime.setTransparentBackground(transparent, on: page)
	}

	/// Sets the blur behind faint bars and floating boxes, nil for none, on every page now and as
	/// each document starts.
	public func setTransparentPageBlur(_ radius: Double?) {
		let radius = radius.flatMap { $0 > 0 ? min($0, BoostStyles.maximumBlur) : nil }
		guard radius != transparentPageBlur else { return }

		transparentPageBlur = radius
		transparentPageStylesChanged()
	}

	/// The sites kept opaque or the blur changed: every page's sheet, base color and next
	/// documents follow.
	internal func transparentPageStylesChanged() {
		guard transparentPagesAreActive else { return }

		var profiles: Set<Profile.ID> = []
		for id in openPageIDs {
			if let profile = pageProfiles[id] { profiles.insert(profile) }
		}
		for profile in profiles { boostsChanged(profile) }
	}
}
