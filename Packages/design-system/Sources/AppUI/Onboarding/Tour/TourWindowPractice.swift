import BrowserCore
import SwiftUI

/// A small desktop entirely within the tour. Dragging, pinning, changing a
/// profile or closing a page acts only on this sample, never a real window.
internal struct TourWindowPractice: View {
	private typealias Sample = TourPractice.Profile
	private typealias Metrics = BrowserMetrics.LittleArx

	private let practice: TourPractice
	private let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.colorScheme)
	private var scheme

	@SwiftUI.State
	private var corner: UnitPoint = .bottomTrailing

	@SwiftUI.State
	private var drag: CGSize?

	internal init(
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.practice = practice
		self.send = send
	}

	internal var body: some View {
		GeometryReader { area in
			desktop(area.size)
		}
		.coordinateSpace(name: "tour-desktop")
		.animation(reduceMotion ? nil : .smooth(duration: 0.32), value: practice.window != nil)
		.animation(reduceMotion ? nil : .smooth(duration: 0.25), value: practice.choosingProfile)
		.animation(reduceMotion ? nil : .smooth(duration: 0.30), value: practice.picture)
		.onChange(of: practice.picture) { _, _ in drag = nil }
	}

	private var invitation: URL? { URL(string: "https://\(TourSample.notesLink)") }

	private var message: some View {
		let available: Bool = practice.window == nil && !practice.choosingProfile
		let prompt: Bool = practice.window != nil && !practice.picture && !practice.pinned
			&& !practice.behind && !practice.recalled

		return VStack(spacing: 0) {
			HStack(spacing: 10) {
				TourWindowLights()
				Image(systemName: "message")
				Text(localized: .appUI.chat.infoMessages)
					.font(.system(size: 13, weight: .semibold))
				Spacer()
			}
			.padding(.leading, 12)
			.frame(height: 42)
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					TourRosette()
						.foregroundStyle(scheme == .dark ? Color.black : Color.white)
						.frame(width: 35, height: 35)
						.padding(4)
						.background(Color.tourLink(in: scheme), in: .circle)
					Text(localized: .appUI.onboarding.tour.sample.chat.person1)
						.font(.system(size: 17, weight: .semibold))
				}
				.padding(.bottom, 10)
				Text(localized: .appUI.onboarding.tour.sample.chat.message)
					.font(.system(size: 23, weight: .semibold))
					.tracking(-0.45)
					.lineLimit(2)
					.minimumScaleFactor(0.82)
				Button {
					send(.openRunway)
				} label: {
					HStack(spacing: 6) {
						Text(verbatim: TourSample.notesLink).underline()
						Image(systemName: "arrow.up.right").imageScale(.small)
					}
					.font(.system(size: 15, weight: .medium))
					.foregroundStyle(Color.tourLink(in: scheme))
					.padding(.horizontal, 10)
					.frame(height: 34)
					.background(Color.tourLink(in: scheme).opacity(0.08), in: .rect(cornerRadius: 9))
				}
				.buttonStyle(.plain)
				.tourTarget(available)
				.accessibilityAddTraits(.isLink)
				.disabled(!available)
				.accessibilityHidden(!available)
				.padding(.top, 6)
			}
			.padding(.horizontal, 34)
			.frame(
				maxWidth: .infinity,
				maxHeight: .infinity,
				alignment: .leading
			)
			.tourPaper()
			.browserPageCard(cornerRadius: TourPracticeChrome.pageRadius)
			.padding([.horizontal, .bottom], TourLayout.pageInset)
		}
		.practiceChrome(tint: .init(hue: 210, intensity: 0.08))
		.tourTarget(prompt, radius: TourPracticeChrome.radius)
		.overlay {
			if practice.window != nil && !practice.picture {
				Button {
					send(.focusMessage)
				} label: {
					Color.clear.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized(.appUI.chat.infoMessages))
			}
		}
	}

	private func desktop(_ size: CGSize) -> some View {
		let width: CGFloat = min(592, size.width - Metrics.Runway.compactWidth - 40)
		let messageSize: CGSize = .init(width: width, height: min(326, size.height * 0.7))
		let horizontal: CGFloat = (size.width - messageSize.width) / 2 - 8
		let vertical: CGFloat = (size.height - messageSize.height) / 2 - 6
		let hasWindow: Bool = practice.window != nil
		let messageOffset: CGSize = .init(
			width: hasWindow ? -horizontal : (practice.choosingProfile ? -(Metrics.Runway.compactWidth + 32) / 2 : 0),
			height: hasWindow ? vertical : 0
		)

		return ZStack {
			message
				.frame(width: messageSize.width, height: messageSize.height)
				.offset(messageOffset)
				.zIndex(practice.behind ? 2 : 0)
			if practice.choosingProfile, let invitation {
				TourRunway(
					url: invitation,
					selection: practice.profile,
					send: send
				)
					.offset(x: (messageSize.width + 32) / 2)
					.transition(.scale(scale: 0.94, anchor: .leading).combined(with: .opacity))
			}
			if let profile = practice.window {
				let window: CGSize = practice.picture
				? CGSize(width: 408, height: 232)
				: CGSize(width: min(722, size.width * 0.73), height: min(368, size.height * 0.79))
				let limits: CGSize = .init(
					width: (size.width - window.width) / 2 - 8,
					height: (size.height - window.height) / 2 - 6
				)
				let resting: CGSize = practice.picture
				? position(.zero, limits: limits)
				: CGSize(width: limits.width, height: -limits.height)
				little(profile)
					.frame(width: window.width, height: window.height)
					.practiceChrome()
					.simultaneousGesture(dragPicture(limits: limits), isEnabled: practice.picture)
					.offset(drag ?? resting)
					.zIndex(1)
					.transition(.scale(scale: 0.94, anchor: .leading).combined(with: .opacity))
			}
		}
		.frame(width: size.width, height: size.height)
	}

	private func little(_ profile: Sample) -> some View {
		VStack(spacing: 0) {
			if practice.picture {
				PagePictureInPictureHeader(
					url: invitation,
					isLoading: false,
					onReturnToTab: { send(.togglePicture) },
					onCloseTab: { send(.closeWindow) },
					onBack: nil,
					onForward: nil,
					onCopy: {},
					profilePicker: { picker(profile) },
					dragArea: { Color.clear.contentShape(.rect) }
				)
				.background {
					Button(String.localized(.appUI.pagePicture.backToTab)) { send(.togglePicture) }
						.keyboardShortcut("p", modifiers: [.option, .command])
						.focusable(false)
						.opacity(0)
						.allowsHitTesting(false)
						.accessibilityHidden(true)
				}
			} else {
				header(profile)
			}
			TourReleaseNotes(compact: practice.picture)
				.frame(
					maxWidth: .infinity,
					maxHeight: .infinity,
					alignment: .topLeading
				)
				.tourPaper()
				.browserPageCard(cornerRadius: TourPracticeChrome.pageRadius)
				.padding([.horizontal, .bottom], TourLayout.pageInset)
				.contentShape(.rect)
				.onTapGesture { if practice.messageFocused { send(.bringForward) } }
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(String.localized(.appUI.routing.littleArx))
	}

	private func header(_ profile: Sample) -> some View {
		HStack(spacing: 6) {
			TourWindowLights()
				.saturation(practice.messageFocused ? 0 : 1)
				.overlay(alignment: .leading) {
					Button {
						send(.closeWindow)
					} label: {
						Color.clear.frame(width: 21, height: 24).contentShape(.rect)
					}
					.buttonStyle(.plain)
					.offset(x: 1)
					.accessibilityLabel(String.localized(.appUI.common.close))
				}
				.padding(.leading, Metrics.windowControlsInset)
			LittleWindowPinButton(
				keepOnTop: .init(isOn: practice.pinned) { send(.togglePin) }
			)
			.tourTarget(practice.pinned ? !practice.completed : practice.behind || practice.recalled)
			URLBar(
				url: invitation,
				height: Metrics.addressHeight,
				centersAddress: true,
				prominentActions: true,
				leading: AnyView(picker(profile)),
				onActivate: nil,
				onCopy: {}
			)
			.frame(minWidth: Metrics.addressMinimumWidth, maxWidth: .infinity)
			Button {
				send(.togglePicture)
			} label: {
				Image(systemName: "pip.enter")
			}
			.buttonStyle(BrowserToolbarButtonStyle())
			.help(String.localized(.appUI.pagePicture.command))
			.accessibilityLabel(String.localized(.appUI.pagePicture.command))
			.keyboardShortcut("p", modifiers: [.option, .command])
		}
		.padding(.horizontal, Metrics.headerPadding)
		.frame(height: Metrics.toolbarHeight)
	}

	private func picker(_ profile: Sample) -> some View {
		LittleWindowProfilePicker(
			options: Sample.allCases.map {
				.init(
					id: $0.option.id,
					name: $0.option.name,
					isEnabled: true
				)
			},
			currentID: profile.option.id,
			onSelect: { id in
				if let option = Sample.allCases.first(where: { $0.option.id == id }) { send(.openWindow(option)) }
			}
		)
	}

	private func position(
		_ shift: CGSize,
		limits: CGSize
	) -> CGSize {
		let x: CGFloat = corner.x == 0 ? -limits.width : limits.width
		let y: CGFloat = corner.y == 0 ? -limits.height : limits.height
		return .init(
			width: min(limits.width, max(-limits.width, x + shift.width)),
			height: min(limits.height, max(-limits.height, y + shift.height))
		)
	}

	private func dragPicture(limits: CGSize) -> some Gesture {
		DragGesture(minimumDistance: 2, coordinateSpace: .named("tour-desktop"))
			.onChanged { value in
				drag = position(value.translation, limits: limits)
			}
			.onEnded { value in
				let landing: CGSize = position(value.predictedEndTranslation, limits: limits)
				withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.04)) {
					corner = .init(x: landing.width >= 0 ? 1 : 0, y: landing.height >= 0 ? 1 : 0)
					drag = nil
				}
			}
	}
}

