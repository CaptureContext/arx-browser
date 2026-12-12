import AppKit
import AppUI
import BrowserCore
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature
@testable import OnboardingFeature

@Suite(.dependencies)
@MainActor
internal struct OnboardingCheckWindowTests {
	@Test(arguments: [1120, 1280, 1440, 1920])
	internal func panelFitsBesideTheGuideOnEitherDisplay(width: Int) {
		let screen = NSRect(
			x: -width,
			y: 37,
			width: width,
			height: 840
		)
		let layout = OnboardingCheckLayout(
			screen: screen,
			guide: .init(
				x: -width,
				y: 62,
				width: 1200,
				height: 790
			)
		)
		#expect(screen.contains(layout.guide))
		#expect(screen.contains(layout.inspector))
		#expect(layout.guide.width >= 760)
		#expect(layout.inspector.width >= 296)
		#expect(layout.guide.maxX < layout.inspector.minX)
		#expect(OnboardingCheckLayout(screen: screen, guide: layout.guide).inspector == layout.inspector)
	}

	@Test
	internal func keyboardChangesOnlyTheCheckProfile() async throws {
		let session = OnboardingCheckSession(delay: .zero)
		let guide = session.guide
		for _ in guide.steps.prefix(while: { $0 != .search }) {
			await guide.send(.ui(.skip)).finish()
		}
		try #require(guide.step == .search)
		let page = OnboardingView(store: guide, preferences: session.settings) {
			session.settings.organization
		}
		#expect(session.settings.engine == nil)
		let down = try #require(NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: "",
			charactersIgnoringModifiers: "",
			isARepeat: false,
			keyCode: 125
		))
		#expect(page.handleKey(down))
		#expect(session.settings.engine == .duckDuckGo)
		#expect(page.selectedEngine == .duckDuckGo)
		#expect(OnboardingCheckSession(delay: .zero).settings.engine == nil)
	}
}

@MainActor
@Suite(.renderTurn, .dependencies, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct OnboardingCheckInspectorSnapshots {
	/// Exercise the real check window without ordering it on screen. This catches
	/// missing bundle artwork and stalled completion that isolated page renders miss.
	@Test
	internal func essentialsFromWelcomeThroughImport() async throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let session = withDependencies {
			$0.uuid = .incrementing

			// Category updates are throttled against wall time.
			$0.date = .init { .now }
			$0.continuousClock = ContinuousClock()
		} operation: {
			OnboardingCheckSession(delay: .milliseconds(445))
		}
		let guide = session.guide
		let view = OnboardingView(store: guide, preferences: session.settings) {
			session.settings.organization
		}
		.environment(\.isOnboardingCheck, true)
		let host = OnboardingWindow.hostingView(for: view)
		let window = OnboardingWindow(size: .init(width: 1200, height: 800))
		window.setFrameOrigin(.init(x: -10_000, y: -10_000))
		window.appearance = NSAppearance(named: .darkAqua)
		window.contentView = host
		defer { window.close() }

		// In an offscreen window SwiftUI may not mount the next page until the
		// next layout pass. Wait on the store before timing a visual transition.
		func waitUntil(_ condition: () -> Bool) async throws {
			for _ in 0..<240 {
				if condition() { return }
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(50))
			}
		}

		func capture(_ name: String) throws {
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: directory.appending(path: "essentials-\(name)-wide-dark.png"))
		}

		// Let the first layout and its appearance task run before timing the welcome.
		host.layoutSubtreeIfNeeded()
		try await Task.sleep(for: .milliseconds(120))
		try await Task.sleep(for: .seconds(3.9))
		try capture("welcome")
		guide.send(.page(.welcome(.ui(.getStarted))))
		try await waitUntil { guide.page.iCloud?.phase == .ready }
		try #require(guide.page.iCloud?.phase == .ready)
		guide.send(.page(.iCloud(.ui(.chooseCategories))))
		try #require(guide.page.iCloud?.phase == .choosing)
		await guide.send(.page(.iCloud(.ui(.sync)))).finish()
		try await waitUntil { guide.page.migration?.preview != nil }
		try #require(guide.page.migration?.selectedSource?.name == "Arc")
		try #require(guide.page.migration?.canImport == true)
		#expect(!guide.canGoBack)
		try await Task.sleep(for: .milliseconds(650))
		try capture("folders")
		guide.send(.page(.migration(.ui(.bring))))
		try await waitUntil {
			guide.page.migration?.phase != .importing || (guide.page.migration?.progress?.completedCategories ?? 0) >= 2
		}
		try #require(guide.page.migration?.phase == .importing)
		try #require((guide.page.migration?.progress?.completedCategories ?? 0) >= 2)
		try await Task.sleep(for: .milliseconds(225))
		try capture("progress")
		try await waitUntil { guide.step == .appearance }
		try #require(guide.step == .appearance)
		#expect(!guide.canGoBack)
		#expect(guide.receipt?.browser == "Arc")
		#expect(guide.receipt?.rows.reduce(0) { $0 + $1.count } == session.store.importedCount)
		guide.send(.ui(.continueSetup))
		guide.send(.ui(.continueSetup))
		try #require(guide.step == .tour)
		guide.send(.ui(.skip))
		try #require(guide.step == .defaultBrowser)
		guide.send(.ui(.skip))
		try await Task.sleep(for: .milliseconds(650))
		try capture("invitation")
		guide.send(.ui(.skip))
		try await Task.sleep(for: .milliseconds(800))
		try #require(guide.step == .ready)
		try capture("receipt")
		await guide.send(.ui(.continueSetup)).finish()
		#expect(session.store.exit == .openBrowser)
	}

	@Test
	internal func responsesAndChoices() throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let session = OnboardingCheckSession(delay: .zero)
		session.guide.send(.page(.welcome(.ui(.getStarted))))
		let panel = NSPanel(
			contentRect: .init(
				x: -10_000,
				y: -10_000,
				width: 346,
				height: 710
			),
			styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
			backing: .buffered,
			defer: false
		)
		panel.isReleasedWhenClosed = false
		defer { panel.close() }

		// cacheDisplay captures only the content, without the panel beneath it.
		let content = OnboardingCheckInspector(session: session)
			.background(Color(nsColor: .windowBackgroundColor))
		let host = NSHostingView(rootView: content)
		host.sizingOptions = []
		panel.contentView = host
		for (key, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
			if key == "light" {
				session.responses.cloud = .restored
				session.settings.selectEngine(.duckDuckGo, for: try #require(session.settings.organization.profiles.first))
				session.settings.selectTheme(.light)
				session.settings.selectCard(.titanium)
			}
			panel.appearance = NSAppearance(named: appearance)
			for _ in 0..<6 {
				host.layoutSubtreeIfNeeded()
				RunLoop.main.run(until: .now.addingTimeInterval(0.05))
			}
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: directory.appending(path: "inspector-\(key).png"))
		}
	}
}
