import AppKit
import SwiftUI

/// The reducer owns the selected source. The fractional position and its
/// spring are local so scrolling never sends animation frames to the store.
internal struct OnboardingImportBrowserWheel: View {
	private let browsers: [OnboardingImportSummary.Browser]
	private let compact: Bool
	private let select: (String) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.isEnabled)
	private var isEnabled

	@SwiftUI.State
	private var position: CGFloat

	@SwiftUI.State
	private var dragOrigin: CGFloat?

	@SwiftUI.State
	private var snap: Task<Void, Never>?

	@SwiftUI.State
	private var ignoresMomentum: Bool

	internal init(
		browsers: [OnboardingImportSummary.Browser],
		compact: Bool,
		select: @escaping (String) -> Void
	) {
		self.browsers = browsers
		self.compact = compact
		self.select = select
		self._position = .init(initialValue: CGFloat(browsers.firstIndex(where: \.isSelected) ?? 0))
		self._dragOrigin = .init(initialValue: nil)
		self._snap = .init(initialValue: nil)
		self._ignoresMomentum = .init(initialValue: false)
	}

	private var nearest: Int { Int(position.rounded()) }
	private var selected: Int? { browsers.firstIndex(where: \.isSelected) }
	private var scale: CGFloat { compact ? 0.82 : 1 }
	private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.41, bounce: 0.11) }

	internal var body: some View {
		VStack(spacing: 0) {
			if browsers.count > 1 {
				folders
					.contentShape(.rect)
					.highPriorityGesture(drag)
					.overlay {
						if isEnabled {
							OnboardingImportScrollInput(scroll: scroll)
						}
					}
					.overlay(alignment: .bottom) {
						navigation.padding(.bottom, 5)
					}

			} else if let browser = browsers.first {
				folder(
					browser,
					selected: true,
					distance: 0
				) { select(browser.id) }
					.scaleEffect(scale)
					.frame(height: compact ? 142 : 170)
			}
		}
		.frame(maxWidth: 1004)
		.padding(.horizontal, compact ? 8 : 22)
		.onChange(of: selected) { _, target in
			guard let target, index(nearest) != target else { return }

			// Keyboard navigation has changed the selection outside the wheel.
			dragOrigin = nil
			settle(at: closest(target))
		}
		.onDisappear { snap?.cancel() }
	}

	private var folders: some View {
		ZStack {
			// Slots keep their identity through a wrap. Neighbors just outside
			// the mask are already drawn when a fast turn brings them into view.
			ForEach((nearest - 7)...(nearest + 7), id: \.self) { slot in
				let browser = browsers[index(slot)]
				let offset = CGFloat(slot) - position
				let visible = abs(slot - nearest) <= 3 && closest(index(slot)) == slot

				folder(
					browser,
					selected: nearest == slot,
					distance: abs(offset)
				) {
					turn(to: slot)
				}
				.modifier(OnboardingFolderArc(
					distance: offset,
					count: browsers.count,
					scale: scale
				))
				.allowsHitTesting(visible)
				.accessibilityHidden(!visible)
				.transition(.identity)
			}
		}
		.frame(maxWidth: .infinity)
		.frame(height: 232 * scale)
		.clipped()
		.mask {
			GeometryReader { area in
				let fade = max(0.001, 0.5 - 405 * scale / max(1, area.size.width))
				LinearGradient(
					stops: [
						.init(color: .clear, location: 0),
						.init(color: .black.opacity(0.16), location: fade * 0.25),
						.init(color: .black.opacity(0.84), location: fade * 0.75),
						.init(color: .black, location: fade),
						.init(color: .black, location: 1 - fade),
						.init(color: .black.opacity(0.84), location: 1 - fade * 0.75),
						.init(color: .black.opacity(0.16), location: 1 - fade * 0.25),
						.init(color: .clear, location: 1),
					],
					startPoint: .leading,
					endPoint: .trailing
				)
			}
		}
	}

	private var navigation: some View {
		HStack(spacing: 12) {
			arrow(-1)
			HStack(spacing: 0) {
				ForEach(browsers.indices, id: \.self) { index in
					Button {
						turn(to: closest(index))
					} label: {
						Circle()
							.fill(.primary.opacity(index == selected ? 0.78 : 0.20))
							.frame(width: 6, height: 6)
							.frame(width: 16, height: 26)
							.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.help(browsers[index].name)
					.accessibilityLabel(Text(verbatim: browsers[index].name))
					.accessibilityAddTraits(index == selected ? .isSelected : [])
					.keyboardShortcut(shortcut(index))
				}
			}
			arrow(1)
		}
	}

	private var drag: some Gesture {
		DragGesture(minimumDistance: 5)
			.onChanged { value in
				if dragOrigin == nil {
					snap?.cancel()
					ignoresMomentum = true
					dragOrigin = position
				}
				track((dragOrigin ?? position) - value.translation.width / pitch)
			}
			.onEnded { value in
				let speed = value.predictedEndTranslation.width - value.translation.width
				let projection = position - max(-1.4, min(1.4, speed / 260))
				dragOrigin = nil
				turn(to: Int(projection.rounded()))
			}
	}

	private var pitch: CGFloat { OnboardingFolderArc.strideLength * scale }

	private func folder(
		_ browser: OnboardingImportSummary.Browser,
		selected: Bool,
		distance: CGFloat,
		action: @escaping () -> Void
	) -> some View {
		let status: String = switch browser.status {
		case .defaultBrowser: .localized(.appUI.onboarding.makeItYours.status.defaultBrowser)
		case .usedMostRecently: .localized(.appUI.onboarding.makeItYours.status.recent)
		case .onThisMac: .localized(.appUI.onboarding.makeItYours.status.found)
		case .unsupported: .localized(.appUI.onboarding.makeItYours.status.unsupported)
		}

		return Button(action: action) {
			OnboardingGlassFolder(browser: browser, distance: distance)
		}
		.buttonStyle(.plain)
		.help(status)
		.accessibilityLabel(Text(verbatim: browser.name))
		.accessibilityValue(Text(verbatim: status))
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	private func shortcut(_ index: Int) -> KeyboardShortcut? {
		guard index < 9 else { return nil }

		return .init(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
	}

	private func arrow(_ delta: Int) -> some View {
		Button { turn(to: nearest + delta) } label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
		}
		.buttonStyle(.arxRaised(.square, size: .small))
		.accessibilityLabel(
			delta < 0
			? Text(localized: .appUI.onboarding.makeItYours.previousBrowser)
			: Text(localized: .appUI.onboarding.makeItYours.nextBrowser)
		)
	}

	private func index(_ slot: Int) -> Int {
		let count = browsers.count
		return (slot % count + count) % count
	}

	private func closest(_ target: Int) -> Int {
		let count = browsers.count
		var steps = target - index(nearest)
		if steps > count / 2 { steps -= count }
		if steps < -(count - 1) / 2 { steps += count }
		return nearest + steps
	}

	private func settle(at slot: Int) {
		snap?.cancel()
		ignoresMomentum = true
		withAnimation(spring) { position = CGFloat(slot) }
	}

	private func turn(to slot: Int) {
		settle(at: slot)
		select(browsers[index(slot)].id)
	}

	private func track(_ value: CGFloat) {
		let previous = nearest
		position = value
		if nearest != previous {
			select(browsers[index(nearest)].id)
		}
	}

	private func scroll(
		_ delta: CGFloat,
		precise: Bool,
		momentum: Bool
	) {
		guard dragOrigin == nil, !momentum || !ignoresMomentum else { return }
		guard precise else {
			turn(to: nearest + (delta < 0 ? 1 : -1))
			return
		}

		ignoresMomentum = false
		snap?.cancel()
		track(position - delta / pitch)
		snap = Task { @MainActor in
			do {
				try await Task.sleep(for: .milliseconds(110))
			} catch {
				return
			}
			withAnimation(spring) { position = position.rounded() }
		}
	}
}

/// At full size, 163 points between folder centers leaves room for
/// the 144-point fronts and the lifted papers during a turn.
private struct OnboardingFolderArc: ViewModifier, Animatable {
	fileprivate static let strideLength: CGFloat = 163
	private static let radius: CGFloat = 2160

	private var distance: CGFloat
	private let count: Int
	private let scale: CGFloat

	fileprivate init(
		distance: CGFloat,
		count: Int,
		scale: CGFloat
	) {
		self.distance = distance
		self.count = count
		self.scale = scale
	}

	internal nonisolated var animatableData: CGFloat {
		get { distance }
		set { distance = newValue }
	}

	internal func body(content: Content) -> some View {
		let angle = distance * Self.strideLength / Self.radius
		let size = 1.015 - min(0.09, 0.012 * distance * distance)

		// With fewer than seven browsers, fade the duplicate on the far
		// side of the ring. Never show a second copy of the selected folder.
		let center: CGFloat = count.isMultiple(of: 2) ? 0.5 : 0
		let opacity = min(1, max(0, CGFloat(count + 1) / 2 - abs(distance - center)))
		content
			.scaleEffect(size * scale)
			.rotationEffect(.radians(Double(angle)))
			.opacity(opacity)
			.offset(
				x: Self.radius * scale * sin(angle),
				y: (Self.radius * (1 - cos(angle)) - 19) * scale
			)
	}
}

/// Capture only the wheel's scroll events, including over SwiftUI buttons.
/// Clicks, drags, events in sheets and other windows keep their usual routing.
private struct OnboardingImportScrollInput: NSViewRepresentable {
	private let scroll: (CGFloat, Bool, Bool) -> Void

	fileprivate init(scroll: @escaping (CGFloat, Bool, Bool) -> Void) {
		self.scroll = scroll
	}

	internal func makeNSView(context: Context) -> Surface { Surface() }

	internal func sizeThatFits(
		_ proposal: ProposedViewSize,
		nsView: Surface,
		context: Context
	) -> CGSize? {
		proposal.replacingUnspecifiedDimensions()
	}

	internal func updateNSView(
		_ surface: Surface,
		context: Context
	) {
		surface.receive = scroll
	}

	internal final class Surface: NSView {
		internal var receive: ((CGFloat, Bool, Bool) -> Void)?
		private var monitor: Any?

		internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

		internal override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let monitor = self.monitor { NSEvent.removeMonitor(monitor) }
			self.monitor = nil
			guard self.window != nil else { return }

			self.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
				guard
					let self,
					let window = self.window,
					event.window === window,
					window.isKeyWindow,
					window.attachedSheet == nil,
					!self.isHiddenOrHasHiddenAncestor,
					self.visibleRect.contains(self.convert(event.locationInWindow, from: nil)),
					!event.phase.contains(.cancelled)
				else { return event }

				let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
				? event.scrollingDeltaX
				: event.scrollingDeltaY
				if delta != 0 {
					self.receive?(delta, event.hasPreciseScrollingDeltas, !event.momentumPhase.isEmpty)
				}
				return nil
			}
		}
	}
}

