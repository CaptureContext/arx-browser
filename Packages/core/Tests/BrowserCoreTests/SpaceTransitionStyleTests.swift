import BrowserCore
import Foundation
import Testing

/// DEV-1433: how the page area moves when a window's space changes.
internal struct SpaceTransitionStyleTests {
	/// Instant is today's behaviour, and preferences saved before the setting, or by a newer
	/// build with a style this one doesn't know, read as Instant.
	@Test
	internal func instantIsTheDefault() throws {
		#expect(BrowserPreferences().spaceTransition == .instant)
		#expect(BrowserPreferences().general.spaceTransition == .instant)
		let data = try JSONEncoder().encode(BrowserPreferences())
		var values = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		values["spaceTransition"] = nil
		let missing = try JSONDecoder().decode(BrowserPreferences.self, from: JSONSerialization.data(withJSONObject: values))
		#expect(missing.spaceTransition == .instant)
		values["spaceTransition"] = "cube"
		let unknown = try JSONDecoder().decode(BrowserPreferences.self, from: JSONSerialization.data(withJSONObject: values))
		#expect(unknown.spaceTransition == .instant)
	}

	@Test(arguments: SpaceTransitionStyle.allCases)
	internal func aStyleSurvivesSaving(style: SpaceTransitionStyle) throws {
		var preferences = BrowserPreferences()
		preferences.general.spaceTransition = style
		#expect(preferences.spaceTransition == style)
		let decoded = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(preferences))
		#expect(decoded.spaceTransition == style)
	}

	/// Agents choose it as one of its four names, and nothing else.
	@Test
	internal func agentsChooseAmongTheStyles() throws {
		let key: AutomationPreferenceKey = .spaceTransition
		#expect(key.schema == .choice(["instant", "scroll", "lightweight", "magnetic"]))
		#expect(key.value(in: BrowserPreferences()) == .string("instant"))
		let changed = try BrowserPreferences().applying([.init(key: key, value: .string("magnetic"))])
		#expect(changed.spaceTransition == .magnetic)
		#expect(key.value(in: changed) == .string("magnetic"))
		#expect(throws: (any Error).self) {
			try BrowserPreferences().applying([.init(key: key, value: .string("cube"))])
		}
	}
}
