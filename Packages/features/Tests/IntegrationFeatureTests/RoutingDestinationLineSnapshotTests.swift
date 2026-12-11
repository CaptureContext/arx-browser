import AppKit
import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing
import _ComposableArchitecture

@testable import SettingsFeature

/// Link routes' `↳ Otherwise` and `↳ Open in` lines beside Little Arx's three menus (DEV-1523): the
/// label stays on one line and the menus move under it when the row is narrow. Renders English,
/// German and Spanish labels, wide and narrow, for review when `ARX_DESIGN_SNAPSHOTS` names a
/// folder.
@MainActor
@Suite(.renderTurn, .dependencies, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct RoutingDestinationLineSnapshotTests {
	private static func id(_ number: Int) -> UUID {
		UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
	}

	@Test
	internal func rendersTheFallbackLine() throws {
		let work: Profile = .init(id: .init(rawValue: Self.id(1)), name: "Work")
		let organization: BrowserOrganization = .init(
			profiles: [work],
			spaces: [.init(id: .init(rawValue: Self.id(2)), profileID: work.id, name: "Mail")]
		)
		// Test fixtures: the catalog's en, de and es words for Otherwise.
		let labels: [(String, String)] = [("en", "Otherwise"), ("de", "Andernfalls"), ("es", "En los demás casos")]
		// Little Arx asking (two menus) and Little Arx in a profile (three).
		let destinations: [(String, RoutingDestination)] = [
			("ask", .init(scope: .ask, mode: .littleArx)),
			("profile", .init(scope: .profile(work.id), mode: .littleArx)),
		]
		for (language, label) in labels {
			for (kind, destination) in destinations {
				for width in [CGFloat(640), 420] {
					let view = RoutingDestinationLine(label: Text(verbatim: label)) {
						RoutingDestinationPicker(organization: organization, destination: destination) { _ in }
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 10)
					.frame(width: width)
					.background(.background)
					try Self.write(view, name: "routing-otherwise-\(kind)-\(language)-\(Int(width)).png")
				}
			}
		}
	}

	private static func write(_ view: some View, name: String) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view.fixedSize(horizontal: false, vertical: true))
		host.appearance = NSAppearance(named: .darkAqua)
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