private struct OnboardingGlassFolder: View {
	private let browser: OnboardingImportSummary.Browser
	private let distance: CGFloat

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var hovered: Bool

	fileprivate init(
		browser: OnboardingImportSummary.Browser,
		distance: CGFloat
	) {
		self.browser = browser
		self.distance = distance
		self._hovered = .init(initialValue: false)
	}

	private var tint: Color {
		switch browser.id {
		case "search": Color(
			red: 0.43,
			green: 0.49,
			blue: 0.60
		)
		case "safari": Color(
			red: 0.13,
			green: 0.60,
			blue: 0.98
		)
		case "chrome": Color(
			red: 0.98,
			green: 0.62,
			blue: 0.10
		)
		case "arc": Color(
			red: 0.54,
			green: 0.36,
			blue: 0.97
		)
		case "dia": Color(
			red: 0.08,
			green: 0.72,
			blue: 0.67
		)
		case "yab": Color(
			red: 0.96,
			green: 0.37,
			blue: 0.47
		)
		case "helium": Color(
			red: 0.22,
			green: 0.67,
			blue: 0.86
		)
		case "ardia": Color(
			red: 0.30,
			green: 0.73,
			blue: 0.47
		)
		case "cra": Color(
			red: 0.95,
			green: 0.43,
			blue: 0.18
		)
		default: .accentColor
		}
	}

