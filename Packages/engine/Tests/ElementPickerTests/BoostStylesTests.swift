import Foundation
import JavaScriptCore
import Testing

@testable import ElementPicker

/// DEV-1555: a site's Boost is plain CSS the engines understand: each element override sets the
/// `--arx-transparent-factor` property (DEV-1556) for its selector, in a layer of its own.
@Suite
internal struct BoostStylesTests {
	@Test
	internal func aFactorReadsAsCSSWritesIt() {
		#expect(BoostStyles.factorText(0.6) == "0.6")
		#expect(BoostStyles.factorText(0.25) == "0.25")
		#expect(BoostStyles.factorText(0.333) == "0.33")
		#expect(BoostStyles.factorText(0.05) == "0.05")
		#expect(BoostStyles.factorText(0) == "0")
		#expect(BoostStyles.factorText(1) == "1")
		#expect(BoostStyles.factorText(3) == "1")
		#expect(BoostStyles.factorText(-1) == "0")
		#expect(BoostStyles.factorText(.nan) == "1")
	}

	@Test
	internal func eachOverrideIsARuleInTheLayer() {
		let elements: [Boost.ElementStyle] = [
			.init(selector: "aside.sidebar", transparentFactor: 0.6),
			.init(selector: ".empty"),
			.init(selector: "#top > nav", transparentFactor: 1),
		]
		let rules = BoostStyles.rules(elements)
		#expect(rules == [
			"aside.sidebar { --arx-transparent-factor: 0.6 !important; }",
			"#top > nav { --arx-transparent-factor: 1 !important; }",
		])
		#expect(BoostStyles.css(rules) == """
		arx-boosts {}
		@layer arx-boosts {
		aside.sidebar { --arx-transparent-factor: 0.6 !important; }
		#top > nav { --arx-transparent-factor: 1 !important; }
		}
		""")
	}

	@Test
	internal func aPageTakesItsParentDomainsRulesThenItsOwn() {
		let sites = BoostStyles.sites([
			"example.com": .init(site: "example.com", elements: [.init(selector: ".parent", transparentFactor: 0.2)]),
			"www.example.com": .init(site: "www.example.com", elements: [.init(selector: ".own", transparentFactor: 0.5)]),
			"empty.example": .init(site: "empty.example", elements: [.init(selector: ".none")]),
		])
		#expect(sites["empty.example"] == nil)
		#expect(BoostStyles.rules(for: "WWW.example.com", in: sites) == [
			".parent { --arx-transparent-factor: 0.2 !important; }",
			".own { --arx-transparent-factor: 0.5 !important; }",
		])
		#expect(BoostStyles.rules(for: "example.org", in: sites).isEmpty)
	}

	/// Round 3 (DEV-1505): a site kept opaque turns Arx's fading off before its own rules, and the
	/// blur, under every site, comes first and gives way to a site's own value.
	/// A page opaque everywhere, its window in full screen (DEV-1505 round 6), starts every site's
	/// rules with the opaque rule, before the blur.
	@Test
	internal func aPageOpaqueEverywhereKeepsEverySiteOpaque() {
		let sites = BoostStyles.sites([:], page: .init(blur: 20, isOpaque: true))
		#expect(sites[BoostStyles.everySite] == [BoostStyles.opaqueRule, BoostStyles.blurRule(20)])
		#expect(BoostStyles.rules(for: "railway.com", in: sites).first == BoostStyles.opaqueRule)
		#expect(BoostStyles.sites([:], page: .init(isOpaque: true))[BoostStyles.everySite] == [BoostStyles.opaqueRule])
		#expect(BoostStyles.sites([:], page: .init(blur: 20))[BoostStyles.everySite] == [BoostStyles.blurRule(20)])
	}

	/// Round 7: on a page opaque everywhere, a Transparent site and its subdomains take no opaque
	/// rule; on a page transparent anyway, the site isn't marked.
	@Test
	internal func aTransparentSiteWinsOverAPageOpaqueEverywhere() {
		let sites = BoostStyles.sites([:], page: .init(isOpaque: true, transparentSites: ["github.com"]))
		#expect(sites["github.com"] == [BoostStyles.transparentRule])
		#expect(BoostStyles.rules(for: "gist.github.com", in: sites) == [BoostStyles.transparentRule])
		#expect(BoostStyles.rules(for: "railway.com", in: sites) == [BoostStyles.opaqueRule])
		#expect(BoostStyles.sites([:], page: .init(transparentSites: ["github.com"]))["github.com"] == nil)
	}

	@Test
	internal func opaqueSitesAndTheBlurAreRulesOfTheSheet() {
		let sites = BoostStyles.sites(
			["railway.com": .init(site: "railway.com", elements: [.init(selector: ".sheet", transparentFactor: 0.8)], look: .dark)],
			page: .init(opaqueSites: ["railway.com", "Figma.com"], blur: 20)
		)
		#expect(sites["railway.com"] == [
			":root { --arx-transparent-mode: off !important; }",
			".sheet { --arx-transparent-factor: 0.8 !important; }",
		])
		#expect(sites["figma.com"] == [":root { --arx-transparent-mode: off !important; }"])
		#expect(sites[BoostStyles.everySite] == [":root { --arx-transparent-blur: 20px; }"])
		#expect(BoostStyles.rules(for: "www.figma.com", in: sites) == [
			":root { --arx-transparent-blur: 20px; }",
			":root { --arx-transparent-mode: off !important; }",
		])
		#expect(BoostStyles.rules(for: "news.example", in: sites) == [":root { --arx-transparent-blur: 20px; }"])
		#expect(BoostStyles.blurRule(500) == ":root { --arx-transparent-blur: 64px; }")
		#expect(BoostStyles.sites([:], page: .none).isEmpty)
		#expect(BoostStyles.covers("docs.railway.com", sites: ["railway.com"]))
		#expect(!BoostStyles.covers("railway.co", sites: ["railway.com"]))
	}

	/// A Boost that keeps only a page look or a Transparency isn't empty, and an older file reads
	/// without either.
	@Test
	internal func aLookAndATransparencyArePartOfTheBoost() throws {
		#expect(!Boost(site: "railway.com", look: .system).isEmpty)
		#expect(!Boost(site: "railway.com", transparency: .off).isEmpty)
		#expect(Boost(site: "railway.com").isEmpty)
		let old = try JSONDecoder().decode(Boost.self, from: Data(#"{"site":"example.com","elements":[]}"#.utf8))
		#expect(old.look == nil)
		#expect(old.transparency == nil)
	}

	/// DEV-1562: the looks older builds wrote read as the look and Transparency that keep the
	/// site as it was. Dark was dark and opaque; Transparent was transparent and dark with
	/// Arx's dark windows.
	@Test
	internal func anOlderLookReadsAsItsLookAndTransparency() throws {
		let pairs: [(String, Boost.Look?, Boost.Transparency?)] = [
			("dark", .dark, .off),
			("transparent", .system, .on),
			// Never shipped, and nothing this build knows: no look, as from a newer Arx.
			("transparentDark", nil, nil),
			("sepia", nil, nil),
		]
		for (name, look, transparency) in pairs {
			let older = try JSONDecoder().decode(
				Boost.self,
				from: Data(#"{"site":"example.com","elements":[{"selector":".a","transparentFactor":0.4}],"look":"\#(name)"}"#.utf8)
			)
			#expect(older.look == look, "\(name)")
			#expect(older.transparency == transparency, "\(name)")
			#expect(older.elements == [.init(selector: ".a", transparentFactor: 0.4)], "\(name)")
		}
	}

	/// Every look and Transparency survives a save, each alone and together, under keys an older
	/// build doesn't read: it sees no look instead of failing on one it doesn't know.
	@Test
	internal func everyLookAndTransparencyReadsBack() throws {
		#expect(Boost.Look.allCases.map(\.rawValue) == ["dark", "light", "system"])
		#expect(Boost.Transparency.allCases.map(\.rawValue) == ["on", "off"])
		for look in Boost.Look.allCases.map(Optional.some) + [nil] {
			for transparency in Boost.Transparency.allCases.map(Optional.some) + [nil] {
				let boost = Boost(site: "example.com", elements: [.init(selector: ".a", transparentFactor: 0.4)], look: look, transparency: transparency)
				let saved = try JSONEncoder().encode(boost)
				#expect(try JSONDecoder().decode(Boost.self, from: saved) == boost)

				let object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
				#expect(object["look"] == nil)
				#expect(object["tone"] as? String == look?.rawValue)
				#expect(object["transparency"] as? String == transparency?.rawValue)
			}
		}

		// The new keys win over an older one left in the file, and a value from a newer Arx is none.
		let both = try JSONDecoder().decode(
			Boost.self,
			from: Data(#"{"site":"example.com","elements":[],"look":"dark","tone":"light","transparency":"sideways"}"#.utf8)
		)
		#expect(both.look == .light)
		#expect(both.transparency == nil)
	}

	/// A file written today reads after later Boost pieces add fields, and the other way round.
	@Test
	internal func aBoostDecodesWithFieldsItDoesntKnow() throws {
		let json = #"{"site":"example.com","elements":[{"selector":".a","transparentFactor":0.4,"color":"red"}],"fonts":{}}"#
		let boost = try JSONDecoder().decode(Boost.self, from: Data(json.utf8))
		#expect(boost == .init(site: "example.com", elements: [.init(selector: ".a", transparentFactor: 0.4)]))
	}

	@Test
	internal func theScriptsAreValid() throws {
		let boosts: [String: Boost] = ["example.com": .init(site: "example.com", elements: [.init(selector: ".a", transparentFactor: 0.4)])]
		// Outside a page there's no document: the scripts do nothing.
		let context = try #require(JSContext())
		context.evaluateScript("var document = null;")
		context.evaluateScript(BoostStyles.documentStartScript(boosts: boosts))
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
		context.evaluateScript("(async () => {\n\(BoostStyles.updateScript(boosts: boosts))\n})")
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
	}
}
