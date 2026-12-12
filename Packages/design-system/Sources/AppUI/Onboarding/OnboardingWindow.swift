import AppKit
import QuartzCore
import SwiftUI

extension EnvironmentValues {
	@Entry
	internal var onboardingWindowButtons: OnboardingWindowButtons?
}

internal struct OnboardingWindowButtons: Sendable {
	private weak var window: OnboardingWindow?

	fileprivate init(window: OnboardingWindow) {
		self.window = window
	}

	@MainActor
	internal func callAsFunction(
		_ visible: Bool,
		_ animated: Bool
	) {
		window?.showWindowButtons(visible, animated: animated)
	}
}

/// The real onboarding window stays key throughout. Its pages are mounted at the
/// reveal, so their animation clocks and first tasks never run behind the opening.
public final class OnboardingWindow: NSWindow {
	private var wash: LaunchWash?
	private var awaitingArrival: Bool = false
	private var presentation: Task<Void, Never>?
	private var makeContent: (() -> NSView)?

	public convenience init(size: CGSize) {
		self.init(
			contentRect: .init(origin: .zero, size: size),
			styleMask: [.titled, .closable, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		self.identifier = .init("onboarding")
		self.title = String.localized(.appUI.onboarding.title)
		self.titleVisibility = .hidden
		self.titlebarAppearsTransparent = true
		self.titlebarSeparatorStyle = .none
		self.isMovableByWindowBackground = true
		self.isReleasedWhenClosed = false
	}

	public override func becomeKey() {
		super.becomeKey()
		self.playArrivalIfReady()
	}

	public override func resignKey() {
		super.resignKey()
		self.stopWaitingForArrival()
		self.finishOpening()
	}

	public override func close() {
		self.makeContent = nil
		self.stopWaitingForArrival()
		self.finishOpening()
		OnboardingSounds.shared.detach(from: self)
		super.close()
	}

	public override func sendEvent(_ event: NSEvent) {
		guard !self.skipOpening(event) else { return }
		super.sendEvent(event)
	}

	public override func performKeyEquivalent(with event: NSEvent) -> Bool {
		self.skipOpening(event) || super.performKeyEquivalent(with: event)
	}

	/// Onboarding already leaves space for the window controls. A second inset
	/// from AppKit would clip the top bar and background at the title bar's edge.
	public static func hostingView<Content: View>(
		for content: Content
	) -> NSHostingView<Content> {
		let host = NSHostingView(rootView: content)
		host.safeAreaRegions = []
		host.sizingOptions = []
		return host
	}

	public func present<Content: View>(
		introducing: Bool,
		pagesAreQuiet: @escaping () -> Bool,
		content: @escaping () -> Content
	) {
		OnboardingSounds.shared.attach(to: self, pagesAreQuiet: pagesAreQuiet)

		animationBehavior = .none
		alphaValue = 0
		let buttons = OnboardingWindowButtons(window: self)
		makeContent = {
			Self.hostingView(for: content().environment(\.onboardingWindowButtons, buttons))
		}
		makeKeyAndOrderFront(nil)

		if introducing {
			awaitingArrival = true
			NotificationCenter.default.addObserver(
				self,
				selector: #selector(playArrivalIfReady),
				name: NSApplication.didBecomeActiveNotification,
				object: NSApp
			)
			playArrivalIfReady()
		}

		let workspace: NSWorkspace = .shared
		guard
			introducing,
			!workspace.accessibilityDisplayShouldReduceMotion,
			!workspace.isVoiceOverEnabled,
			let frame = screen?.frame
		else {
			reveal(duration: workspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.25)
			return
		}

		let opening: LaunchWash = .init(
			contentRect: frame,
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		opening.isReleasedWhenClosed = false
		opening.isRestorable = false
		opening.isExcludedFromWindowsMenu = true
		opening.isOpaque = false
		opening.backgroundColor = .clear
		opening.hasShadow = false
		opening.hidesOnDeactivate = true
		opening.animationBehavior = .none
		opening.collectionBehavior = [.transient, .ignoresCycle]
		opening.skip = { [weak self] in self?.skipOpening() }

		let start: CFTimeInterval = CACurrentMediaTime()
		let host = Self.hostingView(for: Signature(start: start))
		host.frame = .init(origin: .zero, size: frame.size)
		opening.contentView = host
		wash = opening

		workspace.notificationCenter.addObserver(
			self,
			selector: #selector(accessibilityChanged),
			name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
			object: nil
		)
		addChildWindow(opening, ordered: .above)
		presentation = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(for: .seconds(max(0, Signature.duration - (CACurrentMediaTime() - start))))
				self?.reveal(duration: 0.5)
				try await Task.sleep(for: .milliseconds(1200))
				self?.wash?.ignoresMouseEvents = true
				try await Task.sleep(for: .milliseconds(1080))
				self?.fadeWash(duration: 1.04)
			} catch {
				return
			}
		}
	}

	// Activation can follow the first window at launch. Never replay the
	// arrival merely because the user switches back to Arx later.
	@objc
	private func playArrivalIfReady() {
		guard
			awaitingArrival,
			isVisible,
			isKeyWindow,
			NSApp.isActive
		else { return }
		stopWaitingForArrival()
		OnboardingSounds.shared.play(.arrival)
	}

	private func stopWaitingForArrival() {
		guard awaitingArrival else { return }
		awaitingArrival = false
		NotificationCenter.default.removeObserver(
			self,
			name: NSApplication.didBecomeActiveNotification,
			object: NSApp
		)
	}

	fileprivate func showWindowButtons(
		_ visible: Bool,
		animated: Bool
	) {
		let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
		NSAnimationContext.runAnimationGroup { context in
			context.duration = animated ? 0.32 : 0
			for kind in buttons {
				guard let button = standardWindowButton(kind) else { continue }
				let target = animated ? button.animator() : button
				target.alphaValue = visible ? 1 : 0
			}
		}
	}

	private func skipOpening(_ event: NSEvent) -> Bool {
		guard makeContent != nil, event.type == .keyDown else { return false }
		let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
		let isReturn = event.keyCode == 36 || event.keyCode == 76
		if isReturn && flags.isEmpty { return true }
		guard (event.keyCode == 53 && flags.isEmpty) || (isReturn && flags == .command)
		else { return false }
		if !event.isARepeat { skipOpening() }
		return true
	}

	private func skipOpening() {
		guard makeContent != nil else { return }
		OnboardingSounds.shared.play(.skip)
		presentation?.cancel()
		reveal(duration: 0.5)
		fadeWash(duration: 0.2)
	}

	@objc
	private func accessibilityChanged() {
		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { finishOpening() }
	}

	private func reveal(duration: TimeInterval) {
		guard let makeContent else { return }
		self.makeContent = nil
		contentView = makeContent()
		contentView?.layoutSubtreeIfNeeded()

		if let wash {
			wash.skip = nil
			removeChildWindow(wash)
			addChildWindow(wash, ordered: .below)
		}
		NSAnimationContext.runAnimationGroup { context in
			context.duration = duration
			context.timingFunction = .init(name: .easeOut)
			animator().alphaValue = 1
		}
	}

	private func fadeWash(duration: TimeInterval) {
		guard let wash else { return }
		wash.ignoresMouseEvents = true
		NSAnimationContext.runAnimationGroup { context in
			context.duration = duration
			context.timingFunction = .init(name: .easeInEaseOut)
			wash.animator().alphaValue = 0
		} completionHandler: { [weak self, weak wash] in
			Task { @MainActor [weak self, weak wash] in
				guard
					let self,
					let wash,
					self.wash === wash
				else { return }
				self.finishOpening()
			}
		}
	}

	private func finishOpening() {
		guard wash != nil || makeContent != nil else { return }
		presentation?.cancel()
		presentation = nil
		NSWorkspace.shared.notificationCenter.removeObserver(
			self,
			name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
			object: nil
		)
		reveal(duration: 0)
		if let wash {
			self.wash = nil
			removeChildWindow(wash)
			wash.contentView = nil
			wash.close()
		}
	}
}

private final class LaunchWash: NSWindow {
	fileprivate var skip: (() -> Void)?

