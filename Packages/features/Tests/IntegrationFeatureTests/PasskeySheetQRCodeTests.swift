import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import SwiftUI
import Testing
import _ComposableArchitecture

@testable import AppFeature

/// The passkey sheet's QR code step (Max, DEV-1487): Safari's title and text, and the code across
/// the sheet's width.
@MainActor
internal struct PasskeySheetQRCodeTests {
	private static func phone(
		site: String = "google.com",
		isCreating: Bool = false,
		acceptsSecurityKey: Bool = false
	) -> BrowserPasskeySheet {
		.init(
			token: 7,
			step: .phone,
			stage: "kCableV2QRCode",
			site: site,
			isCreating: isCreating,
			title: "Use a phone or tablet to sign in to google.com",
			message: "Scan this QR code with the camera on the device that has the passkey for google.com",
			cancelTitle: "Cancel",
			phoneCode: "FIDO:/" + String(repeating: "0123456789", count: 13),
			acceptsSecurityKey: acceptsSecurityKey
		)
	}

	@Test
	internal func theQRCodeStepSpeaksAsSafari() throws {
		let signIn = try #require(PasskeySheetView.scanWords(Self.phone()))
		#expect(signIn.title == String.localized(.appUI.passkeySheet.scanTitle))
		#expect(signIn.text == String.localized(.appUI.passkeySheet.scanToSignIn("google.com")))
		#expect(signIn.text.contains("google.com"))

		let save = try #require(PasskeySheetView.scanWords(Self.phone(isCreating: true)))
		#expect(save.text == String.localized(.appUI.passkeySheet.scanToSave("google.com")))

		// Chromium's own words where the engine named no site, and on every other step.
		#expect(PasskeySheetView.scanWords(Self.phone(site: "")) == nil)
		var mechanisms = Self.phone()
		mechanisms.step = .mechanisms
		#expect(PasskeySheetView.scanWords(mechanisms) == nil)
	}

	/// Renders the step in light and dark for review when `ARX_DESIGN_SNAPSHOTS` names a folder.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
	internal func rendersTheQRCodeStep() throws {
		var choose = Self.phone()
		choose.step = .mechanisms
		choose.title = "Use a saved passkey for google.com"
		choose.message = ""
		choose.mechanisms = [
			.init(name: "Apple Passwords", detail: "", kind: .applePasswords),
			.init(name: "Use a phone, tablet, or security key", detail: "", kind: .phone),
		]
		for dark in [false, true] {
			for (name, sheet) in [("qr", Self.phone()), ("qr-security-key", Self.phone(acceptsSecurityKey: true)), ("choose", choose)] {
				let store = Store(initialState: PasskeySheetPrompt.State(windowID: UUID(), tabID: .init(rawValue: UUID()), sheet: sheet)) {
					PasskeySheetPrompt()
				}
				try Self.write(PasskeySheetView(store: store), dark: dark, name: "passkey-\(name)-\(dark ? "dark" : "light").png")
			}
		}
		// The dark-mode alternative that keeps the code dark on light (DEV-1503).
		let store = Store(initialState: PasskeySheetPrompt.State(windowID: UUID(), tabID: .init(rawValue: UUID()), sheet: Self.phone())) {
			PasskeySheetPrompt()
		}
		try Self.write(
			PasskeySheetView(store: store).environment(\.qrCodeCardPalette, .darkModules),
			dark: true,
			name: "passkey-qr-dark-alternative-dark-modules.png"
		)
	}

	private static func write(_ view: some View, dark: Bool, name: String) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view.fixedSize())
		host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		let size = host.fittingSize
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.appearance = host.appearance
		window.contentView = host
		for _ in 0 ..< 8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: name))
		window.close()
	}
}
