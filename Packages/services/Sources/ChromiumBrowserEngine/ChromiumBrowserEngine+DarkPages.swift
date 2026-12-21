import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import Foundation

/// Page tones (DEV-1020, DEV-1562): Blink's forced darkening for sites that aren't dark, and its
/// lightening for sites that aren't light.
///
/// The engine keeps one configuration. A page gets it as it's created, before its first site
/// loads: the default for new pages starts their blank document in the default tone, and the
/// page's own setting carries its profile's sites, the ones left as they draw themselves and the
/// ones with a tone of their own. A change goes to every open page.
///
/// A page already in its tone is left alone (DEV-1562). The engine measures how each toned page
/// draws itself (``PageToneScript``), in the page's translation world, after its document
/// commits, when it finishes loading, when its colors change and a little later for a theme a
/// script applies late. A page measured dark under Dark, or light under Light, keeps its color
/// scheme and loses the forcing. The answer is remembered for the site, so its next page starts
/// that way.
///
/// A page measured light under Dark is darkened for certain. Before anyone has looked, Blink
/// leaves a document alone when `prefers-color-scheme: dark` rules apply in it, taking them for
/// a dark theme, so a real one never shows through the darkening for a moment (DEV-1077). Some
/// sites have a few such rules and draw light all the same: Gmail has two, for an icon and for
/// spelling marks. Once such a page is measured light with its dark scheme applied, its site
/// gets ``ChromiumPageTone/darkenDrawnLight``, which keeps the darkening over those rules. A
/// light reading taken before the site's tone was Dark doesn't count, and is forgotten when
/// the tone becomes Dark.
///
/// An engine built before page tones has only dark pages: Light and already light pages need
/// the newer one, and an already dark page is left alone only while Arx's windows are dark,
/// because leaving it alone there also gives it Arx's own color scheme.
extension ChromiumBrowserEngine {
	/// One page's measurement: the document and site it is for, and what settled.
	internal struct PageToneState {
		internal var document: UInt64
		internal var site: String?
		internal var tracker: DrawnToneTracker
	}

	/// Kept on an engine without dark pages too: transparent pages read the page looks and
	/// Website appearance from it (DEV-1505 round 7).
	internal func setDarkPages(_ configuration: DarkPagesConfiguration) {
		guard configuration != darkPages else { return }

		let previous = Self.defaultTreatment(darkPages)
		forgetLightReadings(ofSitesBecomingDarkIn: configuration)
		darkPages = configuration
		if runtime.supportsDarkPages {
			let treatment = Self.defaultTreatment(configuration)
			if treatment != previous {
				if runtime.supportsPageTones {
					runtime.setDefaultPageTone(Self.tone(treatment))
				} else {
					runtime.setDefaultDarkPages(enabled: treatment == .darken)
				}
			}
			for id in openPageIDs {
				applyDarkPages(to: id)
				measurePageTone(of: id, after: [.milliseconds(50)])
			}
		}
		// A site left as it draws itself is Original, which transparent pages keep opaque
		// (DEV-1505 round 3).
		transparentPageStylesChanged()
	}

	/// Gives the tab's page the current configuration with its profile's sites, and what its
	/// own site measured.
	internal func applyDarkPages(to id: Tab.ID) {
		guard
			runtime.supportsDarkPages,
			let page = chromiumPage(id),
			let profile = pageProfiles[id]
		else { return }

		let measured = measuredTreatment(of: id, profile: profile)
		if runtime.supportsPageTones {
			let tones = ChromiumPageTones(darkPages, profile: profile, measured: measured)
			runtime.setPageTones(page, tone: tones.tone, sites: tones.sites)
		} else {
			let settings = ChromiumPageTones.DarkPages(darkPages, profile: profile, measured: measured)
			runtime.setDarkPages(page, enabled: settings.isEnabled, offSites: settings.offSites)
		}
	}

