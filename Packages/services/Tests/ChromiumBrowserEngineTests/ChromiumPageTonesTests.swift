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
		for treatment: PageTreatment in [.darken, .lighten, .keepLight, .original] {
			#expect(DarkPages(configuration(), profile: profile, measured: ("news.example", treatment)) == unmeasured)
		}
	}

	@Test
	internal func everyTreatmentHasItsEngineTone() async throws {
		let tones: [PageTreatment: ChromiumPageTone] = [
			.original: .original, .darken: .darken, .lighten: .lighten, .keepDark: .keepDark, .keepLight: .keepLight,
		]
		for (treatment, tone) in tones {
			#expect(ChromiumPageTones.tone(treatment) == tone)
		}
		#expect(ChromiumPageTone.allValues == [0, 1, 2, 3, 4])
	}
}

extension ChromiumPageTone {
	fileprivate static let allValues: [Int32] = [original, darken, lighten, keepDark, keepLight].map(\.rawValue)
}
