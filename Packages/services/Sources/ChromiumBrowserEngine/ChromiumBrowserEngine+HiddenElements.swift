import BrowserCore
import ChromiumEngine
import ElementPicker
import HiddenElementsStore

/// Hide Element's hidden elements on Chromium pages (DEV-1019).
///
/// Each page gets its profile's lines as its document-start script, so a hidden element never
/// shows as a document loads; a change goes to every page of the profile, and to the document it
/// shows now, at once. An engine built before document-start scripts gets the sheet into each
/// document once it has committed instead. Private pages hide nothing.
///
/// Before Arx kept the lines itself they were lines of uBlock Origin's My filters. The first page
/// of each profile brings them over, once, and takes them out of My filters, so showing an
/// element again in Arx shows it.
extension ChromiumBrowserEngine {
	/// Keeps the profiles' hidden elements in `store` and applies them to every page.
	public func keepHiddenElements(_ store: HiddenElementsStore) {
		hiddenElementsStore = store
		hiddenElementsObservation = store.observe { [weak self] profile in
			self?.hiddenElementsChanged(profile)
		}
		for id in openPageIDs { setHiddenElements(on: id) }
	}

	/// Gives the tab's page its profile's lines as its document-start script, and brings the
	/// profile's My filters lines over the first time.
	internal func setHiddenElements(on id: Tab.ID) {
		guard let page = chromiumPage(id) else { return }

		if let profile = pageProfiles[id], page.isPrivate {
			hiddenElementsStore?.setPrivate(profile)
			boostsStore?.setPrivate(profile)
		}
		setDocumentStartScripts(on: id)
		if let profile = pageProfiles[id], !page.isPrivate {
			convertMyFilters(of: profile, on: page)
		}
	}

	/// The tab's page's document-start scripts: its profile's hidden elements and Boosts
	/// (DEV-1555), unless it's private. Transparent pages need none on Chromium pages: Blink scales
	/// their backgrounds, reading the factors a Boost sets.
	internal func setDocumentStartScripts(on id: Tab.ID) {
		guard let page = chromiumPage(id) else { return }

		var scripts: [String] = []
		if let store = hiddenElementsStore, let profile = pageProfiles[id], !page.isPrivate {
			let sites = store.sites(for: profile)
			if !sites.isEmpty { scripts.append(HiddenElementStyles.documentStartScript(sites: sites)) }
		}
		if let script = boostScript(for: id, page: page) { scripts.append(script) }
		runtime.setDocumentStartScripts(scripts, on: page)
	}

	/// The profile's lines changed: its pages get them as each document starts, and now.
	internal func hiddenElementsChanged(_ profile: Profile.ID) {
		guard let store = hiddenElementsStore else { return }

		let sites = store.sites(for: profile)
		for id in openPageIDs where pageProfiles[id] == profile {
			guard let page = chromiumPage(id), !page.isPrivate else { continue }

			setDocumentStartScripts(on: id)
			Task { @MainActor [runtime] in await runtime.applyHiddenElements(sites, on: page) }
		}
	}

	/// A page showed another document. An engine without document-start scripts gets the sheet
	/// into it now.
	internal func hiddenElementsNavigated(_ id: Tab.ID) {
		guard
			!runtime.supportsDocumentStartScripts,
			let store = hiddenElementsStore,
			let page = chromiumPage(id),
			!page.isPrivate,
			let profile = pageProfiles[id]
		else { return }

		let sites = store.sites(for: profile)
		guard !sites.isEmpty else { return }

		Task { @MainActor [runtime] in await runtime.applyHiddenElements(sites, on: page) }
	}

	/// Brings the profile's hidden elements from uBlock Origin's My filters over, once, and takes
	/// each line that came out of My filters. Tried again on a later page while the engine can't
	/// read them, as while content blocking is off.
	private func convertMyFilters(
		of profile: Profile.ID,
		on page: ChromiumPage
	) {
		guard
			let store = hiddenElementsStore,
			!store.hasConvertedFromMyFilters(profile),
			runtime.supportsElementHiding,
			!convertingMyFilters.contains(profile)
		else { return }

		convertingMyFilters.insert(profile)
		Task { @MainActor [weak self, runtime] in
			defer { self?.convertingMyFilters.remove(profile) }
			guard let hidden = await runtime.hiddenElements(on: page) else { return }

			let lines = hidden.sites.keys.sorted().flatMap { hidden.sites[$0] ?? [] }
			let converted = store.convertFromMyFilters(lines, for: profile)
			// One at a time: uBlock reloads its filters for each, and lists the site again after.
			for line in converted {
				guard runtime.showHiddenElement(line, on: page) else { continue }
				for _ in 0 ..< 33 {
					try? await Task.sleep(for: .milliseconds(150))
					guard let listed = await runtime.hiddenElements(on: page) else { break }
					if !listed.sites.values.contains(where: { $0.contains(line) }) { break }
				}
			}
		}
	}
}