	/// Before `configuration` replaces the current one: a site measured light while its dark
	/// theme wasn't asked for says nothing about how it draws with that theme, so its reading is
	/// forgotten when its tone becomes Dark, and it is measured again. Only a page measured
	/// light under Dark is darkened over its own dark rules.
	private func forgetLightReadings(ofSitesBecomingDarkIn configuration: DarkPagesConfiguration) {
		for (profile, drawn) in drawnTones {
			let stale = ChromiumPageTones.lightReadingsToForget(
				among: drawn,
				profile: profile,
				from: darkPages,
				to: configuration
			)
			for site in stale { drawnTones[profile]?[site] = nil }
		}
		for (id, state) in pageTones where state.tracker.tone == .light {
			guard
				let site = state.site,
				let profile = pageProfiles[id],
				!ChromiumPageTones.lightReadingsToForget(
					among: [site: .light],
					profile: profile,
					from: darkPages,
					to: configuration
				).isEmpty
			else { continue }

			pageTones[id]?.tracker = .init()
		}
	}

	private static func defaultTreatment(_ configuration: DarkPagesConfiguration) -> PageTreatment {
		ChromiumPageTones.defaultTreatment(configuration)
	}

	private static func tone(_ treatment: PageTreatment) -> ChromiumPageTone {
		ChromiumPageTones.tone(treatment)
	}

	/// The treatment the page's own site measured, when it isn't what its tone gets unmeasured.
	private func measuredTreatment(
		of id: Tab.ID,
		profile: Profile.ID
	) -> (site: String, treatment: PageTreatment)? {
		guard
			let state = pageTones[id],
			let site = state.site,
			let drawn = state.tracker.tone,
			let url = chromiumPage(id)?.navigation.url
		else { return nil }

		let tone = darkPages.tone(of: url, in: profile)
		let treatment = tone.treatment(drawn: drawn)
		return treatment == tone.treatment(drawn: nil) ? nil : (site, treatment)
	}

	// MARK: - Measuring (DEV-1562)

	/// A page's current entry changed, or started or finished loading: a new document starts
	/// from what its site last measured, and the page is measured as it loads and again after it
	/// settles.
	internal func pageToneNavigated(_ id: Tab.ID) {
		guard
			runtime.supportsDarkPages,
			let profile = pageProfiles[id],
			let navigation = chromiumPage(id)?.navigation
		else { return }

		let site = navigation.url.flatMap(KeptLoadedSite.site(of:))
		let previous = pageTones[id]
		if previous?.document != navigation.document || previous?.site != site {
			let remembered = site.flatMap { drawnTones[profile]?[$0] }
			pageTones[id] = .init(document: navigation.document, site: site, tracker: .init(tone: remembered))
			if remembered != nil || previous?.tracker.tone != nil { applyDarkPages(to: id) }
		}
		measurePageTone(
			of: id,
			after: navigation.isLoading ? [.milliseconds(250), .milliseconds(900)] : [.milliseconds(50), .milliseconds(1_200), .milliseconds(3_000)]
		)
	}

	/// The page's colors changed alone, which a theme applied late does.
	internal func pageToneColorsChanged(_ id: Tab.ID) {
		measurePageTone(of: id, after: [.milliseconds(150), .milliseconds(1_000)])
	}

	internal func forgetPageTone(_ id: Tab.ID) {
		pageToneMeasurements.removeValue(forKey: id)?.cancel()
		pageTones[id] = nil
	}

	/// Measures the page after each wait in turn, in place of any measuring already planned.
	internal func measurePageTone(
		of id: Tab.ID,
		after waits: [Duration]
	) {
		pageToneMeasurements.removeValue(forKey: id)?.cancel()
		guard runtime.supportsDarkPages, runtime.supportsTranslationScripts, isToned(id) else { return }

		pageToneMeasurements[id] = Task { @MainActor [weak self] in
			for wait in waits {
				try? await Task.sleep(for: wait)
				guard !Task.isCancelled, let self else { return }

				await self.readPageTone(of: id)
			}
		}
	}

	/// Whether the page's site has a tone, so how it draws itself matters.
	private func isToned(_ id: Tab.ID) -> Bool {
		guard
			let profile = pageProfiles[id],
			let page = chromiumPage(id),
			!page.navigation.isUnloaded,
			let url = page.navigation.url
		else { return false }

		return darkPages.tone(of: url, in: profile) != .original
	}

