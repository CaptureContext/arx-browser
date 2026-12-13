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
