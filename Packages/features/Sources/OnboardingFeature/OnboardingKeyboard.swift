import AppKit
import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// A visible footer is the only source of navigation actions. In particular, a
/// disabled action can't be invoked from the keyboard while an effect is running.
extension OnboardingFeature.State {
	internal func allowsReturn(hasMemberNumber: Bool) -> Bool {
		guard showsFooter, canClose else { return false }

		switch page {
		case .welcome, .search, .appearance, .ready:
			return true

		case let .defaultBrowser(browser):
			return browser.status != nil

		case let .tour(tour):
			return tour.canAdvanceWithReturn

		case let .migration(migration):
			return migration.isCompleted

		case .member:
			return hasMemberNumber

		case .iCloud, .connectAgent, .outsideAgents, .placeholder:
			return false
		}
	}
}

extension OnboardingView {
	internal func revealWelcome() {
		guard !controlsVisible else { return }
		OnboardingSounds.shared.play(.skip)
		withAnimation(.easeOut(duration: 0.25)) { welcomeReady = true }
	}

	internal func handleKey(_ event: NSEvent) -> Bool {
		guard store.showsFooter else { return false }
		if store.mode == .flow && store.page.migration?.eligibleForCompletedStream == true { return true }

		let modifiers: NSEvent.ModifierFlags = event.modifierFlags.intersection([.command, .option, .control, .shift])
		let isReturn: Bool = event.keyCode == 36 || event.keyCode == 76
		let pictureShortcut = modifiers == [.command, .option] && event.keyCode == 35
		if pictureShortcut && store.page.tour?.page == .littleArx {
			if !event.isARepeat { store.send(.page(.tour(.ui(.practice(.littleArx, .togglePicture))))) }
			return true
		}

		guard modifiers.isEmpty || (isReturn && modifiers == .command) else { return false }

		if isReturn {
			guard !event.isARepeat else { return true }
			if !controlsVisible {
				if modifiers == .command { revealWelcome() }
				return true
			}
			if modifiers.isEmpty, let tour = store.page.tour, tour.handlesReturn, let page = tour.page {
				store.send(.page(.tour(.ui(.practice(page, .confirm)))))
				return true
			}
			guard modifiers == .command || store.state.allowsReturn(hasMemberNumber: hasMemberNumber)
			else { return true }

			let controls: OnboardingFooter = footer
			if controls.isEnabled && controls.isPrimaryEnabled { controls.primary?() }
			return true
		}

		guard controlsVisible else {
			if event.keyCode == 53 { revealWelcome() }
			return true
		}
		switch event.keyCode {
		case 53:
			guard !event.isARepeat else { return true }

			if store.page.migration?.phase == .importing {
				OnboardingSounds.shared.play(.skip)
				store.send(.page(.migration(.ui(.cancel))))
			} else if let tour = store.page.tour, tour.handlesEscape, let page = tour.page {
				store.send(.page(.tour(.ui(.practice(page, .dismiss)))))
			} else if store.canClose, footer.isEnabled {
				footer.skip?()
			}
			return true

		case 51:
			guard !event.isARepeat else { return true }
			if store.canGoBack && footer.isEnabled { footer.back?() }
			return true

		case 123, 124:
			let offset: Int = event.keyCode == 123 ? -1 : 1
			switch store.step {
			case .migration:
				guard store.page.migration?.phase == .choosing else { return false }
				store.send(.page(.migration(.ui(.moveSource(offset)))))

			case .appearance:
				selectTheme(shifted(
					AppTheme.allCases,
					from: preferences.appTheme,
					by: offset
				))

			case .member:
				selectCard(shifted(
					ArxIdentityCard.finishes,
					from: preferences.identityCardStyle,
					by: offset
				))

			default:
				return false
			}
			return true

		case 125, 126:
			let offset: Int = event.keyCode == 126 ? -1 : 1
			switch store.step {
			case .search:
				selectEngine(shifted(
					SearchEngine.allCases,
					from: selectedEngine,
					by: offset
				))

			case .defaultBrowser:
				guard store.canClose else { return false }
				selectRoute(shifted(
					OnboardingRoute.allCases,
					from: selectedRoute ?? .ask,
					by: offset
				))

			default:
				return false
			}
			return true

		default:
			return false
		}
	}

	private func shifted<Value: Equatable>(
		_ values: [Value],
		from selected: Value,
		by step: Int
	) -> Value {
		guard let index = values.firstIndex(of: selected) else { return selected }

		return values[(index + step + values.count) % values.count]
	}
}

/// Scope the local monitor to this hosting view's key window. A sheet, text
/// editor, menu or separate sign-in window keeps its own keyboard behavior.
internal struct OnboardingKeyMonitor: NSViewRepresentable {
	internal let isTour: Bool
	internal let handle: @MainActor (NSEvent) -> Bool

	internal init(
		isTour: Bool,
		handle: @escaping @MainActor (NSEvent) -> Bool
	) {
		self.isTour = isTour
		self.handle = handle
	}

	internal func makeNSView(context: Context) -> Monitor {
		Monitor()
	}

	internal func updateNSView(
		_ view: Monitor,
		context: Context
	) {
		view.isTour = isTour
		view.handle = handle
	}

	internal static func dismantleNSView(
		_ view: Monitor,
		coordinator: ()
	) {
		view.stop()
	}

	internal final class Monitor: NSView {
		internal var isTour: Bool = false
		internal var handle: (@MainActor (NSEvent) -> Bool)?
		private var token: Any?

		internal override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			self.stop()
			guard window != nil else { return }

			self.token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
				guard
					let self, let window = self.window, window.isKeyWindow,
					event.window === window, window.attachedSheet == nil,
					!(window.firstResponder is NSTextView) || self.isTourContinue(event),
					handle?(event) == true
				else { return event }

				return nil
			}
		}

		private func isTourContinue(_ event: NSEvent) -> Bool {
			isTour && (event.keyCode == 36 || event.keyCode == 76)
			&& event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
		}

		internal func stop() {
			guard let token else { return }

			NSEvent.removeMonitor(token)
			self.token = nil
		}
	}
}
