import BrowserCore
import Foundation
import Testing

internal struct EngineSwapTests {
	private static let first: Tab.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
	private static let second: Tab.ID = .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)

	private static func url(_ string: String) throws -> URL {
		try #require(URL(string: string))
	}

	// MARK: - Pins

	@Test
	internal func aTabWithoutAPinLeavesTheChoiceToTheList() throws {
		let pins = TabEnginePins()
		#expect(pins.opensInWebKit(try Self.url("https://netflix.com"), tab: Self.first, webKitPagesEnabled: true) == nil)
	}

	@Test
	internal func aWebKitPinTakesEverySecureAddress() throws {
		var pins = TabEnginePins()
		pins.pin(Self.first, to: .webKit)

		#expect(pins.opensInWebKit(try Self.url("https://example.com/a"), tab: Self.first, webKitPagesEnabled: true) == true)
		#expect(pins.opensInWebKit(try Self.url("https://other.example/b"), tab: Self.first, webKitPagesEnabled: true) == true)

		// WebKit takes only secure pages: an http one shows in Chromium, pin or not.
		#expect(pins.opensInWebKit(try Self.url("http://example.com"), tab: Self.first, webKitPagesEnabled: true) == false)

		// With WebKit pages off, nothing shows in WebKit.
		#expect(pins.opensInWebKit(try Self.url("https://example.com"), tab: Self.first, webKitPagesEnabled: false) == false)
	}

	@Test
	internal func aChromiumPinKeepsTheTabInChromium() throws {
		var pins = TabEnginePins()
		pins.pin(Self.first, to: .chromium)
		#expect(pins.opensInWebKit(try Self.url("https://netflix.com"), tab: Self.first, webKitPagesEnabled: true) == false)
	}

	@Test
	internal func aPinHoldsOnlyItsOwnTab() throws {
		var pins = TabEnginePins()
		pins.pin(Self.first, to: .webKit)

		#expect(pins[Self.first] == .webKit)
		#expect(pins[Self.second] == nil)
		#expect(pins.opensInWebKit(try Self.url("https://example.com"), tab: Self.second, webKitPagesEnabled: true) == nil)

		pins.unpin(Self.first)
		#expect(pins[Self.first] == nil)
		#expect(pins.engines.isEmpty)
	}

	// MARK: - Target

	@Test
	internal func aChromiumPageSwapsToWebKitWhenItCan() throws {
		let url = try Self.url("https://example.com")
		#expect(EngineSwap.target(from: .chromium, url: url, webKitPagesEnabled: true) == .success(.webKit))
		#expect(EngineSwap.target(from: .chromium, url: url, webKitPagesEnabled: false) == .failure(.webKitPagesOff))
		#expect(
			EngineSwap.target(from: .chromium, url: try Self.url("http://example.com"), webKitPagesEnabled: true)
				== .failure(.notSecure)
		)
	}

	@Test
	internal func aWebKitPageAlwaysSwapsBackToChromium() throws {
		let url = try Self.url("https://example.com")
		#expect(EngineSwap.target(from: .webKit, url: url, webKitPagesEnabled: true) == .success(.chromium))
		#expect(EngineSwap.target(from: .webKit, url: url, webKitPagesEnabled: false) == .success(.chromium))
	}

	@Test
	internal func aTabWithNoWebPageOrAnUnloadedOneDoesNotSwap() throws {
		#expect(EngineSwap.target(from: .chromium, url: nil, webKitPagesEnabled: true) == .failure(.noPage))
		#expect(
			EngineSwap.target(from: .chromium, url: try Self.url("arx://settings"), webKitPagesEnabled: true)
				== .failure(.noPage)
		)
		#expect(
			EngineSwap.target(
				from: .chromium,
				url: try Self.url("https://example.com"),
				isUnloaded: true,
				webKitPagesEnabled: true
			) == .failure(.unloaded)
		)
	}

	// MARK: - Scroll

	@Test
	internal func readsTheScrollPositionFromTheScriptsResult() {
		#expect(EngineSwap.ScrollPosition(json: #"{"x":0,"y":1840.5}"#) == .init(x: 0, y: 1840.5))
		#expect(EngineSwap.ScrollPosition(json: #"{"x":-4,"y":12}"#) == .init(x: 0, y: 12))
		#expect(EngineSwap.ScrollPosition(json: #"{"x":"a","y":12}"#) == nil)
		#expect(EngineSwap.ScrollPosition(json: "null") == nil)
		#expect(EngineSwap.ScrollPosition(json: "") == nil)
	}

	@Test
	internal func theOriginHasNothingToCarry() {
		#expect(EngineSwap.ScrollPosition(x: 0, y: 0).isOrigin)
		#expect(!EngineSwap.ScrollPosition(x: 0, y: 1).isOrigin)
	}

	@Test
	internal func theApplyScriptScrollsInstantlyToThePosition() {
		let script = EngineSwap.applyScrollScript(.init(x: 10, y: 2400))
		#expect(script.contains("left: 10.0, top: 2400.0"))
		#expect(script.contains("behavior: 'instant'"))
		#expect(script.contains("return"))

		// A position that isn't finite never reaches the page as `nan` or `inf`.
		let broken = EngineSwap.applyScrollScript(.init(x: .nan, y: .infinity))
		#expect(broken.contains("left: 0.0, top: 0.0"))
	}
}
