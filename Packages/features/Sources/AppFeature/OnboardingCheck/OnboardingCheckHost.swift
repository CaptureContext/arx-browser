import AppKit
import AppUI
import BrowserCore
import OnboardingFeature
import SwiftUI
import _ComposableArchitecture

/// A short-lived AppKit event loop. The regular browser has not opened any
/// profiles or registered its services while these windows are on screen.
@MainActor
internal final class OnboardingCheckHost: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
	private let session: OnboardingCheckSession = .init()
	private var window: OnboardingWindow?
	private var inspector: NSPanel?
	private var observation: ObserveToken?
	private var openBrowser: (@MainActor () async throws -> Void)?

	internal func run(openBrowser: @escaping @MainActor () async throws -> Void) {
		self.openBrowser = openBrowser

		// Process-only launch defaults keep this temporary AppKit loop out of
		// the browser's window restoration. They never enter the saved domain.
		let defaults = UserDefaults.standard
		var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
		arguments["ApplePersistenceIgnoreState"] = true
		arguments["NSQuitAlwaysKeepsWindows"] = false
		defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

		let app = NSApplication.shared
		app.delegate = self
		app.setActivationPolicy(.regular)
		app.mainMenu = makeMenu()
		app.run()
		observation = nil
		app.delegate = nil
		self.openBrowser = nil
	}

	internal func applicationDidFinishLaunching(_ notification: Notification) {
		let main = OnboardingWindow(size: OnboardingView.size)
		main.delegate = self
		main.isRestorable = false
		main.center()
		window = main
		NSApp.activate()
		main.present(introducing: true) {
			true
		} content: { [session] in
			OnboardingView(store: session.guide, preferences: session.settings) {
				session.settings.organization
			}
			.environment(\.isOnboardingCheck, true)
		}

		observation = observe { [weak self] in
			self?.render()
		}
	}

	internal func windowShouldClose(_ sender: NSWindow) -> Bool {
		guard sender === window else { return true }

		session.guide.send(.ui(.dismiss))
		return false
	}

	internal func applicationShouldHandleReopen(
		_ sender: NSApplication,
		hasVisibleWindows flag: Bool
	) -> Bool {
		guard session.store.exit == nil else { return false }

		window?.makeKeyAndOrderFront(nil)
		return true
	}

	internal func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		menuItem.action != #selector(showInspector) || (session.store.exit == nil && session.guide.step != .welcome)
	}

	private func layout(for main: NSWindow) -> OnboardingCheckLayout {
		.init(screen: main.screen?.visibleFrame ?? main.frame, guide: main.frame)
	}

	private func stop() {
		NSApp.stop(nil)

		// A reducer may finish between events, while AppKit waits for the next one.
		if let wake = NSEvent.otherEvent(
			with: .applicationDefined,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			subtype: 0,
			data1: 0,
			data2: 0
		) {
			NSApp.postEvent(wake, atStart: true)
		}
	}

	private func render() {
		guard let window else { return }

		if let exit = session.store.exit {
			guard let openBrowser else { return }

			let wasVisible = inspector?.isVisible == true
			self.openBrowser = nil
			inspector?.orderOut(nil)
			window.orderOut(nil)
			guard exit == .openBrowser else {
				stop()
				return
			}

			Task {
				do {
					try await openBrowser()
					stop()
				} catch {
					session.store.send(.event(.handoffFailed))
					self.openBrowser = openBrowser
					window.makeKeyAndOrderFront(nil)
					if wasVisible { inspector?.orderFront(nil) }
					NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
				}
			}
			return
		}

		let appearance: NSAppearance? = switch session.settings.appTheme {
		case .system: nil
		case .light: NSAppearance(named: .aqua)
		case .dark: NSAppearance(named: .darkAqua)
		}
		window.appearance = appearance
		inspector?.appearance = appearance

		// Leave the welcome sequence undisturbed. Opening the panel must not
		// take keyboard focus away from the guide.
		if session.guide.step != .welcome, inspector == nil {
			showInspector()
		}
	}

	@objc
	private func showInspector() {
		guard
			let window,
			session.store.exit == nil,
			session.guide.step != .welcome
		else { return }


		if let inspector {
			inspector.orderFront(nil)
			window.makeKeyAndOrderFront(nil)
			return
		}

		let layout = layout(for: window)
		if window.frame != layout.guide {
			window.setFrame(
				layout.guide,
				display: true,
				animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
			)
		}
		let panel = NSPanel(
			contentRect: .zero,
			styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
			backing: .buffered,
			defer: false
		)
		panel.title = String.localized(.appUI.onboarding.check.title)
		panel.isRestorable = false
		panel.isReleasedWhenClosed = false
		panel.becomesKeyOnlyIfNeeded = true
		panel.hidesOnDeactivate = true
		panel.isFloatingPanel = true
		panel.level = .floating
		panel.appearance = window.appearance
		let host = NSHostingView(rootView: OnboardingCheckInspector(session: session))
		host.sizingOptions = []
		panel.contentView = host
		inspector = panel
		panel.setFrame(layout.inspector, display: false)

		panel.orderFront(nil)
	}

	private func makeMenu() -> NSMenu {
		let root = NSMenu()
		let app = NSMenu()
		root.addItem(
			withTitle: "",
			action: nil,
			keyEquivalent: ""
		).submenu = app
		app.addItem(
			withTitle: String.localized(.appUI.menu.hide),
			action: #selector(NSApplication.hide(_:)),
			keyEquivalent: "h"
		)
		app.addItem(
			withTitle: String.localized(.appUI.menu.quit),
			action: #selector(NSApplication.terminate(_:)),
			keyEquivalent: "q"
		)
		let edit = NSMenu(title: String.localized(.appUI.menu.edit))
		root.addItem(
			withTitle: edit.title,
			action: nil,
			keyEquivalent: ""
		).submenu = edit
		for (name, action, key) in [
			(String.localized(.appUI.menu.undo), Selector(("undo:")), "z"),
			(String.localized(.appUI.menu.cut), #selector(NSText.cut(_:)), "x"),
			(String.localized(.appUI.menu.copy), #selector(NSText.copy(_:)), "c"),
			(String.localized(.appUI.menu.paste), #selector(NSText.paste(_:)), "v"),
			(String.localized(.appUI.menu.selectAll), #selector(NSText.selectAll(_:)), "a"),
		] {
			edit.addItem(
				withTitle: name,
				action: action,
				keyEquivalent: key
			)
		}
		let windows = NSMenu(title: String.localized(.appUI.menu.window))
		root.addItem(
			withTitle: windows.title,
			action: nil,
			keyEquivalent: ""
		).submenu = windows
		windows.addItem(
			withTitle: String.localized(.appUI.menu.closeWindow),
			action: #selector(NSWindow.performClose(_:)),
			keyEquivalent: "w"
		)
		windows.addItem(
			withTitle: String.localized(.appUI.onboarding.check.open),
			action: #selector(showInspector),
			keyEquivalent: ""
		).target = self
		return root
	}
}

/// Keep the guide at its supported minimum on narrow screens. Only when
/// both windows cannot fit may the dismissible inspector overlap its edge.
internal struct OnboardingCheckLayout {
	internal let guide: NSRect
	internal let inspector: NSRect

	internal init(
		screen: NSRect,
		guide: NSRect
	) {
		let bounds: NSRect = screen.insetBy(dx: 12, dy: 12)
		let gap: CGFloat = 14
		let width: CGFloat = min(346, max(296, bounds.width - 760 - gap))
		let height: CGFloat = min(740, bounds.height)
		let guideWidth: CGFloat = min(guide.width, max(760, bounds.width - gap - width))
		let guideHeight = min(guide.height, max(540, (guideWidth / 1.5).rounded()))
		let groupWidth: CGFloat = guideWidth + gap + width
		let left: CGFloat = max(bounds.minX, (bounds.midX - groupWidth / 2).rounded())
		self.guide = .init(
			x: left,
			y: min(bounds.maxY - guideHeight, max(bounds.minY, (guide.midY - guideHeight / 2).rounded())),
			width: guideWidth,
			height: guideHeight
		)
		self.inspector = .init(
			x: min(bounds.maxX - width, left + guideWidth + gap),
			y: (bounds.midY - height / 2).rounded(),
			width: width,
			height: height
		)
	}
}
