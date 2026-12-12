import AppKit
import QuartzCore
import SwiftUI

/// The real onboarding window stays key throughout. Its pages are mounted at the
/// reveal, so their animation clocks and first tasks never run behind the opening.
public final class OnboardingWindow: NSWindow {
	private var wash: LaunchWash?
	private var presentation: Task<Void, Never>?
	private var makeContent: (() -> NSView)?

	public override func resignKey() {
		super.resignKey()
		self.finishOpening()
	}

	public override func close() {
		self.makeContent = nil
		self.finishOpening()
		super.close()
	}

	public override func sendEvent(_ event: NSEvent) {
		guard !self.skipOpening(event) else { return }
		super.sendEvent(event)
	}

	public override func performKeyEquivalent(with event: NSEvent) -> Bool {
		self.skipOpening(event) || super.performKeyEquivalent(with: event)
	}

	public func present(
		introducing: Bool,
		pagesAreQuiet: @escaping () -> Bool,
		content: @escaping () -> NSView
	) {
		OnboardingSounds.shared.attach(to: self, pagesAreQuiet: pagesAreQuiet)

		animationBehavior = .none
		alphaValue = 0
		makeContent = content
		makeKeyAndOrderFront(nil)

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
		opening.skip = { [weak self] in self?.finishOpening() }

		let start: CFTimeInterval = CACurrentMediaTime()
		let host = NSHostingView(rootView: Signature(start: start))
		host.sizingOptions = []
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
				guard let self, !Task.isCancelled else { return }
				self.reveal(duration: 0.48)
				try await Task.sleep(for: .milliseconds(510))
				self.finishOpening()
			} catch {
				return
			}
		}
	}

	private func skipOpening(_ event: NSEvent) -> Bool {
		guard
			makeContent != nil,
			event.type == .keyDown,
			event.modifierFlags.isDisjoint(with: [.option, .control, .shift]),
			[36, 49, 53, 76].contains(event.keyCode)
		else { return false }

		if !event.isARepeat { finishOpening() }
		return true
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

		// The display can be clicked to skip up to this point. Once the actual
		// controls appear the normal window alone receives input.
		wash?.ignoresMouseEvents = true
		NSAnimationContext.runAnimationGroup { context in
			context.duration = duration
			context.timingFunction = .init(name: .easeInEaseOut)
			animator().alphaValue = 1
			wash?.animator().alphaValue = 0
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

/// The mark draws on in a cool shaft of light, then gives way to the smaller
/// mark in the welcome. No shader compilation or desktop capture is involved.
private struct Signature: View {
	fileprivate static let duration: TimeInterval = 1.52

	private let start: CFTimeInterval

	fileprivate init(start: CFTimeInterval) {
		self.start = start
	}

	internal var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
			let time: Double = (CACurrentMediaTime() - start) / Self.duration
			let progress: Double = UnitCurve.easeInOut.value(at: min(1, max(0, (time - 0.07) / 0.69)))
			let fill: Double = UnitCurve.easeOut.value(at: min(1, max(0, (time - 0.45) / 0.38)))
			let exit: Double = UnitCurve.easeIn.value(at: min(1, max(0, (time - 0.86) / 0.27)))

			GeometryReader { area in
				let side: CGFloat = min(area.size.width, area.size.height)
				let width: CGFloat = side * 0.215

				ZStack {
					Color(
						red: 0.019,
						green: 0.024,
						blue: 0.044
					)
					RadialGradient(
						colors: [Color(
							red: 0.27,
							green: 0.34,
							blue: 0.47
						), .clear],
						center: .center,
						startRadius: 0,
						endRadius: side * 0.51
					)
					LinearGradient(
						colors: [.clear, Color.blue.opacity(0.13), Color.cyan.opacity(0.19), .clear],
						startPoint: .leading,
						endPoint: .trailing
					)
					.frame(width: side * 0.58, height: side * 2)
					.rotationEffect(.degrees(32))
					.offset(x: (progress - 0.5) * side * 0.8)

					ZStack {
						OnboardingMark(illuminated: true)
							.opacity(fill)
						ArxLogo()
							.trim(from: 0, to: progress)
							.stroke(
								.white,
								style: .init(
									lineWidth: max(0.8, width * 0.01),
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
				}
				.frame(width: area.size.width, height: area.size.height)
				.clipped()
				.opacity(min(1, max(0, time * 3.5)))
			}
		}
		.ignoresSafeArea()
		.accessibilityHidden(true)
	}
}