	internal var body: some View {
		VStack(spacing: 10) {
			ZStack(alignment: .bottom) {
				back
				ForEach(0..<3, id: \.self) { index in
					sheet(index)
				}
				front
				OnboardingImportIcon(icon: browser.icon, size: 76)
					.shadow(
						color: .black.opacity(0.14),
						radius: 5,
						y: 4
					)
					.offset(y: hovered ? -11 : -6)
			}
			.frame(
				width: 144,
				height: 122,
				alignment: .bottom
			)
			.offset(y: hovered ? -4 : 0)

			Text(verbatim: browser.name)
				.font(.system(size: 15, weight: distance < 0.5 ? .semibold : .medium))
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.frame(width: 144)
				.opacity(max(0, min(1, (2.70 - distance) * 2.5)))
		}
		.contentShape(.rect)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.10), value: hovered)
	}

	private var back: some View {
		ZStack(alignment: .topLeading) {
			RoundedRectangle(cornerRadius: 10)
				.fill(tint.gradient)
				.frame(width: 62, height: 30)
				.offset(y: -11)
			RoundedRectangle(cornerRadius: 13)
				.fill(tint.gradient)
				.frame(width: 140, height: 102)
		}
		.shadow(
			color: tint.opacity(0.22),
			radius: 11,
			y: 7
		)
		.shadow(
			color: .black.opacity(0.10),
			radius: 6,
			y: 5
		)
	}

	private var front: some View {
		let shape = RoundedRectangle(cornerRadius: 13)

		// A system glass layer is composited in window coordinates and can
		// paint beyond the folder's rotated bounds. Keep the front local.
		return shape
			.fill(LinearGradient(
				colors: [tint.opacity(0.32), tint.opacity(0.86)],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			))
			.background(tint.opacity(0.39), in: shape)
			.overlay {
				shape.fill(LinearGradient(
					stops: [
						.init(color: .white.opacity(hovered ? 0.46 : 0.30), location: 0),
						.init(color: .white.opacity(0.06), location: 0.36),
						.init(color: .clear, location: 0.51),
						.init(color: tint.opacity(0.19), location: 0.72),
						.init(color: .white.opacity(0.24), location: 1),
					],
					startPoint: .topLeading,
					endPoint: .bottomTrailing
				))
			}
			.overlay { shape.strokeBorder(tint.opacity(0.28), lineWidth: 3).blur(radius: 1) }
			.overlay {
				shape.strokeBorder(
					LinearGradient(
						colors: [.white.opacity(0.8), .white.opacity(0.14), .white.opacity(0.4)],
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					),
					lineWidth: 1.1
				)
			}
			.frame(width: 144, height: 85)
			.scaleEffect(
				x: 1,
				y: hovered ? 0.95 : 1,
				anchor: .bottom
			)
	}

	private func sheet(_ index: Int) -> some View {
		RoundedRectangle(cornerRadius: 8)
			.fill(.white.gradient)
			.overlay {
				RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.9))
			}
			.frame(width: 126, height: 85)
			.shadow(
				color: .black.opacity(0.16),
				radius: 2,
				y: -1
			)
			.rotationEffect(.degrees(Double(index - 1) * (hovered ? 6 : 2)))
			.offset(y: CGFloat(index) * 5 - (hovered ? 30 : 21))
	}
}

internal struct OnboardingImportIcon: View {
	private let icon: NSImage?
	private let size: CGFloat

	internal init(
		icon: NSImage?,
		size: CGFloat
	) {
		self.icon = icon
		self.size = size
	}

	internal var body: some View {
		Group {
			if let icon {
				Image(nsImage: icon)
					.resizable()
					.interpolation(.high)
					.scaledToFit()

			} else {
				Image(systemName: "globe")
					.font(.system(size: size * 0.60, weight: .medium))
					.foregroundStyle(.secondary)
			}
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
}
