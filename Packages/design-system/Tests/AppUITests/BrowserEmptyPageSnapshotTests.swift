import AppKit
@testable import AppUI
import BrowserCore
import SwiftUI
import Testing

/// Writes offscreen PNGs of a pane with no page (DEV-829): the Arx mark in the page card, in the
/// default and a strong chrome tint, and the Settings tiles with the Arx pane's mark beside
/// symbol tiles, light and dark, when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil)
)
internal struct BrowserEmptyPageSnapshotTests {
	@Test(arguments: [false, true])
	internal func emptyPage(dark: Bool) throws {
		let view = VStack(spacing: 16) {
			page(tint: .default)
			page(tint: .init(hue: 150, intensity: 0.35))
			HStack(spacing: 12) {
				ArxGlyphTile(glyph: .arxMark, tint: .blue, side: 22)
				ArxGlyphTile(glyph: .symbol("gearshape.fill"), tint: .gray, side: 22)
				ArxGlyphTile(glyph: .symbol("sparkles"), tint: .purple, side: 22)
				ArxHeaderBarIcon(glyph: .arxMark, tint: .blue)
				ArxHeaderBarIcon(systemImage: "gearshape.fill", tint: .gray)
			}
		}
		.environment(\.sidebarIsStatic, true)
		.padding(16)
		.background { BrowserChromeBackground(textured: true) }
		.fixedSize()

		try write(view, dark: dark, name: "empty-page-\(dark ? "dark" : "light").png")
	}

	/// A private window beside an ordinary dark one (25 Nov 2026): near-black chrome, and with the
	/// sidebar hidden, the page edge to edge under the eyeglasses badge.
	@Test
	internal func privateWindow() throws {
		let view = HStack(spacing: 16) {
			ForEach([false, true], id: \.self) { isPrivate in
				VStack(spacing: 16) {
					page(tint: .default)
						.padding(8)
						.background { BrowserChromeBackground(textured: true) }
					ZStack {
						BrowserPageGround()
						BrowserEmptyPage()
					}
					.frame(width: 560, height: 320)
					.overlay(alignment: .topLeading) {
						if isPrivate { PrivateWindowBadge() }
					}
				}
				.appearanceOverride(isPrivate ? .privateWindow : .init(theme: .dark))
				.environment(\.browserChromeIsPrivate, isPrivate)
			}
		}
		.environment(\.sidebarIsStatic, true)
		.padding(16)
		.background(.black)
		.fixedSize()

		try write(view, dark: true, name: "private-window.png")
	}

	/// The Library button while downloads run (DEV-1391): the Library's icon, then the downloads
	/// button's water at 3 %, 60 %, size unknown, paused, and full with a check, held still.
	/// Under them, a row's ring: running, size unknown, paused, just finished, and plain.
	@Test(arguments: [false, true])
	internal func downloadWater(dark: Bool) throws {
		let summaries: [SidebarDownloadActivity.Summary] = [
			.init(activeCount: 1, fraction: 0.03),
			.init(activeCount: 1, fraction: 0.6),
			.init(activeCount: 1, fraction: nil),
			.init(activeCount: 1, pausedCount: 1, fraction: 0.4),
		]
		let faces: [SidebarDownloadFace] = summaries.compactMap { .init(summary: $0, showsCompletion: false) }
			+ [.init(summary: .init(), showsCompletion: true)].compactMap { $0 }
		let rings: [DownloadRowRing] = [
			.init(fraction: 0.6, mood: .running, badge: nil),
			.init(fraction: 0.35, mood: .paused, badge: .pause),
			.init(fraction: 1, mood: .complete, badge: .check),
		]
		let view = VStack(alignment: .leading, spacing: 16) {
			HStack(spacing: 18) {
				Image(systemName: "archivebox")
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(BrowserTheme.secondary)
					.frame(width: 24, height: 24)
				ForEach(faces.indices, id: \.self) { index in
					SidebarDownloadFaceView(
						face: faces[index],
						stillFrame: .init(
							level: faces[index].level,
							amplitude: faces[index].mood == .running ? 1.2 : 0.3,
							phase: Double(index) * 1.7,
							bubbles: faces[index].mood == .running ? 1 : 0,
							time: 2 + Double(index),
							opacity: 1,
							reduceMotion: false
						)
					)
					.frame(width: 24, height: 24)
				}
			}
			HStack(spacing: 18) {
				ForEach(rings.indices, id: \.self) { index in
					DownloadRowRingView(ring: rings[index])
						.overlay {
							Image(systemName: "doc.zipper")
								.resizable()
								.scaledToFit()
								.frame(width: 15, height: 15)
						}
						.frame(width: 24, height: 24)
				}
				Image(systemName: "doc.zipper")
					.resizable()
					.scaledToFit()
					.frame(width: 24, height: 24)
			}
		}
		.padding(16)
		.background { BrowserChromeBackground(textured: true) }
		.fixedSize()

		try write(view, dark: dark, name: "download-water-\(dark ? "dark" : "light").png")
	}

	/// DEV-1263: the three longest tips with the default keys, held still, each in its full box,
	/// so a tip too long for it shows clipped.
	@Test(arguments: [false, true])
	internal func longestHints(dark: Bool) throws {
		let texts: [String] = EmptyPageHints.texts(bindings: [])
		let longest: [String] = Array(texts.sorted { $0.count > $1.count }.prefix(3))
		let view = VStack(spacing: 16) {
			ForEach(longest.indices, id: \.self) { index in
				EmptyPageRollingHint(texts: longest, time: 0, cursor: .init(index: index, since: 0))
					.environment(\.emptyPageIsMoving, false)
					.border(.red.opacity(0.4))
			}
		}
		.padding(16)
		.background(BrowserTheme.page)
		.fixedSize()

		try write(view, dark: dark, name: "longest-hints-\(dark ? "dark" : "light").png")
	}

	private func page(tint: ChromeTint) -> some View {
		// As the app's viewer lays it out: the page's ground, which a see-through card thins.
		ZStack {
			BrowserPageGround()
			BrowserEmptyPage()
		}
		.frame(width: 560, height: 320)
		.browserPageCard()
		.environment(\.browserChromeTint, tint)
	}

	private func write(
		_ view: some View,
		dark: Bool,
		name: String
	) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view)
		host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		host.frame = .init(origin: .zero, size: host.fittingSize)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.appearance = host.appearance
		window.contentView = host
		for _ in 0..<6 {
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
