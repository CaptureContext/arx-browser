import AppKit
import SwiftUI
import Testing

@testable import AppUI

/// The video key frames stay separate from the live lessons. Both use offscreen
/// windows and render only when ARX_DESIGN_SNAPSHOTS points to an output folder.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil)
)
internal struct OnboardingTourSnapshotTests {
	@Test(arguments: [false, true])
	internal func peek(dark: Bool) throws {
		try write(.peek, dark: dark)
	}

	@Test(arguments: [false, true])
	internal func splitView(dark: Bool) throws {
		try write(.splitView, dark: dark)
	}

	@Test(arguments: [false, true])
	internal func commandBar(dark: Bool) throws {
		try write(.commandBar, dark: dark)
	}

	@Test(arguments: [false, true])
	internal func chats(dark: Bool) throws {
		try write(.chats, dark: dark)
	}

	@Test(arguments: [false, true])
	internal func littleArx(dark: Bool) throws {
		try write(.littleArx, dark: dark)
	}

	internal enum Scene: String, CaseIterable {
		case keys
		case search
		case story
		case sidebar
		case hidden
		case chooseTab
		case tracker
		case peek
		case split
		case mail
		case runway
		case littleArx
		case focusMail
		case pin
		case picture

		internal var demo: TourDemo {
			switch self {
			case .keys, .search, .story: .commandBar
			case .sidebar, .hidden, .chooseTab, .tracker, .peek, .split: .peek
			case .mail, .runway, .littleArx, .focusMail, .pin, .picture: .littleArx
			}
		}

		internal var progress: Int {
			switch demo {
			case .commandBar: 6
			case .peek: 7
			default: 8
			}
		}

		internal var practice: TourPractice {
			var sample = TourPractice(demo: demo)
			switch self {
			case .keys, .sidebar, .mail:
				break

			case .search:
				sample.commandVisible = true
				sample.highlighted = .release

			case .story:
				sample.completed = true

			case .hidden:
				sample.sidebar = .hidden

			case .chooseTab:
				sample.sidebar = .restored

			case .tracker, .peek, .split:
				sample.sidebar = .restored
				sample.switched = true
				sample.selected = .sidebarWidth
				sample.didPeek = self != .tracker
				sample.peeking = self == .peek
				if self == .split {
					sample.selected = .peekSpec
					sample.pair = .init(left: .sidebarWidth, right: .peekSpec)
					sample.completed = true
				}

			case .runway:
				sample.choosingProfile = true
				sample.profile = .work

			case .littleArx, .focusMail, .pin, .picture:
				sample.profile = .personal
				sample.window = .personal
				sample.pinned = self == .littleArx || self == .picture
				sample.messageFocused = self == .pin
				sample.picture = self == .picture
			}
			return sample
		}
	}

	@Test(arguments: Scene.allCases, [false, true])
	internal func interactive(
		scene: Scene,
		dark: Bool
	) throws {
		try write(
			scene,
			dark: dark,
			size: .init(width: 1200, height: 800)
		)
	}

	@Test(arguments: [Scene.story, .peek, .runway, .pin, .picture])
	internal func compact(scene: Scene) throws {
		try write(
			scene,
			dark: false,
			size: .init(width: 760, height: 540)
		)
	}

	private func write(
		_ scene: Scene,
		dark: Bool,
		size: CGSize
	) throws {
		let practice = scene.practice
		let view = OnboardingTourPage(
			demo: scene.demo,
			practice: practice,
			motion: false
		) { _ in }
			.padding(.top, 58)
			.safeAreaInset(edge: .bottom, spacing: 0) {
				OnboardingFooter(
					progress: (12, scene.progress),
					back: {},
					skipTitle: String.localized(.appUI.onboarding.tour.skip),
					skip: scene.demo == .littleArx ? nil : {},
					primaryTitle: String.localized(.appUI.onboarding.continue),
					primary: {},
					acceptsReturn: practice.completed
				)
			}
			.background(OnboardingBackground())
			.overlay(alignment: .top) { OnboardingTopBar(welcome: false) }
			.frame(width: size.width, height: size.height)
			.environment(\.colorScheme, dark ? .dark : .light)
			.environment(\.commandBarIsStatic, true)
			.transaction { $0.disablesAnimations = true }

		let variant: String = size.width < 1200 ? "-compact" : ""
		try render(
			view,
			name: "tour-essentials-\(scene.rawValue)\(variant)",
			dark: dark,
			size: size
		)
	}

	private func write(
		_ demo: TourDemo,
		dark: Bool
	) throws {
		let size: CGSize = .init(width: 760, height: 540)
		let view = OnboardingTourPage(demo: demo, frozenTime: demo.keyFrame)
			.frame(width: size.width, height: size.height)
			.background(Color(nsColor: .windowBackgroundColor))
		try render(
			view,
			name: "tour-\(demo.fileName)",
			dark: dark,
			size: size
		)
	}

	private func render(
		_ view: some View,
		name: String,
		dark: Bool,
		size: CGSize
	) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view)
		host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		host.frame = .init(origin: .zero, size: size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.appearance = host.appearance
		window.contentView = host
		for _ in 0..<4 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
	}
}
