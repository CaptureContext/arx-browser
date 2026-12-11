import AppKit
import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1442, DEV-1488: passkey sheets' exports sit outside the ABI table.
@Suite(.serialized)
@MainActor
internal struct ChromiumPasskeySheetTests {
	@Test
	internal func sheetsAreReadAndActedOn() async throws {
		let fixture = PasskeySheetFixture()
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		#expect(fixture.runtime.supportsPasskeySheets)

		var heard: [(UInt64, UInt64, Bool)] = []
		fixture.runtime.observePasskeySheets { page, token, isOpen in heard.append((page.identifier, token, isOpen)) }
		let handler = try #require(PasskeySheetFixture.handler)
		handler(PasskeySheetFixture.context, page.identifier, 3, true)
		handler(PasskeySheetFixture.context, 99, 4, true)
		#expect(heard.map(\.1) == [3])

		PasskeySheetFixture.json = """
		{"token":"18446744073709551615","revision":"2","step":"mechanisms","stage":"kMechanismSelection",\
		"site":"example.com","create":false,"title":"Choose how to sign in","description":"",\
		"details":[],"error":"","hint":"","busy":false,"accept":"","acceptEnabled":false,"cancel":"Cancel","back":"",\
		"mechanisms":[{"name":"Apple Passwords","detail":"","kind":"applePasswords"},\
		{"name":"Use a phone, tablet, or security key","detail":"","kind":"phone"}],\
		"priority":-1,"accounts":[],"qr":"","pin":null}
		"""
		let sheet = try #require(fixture.runtime.passkeySheet(on: page))
		#expect(sheet.token == UInt64.max)
		#expect(sheet.revision == 2)
		#expect(sheet.step == "mechanisms")
		#expect(sheet.mechanisms.map(\.kind) == ["applePasswords", "phone"])
		#expect(sheet.pin == nil)

		#expect(fixture.runtime.actOnPasskeySheet(on: page, token: 3, revision: 2, action: .chooseMechanism(1)))
		#expect(fixture.runtime.actOnPasskeySheet(
			on: page,
			token: 3,
			revision: 2,
			action: .enterPin("1234", confirmation: nil)
		))
		#expect(fixture.runtime.actOnPasskeySheet(on: page, token: 3, revision: 0, action: .cancel))
		#expect(!fixture.runtime.actOnPasskeySheet(on: page, token: 3, revision: 2, action: .chooseAccount(-1)))
		#expect(PasskeySheetFixture.actions.map(\.action) == [3, 5, 0])
		#expect(PasskeySheetFixture.actions.map(\.index) == [1, 0, 0])
		#expect(PasskeySheetFixture.actions.map(\.pin) == [nil, "1234", nil])

		fixture.runtime.setPasskeySource(.applePasswords)
		fixture.runtime.setPasskeySource(.chromium)
		#expect(PasskeySheetFixture.sources == [1, 2])

		fixture.runtime.observePasskeySheets(nil)
		#expect(PasskeySheetFixture.handler == nil)
	}

	@Test
	internal func aSheetFromAnOlderEngineDecodesWithDefaults() throws {
		let json = Data(#"{"token":"5","revision":"1","step":"message","title":"Something went wrong"}"#.utf8)
		let sheet = try JSONDecoder().decode(ChromiumPasskeySheet.self, from: json)
		#expect(sheet == .init(token: 5, revision: 1, step: "message", title: "Something went wrong"))
		#expect(!sheet.securityKey)
	}

	/// DEV-1504: the QR step says when a security key works there too.
	@Test
	internal func theQRStepSaysWhenASecurityKeyWorksToo() throws {
		let json = Data(#"{"token":"5","revision":"1","step":"phone","qr":"FIDO:/1","securityKey":true}"#.utf8)
		let sheet = try JSONDecoder().decode(ChromiumPasskeySheet.self, from: json)
		#expect(sheet.qr == "FIDO:/1")
		#expect(sheet.securityKey)
	}
}

@MainActor
private final class PasskeySheetFixture {
	fileprivate static var view: NSView = .init()
	fileprivate static var handler: ChromiumPasskeySheetHandler?
	fileprivate static var context: UnsafeMutableRawPointer?
	nonisolated(unsafe) fileprivate static var json: String = ""
	fileprivate static var actions: [(action: Int32, index: UInt32, pin: String?)] = []
	fileprivate static var sources: [Int32] = []
	fileprivate let runtime: ChromiumRuntime

	fileprivate init() {
		Self.handler = nil
		Self.context = nil
		Self.json = ""
		Self.actions = []
		Self.sources = []
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { PasskeySheetFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		runtime.optionalExports.passkeySheets = .init(
			setHandler: { handler, context in
				MainActor.assumeIsolated {
					PasskeySheetFixture.handler = handler
					PasskeySheetFixture.context = context
				}
			},
			copy: { _, buffer, capacity in PasskeySheetFixture.copy(buffer, capacity) },
			act: { _, _, _, action, index, pin, _ in
				let pin = pin.map { String(cString: $0) }
				MainActor.assumeIsolated { PasskeySheetFixture.actions.append((action, index, pin)) }
				return true
			},
			setSource: { source in
				MainActor.assumeIsolated { PasskeySheetFixture.sources.append(source) }
			}
		)
		runtime.didBecomeReady()
	}

	nonisolated fileprivate static func copy(
		_ buffer: UnsafeMutablePointer<CChar>?,
		_ capacity: Int
	) -> Int {
		let bytes = Array(json.utf8)
		if let buffer, capacity > bytes.count {
			for (index, byte) in bytes.enumerated() { buffer[index] = CChar(bitPattern: byte) }
			buffer[bytes.count] = 0
		}
		return bytes.count
	}
}
