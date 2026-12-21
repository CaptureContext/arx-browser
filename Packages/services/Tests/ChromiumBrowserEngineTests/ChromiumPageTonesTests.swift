import BrowserCore
import ChromiumEngine
import Foundation
import Testing

@testable import ChromiumBrowserEngine

/// DEV-1562: what a page's engine setting is for a configuration and what its site measured.
internal struct ChromiumPageTonesTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func configuration(
		isActive: Bool = true,
		lightens: Bool = false,
		appearanceIsDark: Bool = true
	) -> DarkPagesConfiguration {
		.init(
			isActive: isActive,
			lightensByDefault: lightens,
			offSites: [profile: ["figma.com"]],
			onSites: [profile: ["railway.com"]],
			lightSites: [profile: ["notes.example"]],
			appearanceIsDark: appearanceIsDark
		)
	}

	private func entries(_ tones: ChromiumPageTones) -> [String] {
		tones.sites.map { "\($0.tone.rawValue)\($0.site)" }
	}

	@Test
	internal func aPagesTonesListOriginalThenDarkThenLight() async throws {
		let dark = ChromiumPageTones(configuration(), profile: profile, measured: nil)
		#expect(dark.tone == .darken)
		#expect(entries(dark) == ["0figma.com", "1railway.com", "4notes.example"])

		// Light by default starts as the site draws itself, asking for its light theme.
		let light = ChromiumPageTones(configuration(isActive: false, lightens: true), profile: profile, measured: nil)
		#expect(light.tone == .keepLight)

		let original = ChromiumPageTones(configuration(isActive: false), profile: profile, measured: nil)
		#expect(original.tone == .original)

		// Another profile's sites aren't this page's.
		#expect(entries(.init(configuration(), profile: .init(rawValue: UUID()), measured: nil)).isEmpty)
	}

	@Test
	internal func aMeasuredSiteComesFirst() async throws {
		let kept = ChromiumPageTones(configuration(), profile: profile, measured: ("news.example", .keepDark))
		#expect(entries(kept) == ["3news.example", "0figma.com", "1railway.com", "4notes.example"])

		// Measured light under Dark: darkened over the dark rules the site has.
		let drawnLight = ChromiumPageTones(configuration(), profile: profile, measured: ("mail.google.com", .darkenDrawnLight))
		#expect(drawnLight.tone == .darken)
		#expect(entries(drawnLight) == ["5mail.google.com", "0figma.com", "1railway.com", "4notes.example"])

		let lightened = ChromiumPageTones(
			configuration(isActive: false, lightens: true), profile: profile, measured: ("night.example", .lighten)
		)
		#expect(entries(lightened).first == "2night.example")
	}

	/// An engine built before page tones: a site measured dark is an off site, only while that
	/// still gives it a dark color scheme.
	@Test
	internal func anOlderEngineLeavesADarkSiteAloneOnlyInDarkWindows() async throws {
		typealias DarkPages = ChromiumPageTones.DarkPages
		let unmeasured = DarkPages(configuration(), profile: profile, measured: nil)
		#expect(unmeasured.isEnabled)
		#expect(unmeasured.offSites == ["figma.com", "+railway.com"])

		let kept = DarkPages(configuration(), profile: profile, measured: ("news.example", .keepDark))
		#expect(kept.offSites == ["news.example", "figma.com", "+railway.com"])

		// Light windows, the look Dark: an off site would get a light color scheme.
		let lightWindows = DarkPages(configuration(appearanceIsDark: false), profile: profile, measured: ("news.example", .keepDark))
		#expect(lightWindows == unmeasured)

		// Nothing else can be said to it.
		for treatment: PageTreatment in [.darken, .darkenDrawnLight, .lighten, .keepLight, .original] {
			#expect(DarkPages(configuration(), profile: profile, measured: ("news.example", treatment)) == unmeasured)
		}
	}

	/// A site measured light under Light or Original wasn't asked for its dark theme, so the
	/// reading doesn't darken it over its dark rules once its tone turns Dark.
	@Test
	internal func aLightReadingIsForgottenWhenItsSiteBecomesDark() async throws {
		let drawn: [String: DrawnTone] = [
			"mail.google.com": .light, "news.example": .dark, "figma.com": .light, "railway.com": .light,
			"notes.example": .light,
		]
		let forget = { (previous: DarkPagesConfiguration, next: DarkPagesConfiguration) in
			ChromiumPageTones.lightReadingsToForget(among: drawn, profile: profile, from: previous, to: next)
		}

		// Light to Dark, as System does at dusk: sites that follow the default are measured again.
		// figma.com stays Original, railway.com was Dark already and notes.example stays Light.
		#expect(forget(configuration(isActive: false, lightens: true), configuration()) == ["mail.google.com"])
		#expect(forget(configuration(isActive: false), configuration()) == ["mail.google.com"])

		// Nothing changes for a site that was Dark before, or isn't Dark after.
		#expect(forget(configuration(), configuration(appearanceIsDark: false)).isEmpty)
		#expect(forget(configuration(), configuration(isActive: false, lightens: true)).isEmpty)

		// Another profile's sites follow their own lists: none of these is Dark there by a list.
		let other: Profile.ID = .init(rawValue: UUID())
		let elsewhere = ChromiumPageTones.lightReadingsToForget(
			among: drawn, profile: other, from: configuration(isActive: false), to: configuration()
		)
		#expect(elsewhere == ["mail.google.com", "figma.com", "railway.com", "notes.example"])
	}

	@Test
	internal func everyTreatmentHasItsEngineTone() async throws {
		let tones: [PageTreatment: ChromiumPageTone] = [
			.original: .original, .darken: .darken, .lighten: .lighten, .keepDark: .keepDark, .keepLight: .keepLight,
			.darkenDrawnLight: .darkenDrawnLight,
		]
		for (treatment, tone) in tones {
			#expect(ChromiumPageTones.tone(treatment) == tone)
		}
		#expect(ChromiumPageTone.allValues == [0, 1, 2, 3, 4, 5])
	}
}

extension ChromiumPageTone {
	fileprivate static let allValues: [Int32] = [original, darken, lighten, keepDark, keepLight, darkenDrawnLight].map(\.rawValue)
}