	private func readPageTone(of id: Tab.ID) async {
		guard isToned(id), let page = chromiumPage(id), let profile = pageProfiles[id] else { return }

		let document = page.navigation.document
		let value = try? await runtime.evaluateTranslationScript(
			page,
			source: "return (\(PageToneScript.measure))();",
			maximumBytes: 512,
			timeoutMilliseconds: 2_000
		)
		guard
			case let .json(text) = value,
			let reading = PageToneScript.reading(json: text),
			chromiumPage(id) === page,
			var state = pageTones[id],
			state.document == document
		else { return }

		guard state.tracker.read(reading) else { return }

		pageTones[id] = state
		if let site = state.site, let tone = state.tracker.tone {
			drawnTones[profile, default: [:]][site] = tone
		}
		applyDarkPages(to: id)
	}
}

/// What one page's engine setting is for a configuration (DEV-1562): its tone and its sites'.
internal struct ChromiumPageTones {
	/// What a page's own site measured, when that changes its treatment.
	internal typealias Measured = (site: String, treatment: PageTreatment)

	internal var tone: ChromiumPageTone
	internal var sites: [(site: String, tone: ChromiumPageTone)]

	/// The first entry that matches a page's site decides: what was measured, then Original,
	/// then the sites with a tone of their own, as `DarkPagesConfiguration.tone(of:in:)` reads.
	internal init(
		_ configuration: DarkPagesConfiguration,
		profile: Profile.ID,
		measured: Measured?
	) {
		var sites: [(site: String, tone: ChromiumPageTone)] = []
		if let measured { sites.append((measured.site, Self.tone(measured.treatment))) }
		sites += configuration.offSites(for: profile).map { ($0, .original) }
		sites += configuration.onSites(for: profile).map { ($0, Self.tone(PageTone.dark.treatment(drawn: nil))) }
		sites += configuration.lightSites(for: profile).map { ($0, Self.tone(PageTone.light.treatment(drawn: nil))) }
		self.tone = Self.tone(Self.defaultTreatment(configuration))
		self.sites = sites
	}

	/// The sites of `drawn` whose light reading stops counting when `previous` gives way to
	/// `configuration`: the ones whose tone wasn't Dark and now is. Their reading was taken
	/// with a light color scheme, or the system's, and a site with a real dark theme draws
	/// dark once it is asked for it.
	internal static func lightReadingsToForget(
		among drawn: [String: DrawnTone],
		profile: Profile.ID,
		from previous: DarkPagesConfiguration,
		to configuration: DarkPagesConfiguration
	) -> Set<String> {
		let sites = drawn.filter { site, tone in
			guard tone == .light, let url = URL(string: "https://\(site)") else { return false }

			return previous.tone(of: url, in: profile) != .dark && configuration.tone(of: url, in: profile) == .dark
		}
		return Set(sites.keys)
	}

	/// What every site without a tone of its own gets before anything is measured.
	internal static func defaultTreatment(_ configuration: DarkPagesConfiguration) -> PageTreatment {
		let tone: PageTone = configuration.isActive ? .dark : configuration.lightensByDefault ? .light : .original
		return tone.treatment(drawn: nil)
	}

	internal static func tone(_ treatment: PageTreatment) -> ChromiumPageTone {
		switch treatment {
		case .original: .original
		case .darken: .darken
		case .darkenDrawnLight: .darkenDrawnLight
		case .lighten: .lighten
		case .keepDark: .keepDark
		case .keepLight: .keepLight
		}
	}

	/// The same for an engine built before page tones, which has dark pages alone.
	internal struct DarkPages: Equatable {
		internal var isEnabled: Bool
		internal var offSites: [String]

		/// Sites a page look keeps dark go in the off list with a "+" (DEV-1505 round 3), which
		/// an engine older still reads as an off site no host matches. A site measured dark is
		/// left alone as an off site, but only while Arx's windows are dark: an off site gets
		/// the color scheme of Arx's appearance, and a site that follows the scheme would turn
		/// light, be measured light and be darkened again. Light sites, and sites measured
		/// light, are beyond this engine.
		internal init(
			_ configuration: DarkPagesConfiguration,
			profile: Profile.ID,
			measured: Measured?
		) {
			var offSites = configuration.offSites(for: profile)
			if let measured, measured.treatment == .keepDark, configuration.appearanceIsDark {
				offSites.insert(measured.site, at: 0)
			}
			self.isEnabled = configuration.isActive
			self.offSites = offSites + configuration.onSites(for: profile).map { "+" + $0 }
		}
	}
}
