import AppKit
import Foundation

/// When another app opens a link in Arx, macOS activates Arx to deliver it. With Stage Manager
/// on, activating Arx brings the browser window's stage forward, and on several displays the
/// display it's on becomes the active one, so a panel that joins the active OS workspace lands
/// there (DEV-1392). The Little Arx launcher never activates Arx, and doesn't have either problem.
///
/// So a link that activated Arx and is answered in a panel over the other app (the destination
/// picker, or a Little Arx) hands activation back to that app first, and the panel then takes the
/// keyboard without activating Arx, as the launcher's does. A link that opens in the browser
/// window keeps Arx active, as it should.
@MainActor
internal final class LinkActivationHandback {
	internal static let shared: LinkActivationHandback = .init()

	private var record: LinkActivationRecord = .init()
	private var previousApp: NSRunningApplication?
	private var observers: [any NSObjectProtocol] = []
	private var pendingKeys: [() -> Void] = []
	private var keyTimeout: Task<Void, Never>?

	/// A panel shown for a link before macOS activated Arx for it: the activation, when it comes,
	/// is handed back too.
	private weak var awaitingActivation: NSPanel?
	private var awaitingUntil: Date = .distantPast

	private init() {}

	/// Starts following which app was in front before Arx, and when Arx became active.
	internal func start() {
		guard observers.isEmpty else { return }

		let own = NSRunningApplication.current.processIdentifier
		observers.append(NSWorkspace.shared.notificationCenter.addObserver(
			forName: NSWorkspace.didActivateApplicationNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
			MainActor.assumeIsolated {
				guard let app, app.processIdentifier != own else { return }
				self?.previousApp = app
			}
		})
		observers.append(NotificationCenter.default.addObserver(
			forName: NSApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.becameActive() }
		})
		observers.append(NotificationCenter.default.addObserver(
			forName: NSApplication.didResignActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			// A turn later: Chromium's page views replay a window's deferred "resigned key" on
			// this same notification, and the panel taking the keyboard has to come after it, or
			// the page counts as inactive and draws no caret (DEV-1393).
			DispatchQueue.main.async {
				MainActor.assumeIsolated { self?.flushPendingKeys() }
			}
		})
	}

	/// A link arrived from another app.
	internal func linkArrived() {
		record.linkArrived(at: Date(), isActive: NSApp.isActive)
	}

	/// Shows `panel` over the other app and gives it the keyboard. When the link that's being
	/// answered activated Arx, activation goes back to the app it came from first, and the panel
	/// takes the keyboard once Arx is no longer active.
	internal func present(
		_ panel: NSPanel,
		onKey: @escaping () -> Void = {}
	) {
		panel.orderFrontRegardless()
		guard record.shouldHandBack(at: Date()), let previousApp, !previousApp.isTerminated else {
			panel.makeKey()
			onKey()
			return
		}
		guard NSApp.isActive else {
			// Delivered before the activation: the panel takes the keyboard now, and the
			// activation is handed back when it comes.
			panel.makeKey()
			onKey()
			awaitingActivation = panel
			awaitingUntil = Date().addingTimeInterval(LinkActivationRecord.handOffWindow)
			return
		}
		handBack(panel, to: previousApp, onKey: onKey)
	}

	private func becameActive() {
		let now = Date()
		record.becameActive(at: now)
		guard
			let panel = awaitingActivation,
			now <= awaitingUntil,
			panel.isVisible,
			let previousApp,
			!previousApp.isTerminated
		else { return }

		awaitingActivation = nil
		handBack(panel, to: previousApp, onKey: {})
	}

	private func handBack(
		_ panel: NSPanel,
		to previousApp: NSRunningApplication,
		onKey: @escaping () -> Void
	) {
		record.handedBack()
		pendingKeys.append { [weak panel] in
			guard let panel, panel.isVisible else { return }
			panel.orderFrontRegardless()
			panel.makeKey()
			onKey()
		}
		NSApp.yieldActivation(to: previousApp)
		previousApp.activate()

		// Should Arx stay active after all, the panel still takes the keyboard.
		keyTimeout?.cancel()
		keyTimeout = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .milliseconds(400))
			guard !Task.isCancelled else { return }
			self?.flushPendingKeys()
		}
	}

	private func flushPendingKeys() {
		keyTimeout?.cancel()
		keyTimeout = nil
		let keys = pendingKeys
		pendingKeys = []
		for key in keys { key() }
	}
}

/// Whether the link being answered is what activated Arx: Arx wasn't active when it arrived, or
/// became active just before it, as macOS activates the app it delivers a link to.
internal struct LinkActivationRecord: Equatable {
	/// How close Arx's activation and the link's arrival are taken to be one hand-off.
	internal static let handOffWindow: TimeInterval = 1

	/// How long after the link a panel answering it may still hand activation back.
	internal static let answerWindow: TimeInterval = 5

	private var becameActiveAt: Date?
	private var linkAt: Date?
	private var linkActivatedArx: Bool = false

	internal init() {}

	internal mutating func becameActive(at time: Date) {
		becameActiveAt = time

		// Delivered first, activated after: the activation is the link's.
		if let linkAt, time.timeIntervalSince(linkAt) <= Self.handOffWindow { linkActivatedArx = true }
	}

	internal mutating func linkArrived(
		at time: Date,
		isActive: Bool
	) {
		linkAt = time
		let justActivated = becameActiveAt.map { time.timeIntervalSince($0) <= Self.handOffWindow } ?? false
		linkActivatedArx = !isActive || justActivated
	}

	internal func shouldHandBack(at time: Date) -> Bool {
		guard let linkAt, linkActivatedArx else { return false }

		return time.timeIntervalSince(linkAt) <= Self.answerWindow
	}

	/// Once per link: a later panel isn't the link's answer.
	internal mutating func handedBack() {
		linkActivatedArx = false
	}
}
