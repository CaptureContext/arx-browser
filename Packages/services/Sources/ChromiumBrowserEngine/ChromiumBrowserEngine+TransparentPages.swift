import BrowserCore
import ChromiumEngine
import ElementPicker

/// Transparent pages (DEV-1505) on Chromium pages. Blink paints every background color fainter,
/// by a factor of its own alpha (`translucent_backgrounds_overlay.py`), which the engine turns on
/// for `ARX_TRANSPARENT_PAGES` itself; the app gives each page a transparent base color, so the
/// faint root shows the page card behind it. Only on an engine that scales backgrounds: without
/// it, a page whose root paints nothing would show the window with nothing over it.
///
/// Round 3 (Max, 14 Dec 2026): a site whose page look is Dark or Light stays opaque (the app
/// lists them in `DarkPagesConfiguration.opaqueSites`). Its Boost
/// sheet sets `--arx-transparent-mode: off`, so Blink fades nothing there, and its page gets its
/// base color back as it shows the site, so a site that paints no background of its own isn't
/// see-through either. The blur behind faint bars and floating boxes is `--arx-transparent-blur`
/// in the same sheet, on every site, while Settings turns it on.
extension ChromiumBrowserEngine {
	/// Whether pages are transparent: the flag is on and the engine scales backgrounds and can
	/// clear a page's base color.
	internal var transparentPagesAreActive: Bool {
		transparentPagesAreOn && runtime.supportsTransparentBackgrounds && runtime.hasTranslucentBackgrounds
	}

	/// What every page of `profile` takes beside its Boosts: the sites kept opaque and the blur.
	internal func transparentPageStyle(for profile: Profile.ID) -> BoostStyles.Page {
		.init(opaqueSites: Set(darkPages.opaqueSites(for: profile)), blur: transparentPageBlur)
	}

	/// Whether the tab's page shows its site opaque: a page look of Dark or Light.
	internal func showsOpaque(_ id: Tab.ID) -> Bool {
		guard
			let profile = pageProfiles[id],
			let host = chromiumPage(id)?.navigation.url?.host()
		else { return false }

		return BoostStyles.covers(host, sites: transparentPageStyle(for: profile).opaqueSites)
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