private struct TourReleaseNotes: View {
	private let compact: Bool

	@Environment(\.colorScheme)
	private var scheme

	internal init(compact: Bool) {
		self.compact = compact
	}

	internal var body: some View {
		HStack(spacing: compact ? 12 : 24) {
			VStack(alignment: .leading, spacing: compact ? 6 : 12) {
				Text(localized: .appUI.onboarding.defaultBrowser.sample.title)
					.font(.system(size: compact ? 21 : 30, weight: .semibold))
					.tracking(-0.5)
				Text(localized: .appUI.onboarding.defaultBrowser.sample.summary)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
				if !compact {
					VStack(alignment: .leading, spacing: 7) {
						Text(localized: .appUI.onboarding.defaultBrowser.sample.item1)
						Text(localized: .appUI.onboarding.defaultBrowser.sample.item2)
						Text(localized: .appUI.onboarding.defaultBrowser.sample.item3)
					}
				}
			}
			.font(.system(size: compact ? 12 : 14))
			.frame(maxWidth: .infinity, alignment: .leading)
			let side: CGFloat = compact ? 116 : 194
			TourRosette()
				.foregroundStyle(Color.tourLink(in: scheme))
				.frame(width: side, height: side)
		}
		.padding(.horizontal, compact ? 18 : 30)
		.frame(maxHeight: .infinity)
	}
}

/// The same mark connects the sender with the page opened from the message.
private struct TourRosette: View {
	internal var body: some View {
		Canvas { context, size in
			let ellipse = Path(ellipseIn: CGRect(
				x: -size.width * 0.47,
				y: -size.height * 0.17,
				width: size.width * 0.94,
				height: size.height * 0.34
			))
			context.translateBy(x: size.width / 2, y: size.height / 2)
			for _ in 0..<13 {
				context.stroke(
					ellipse,
					with: .foreground,
					lineWidth: size.width * 0.014
				)
				context.rotate(by: .degrees(180 / 13))
			}
		}
		.accessibilityHidden(true)
	}
}