	internal override func sendEvent(_ event: NSEvent) {
		if event.type == .leftMouseDown {
			self.skip?()
			return
		}
		super.sendEvent(event)
	}

	internal override var canBecomeKey: Bool { false }
	internal override var canBecomeMain: Bool { false }
}

/// After the mark clears, replace the moving field with a still shade.
private struct Signature: View {
	fileprivate static let duration: TimeInterval = 1.52

	private let start: CFTimeInterval

	@SwiftUI.State
	private var settled: Bool

	fileprivate init(start: CFTimeInterval) {
		self.start = start
		self._settled = .init(initialValue: false)
	}

	internal var body: some View {
		if settled {
			Color.black.opacity(0.48)
		} else {
			TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
				let elapsed = CACurrentMediaTime() - start
				let time: Double = elapsed < Self.duration
				? 1.28 * max(0, elapsed) / Self.duration
				: 1.28 + elapsed - Self.duration
				Rectangle()
					.fill(.black)
					.colorEffect(ShaderLibrary.bundle(.module).arxOverture(.boundingRect, .float(time)))
					.overlay { mark(at: time) }
			}
			.task {
				let delay = max(0, Self.duration + 1.2 - (CACurrentMediaTime() - start))
				do {
					try await Task.sleep(for: .seconds(delay))
					settled = true
				} catch {
					return
				}
			}
		}
	}

	private func mark(at time: Double) -> some View {
		GeometryReader { area in
			let width = min(area.size.height, area.size.width) * 0.215
			let progress = UnitCurve.easeInOut.value(at: min(1, max(0, (time - 0.09) / 0.88)))
			let fill = UnitCurve.easeOut.value(at: min(1, max(0, (time - 0.58) / 0.48)))
			let exit = UnitCurve.easeIn.value(at: min(1, max(0, (time - 1.10) / 0.43)))

			ZStack {
				ArxLogo()
					.fill(.linearGradient(
						colors: [.white, Color(
							red: 0.64,
							green: 0.76,
							blue: 0.94
						), .white, Color(white: 0.43)],
						startPoint: .topLeading, endPoint: .bottomTrailing
					))
					.opacity(fill * 0.91)
				ArxLogo()
					.trim(from: 0, to: progress)
					.stroke(
						.white,
						style: .init(
							lineWidth: max(0.75, width * 0.01),
							lineCap: .round,
							lineJoin: .round
						)
					)
					.shadow(color: .white.opacity(0.8), radius: width * 0.024)
					.opacity(1 - fill * 0.56)
			}
			.frame(width: width, height: width * ArxLogo.designSize.height / ArxLogo.designSize.width)
			.opacity(1 - exit)
			.scaleEffect(0.84 + 0.16 * progress + 0.23 * exit)
			.blur(radius: exit * width * 0.065)
			.position(x: area.size.width / 2, y: area.size.height / 2)
		}
	}
}
