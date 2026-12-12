import AppKit
import BrowserCore
import SwiftUI

/// The app windows and web page are views in the exercise. The fictional address
/// is drawn by the real controls and never submitted for navigation or copying.
internal struct TourWindowPractice: View {
	private typealias Sample = TourPractice.Profile
	private enum Stage { case mail, runway, little }
	private static let invitation: URL = URL(string: "https://studio.example/open")!

	private let practice: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	@Environment(\.colorScheme)
	private var scheme

	@Environment(\.appearsActive)
	private var appearsActive

	@FocusState
	private var searching: Bool

	@SwiftUI.State
	private var query: String = ""

	@SwiftUI.State
	private var spacesShown: Bool = false

	@SwiftUI.State
	private var didCopy: Bool = false

	@SwiftUI.State
	private var linkHovered: Bool = false

	@SwiftUI.State
	private var openedSpace: String?

	@SwiftUI.State
	private var commandAlone: Bool = false

	@SwiftUI.State
	private var rightCorner: Bool = true

	@SwiftUI.State
	private var bottomCorner: Bool = true

	@SwiftUI.State
	private var closeHovered: Bool = false

	internal init(
		practice: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.practice = practice
		self.motion = motion
		self.send = send
	}

	private var stage: Stage {
		if practice.choosingProfile { return .runway }
		return practice.window == nil ? .mail : .little
	}

	private var profiles: [RunwayOption] { Sample.allCases.map(\.option) }
	private var destination: RunwayOption { (practice.window ?? .personal).option }
	private var floats: Bool { practice.pinned }
	private var mailFocused: Bool { practice.messageFocused }
	private var recalled: Bool { practice.recalled }
	private var finished: Bool { practice.completed }
	private var pip: Bool { practice.picture }
	private var behind: Bool { practice.behind }

	private var options: [RunwayOption] {
		let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
		return profiles.filter {
			term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.spaceName.localizedCaseInsensitiveContains(term)
		}
	}

	private var selectedID: Profile.ID? {
		options.first { $0.id == practice.profile?.option.id }?.id ?? options.first?.id
	}

	private var focusedMail: Bool { stage == .mail || (stage == .little && mailFocused) }
	private var targetMail: Bool {
		guard
			stage == .little,
			!pip,
			!mailFocused
		else { return false }
		return floats ? finished : !recalled
	}
	private var targetPin: Bool {
		stage == .little && !pip && !targetMail
	}
	private var caption: String? {
		if didCopy { return String.localized(.appUI.onboarding.tour.mail.copied) }
		if let openedSpace { return String.localized(.appUI.onboarding.tour.mail.opened(openedSpace)) }
		return nil
	}
	private var heading: String {
		switch stage {
		case .mail:
			return String.localized(.appUI.onboarding.tour.mail.title)

		case .runway:
			return String.localized(.appUI.onboarding.tour.mail.profileTitle)

		case .little:
			if pip { return String.localized(.appUI.onboarding.tour.mail.pictureTitle) }
			if behind { return String.localized(.appUI.onboarding.tour.mail.behindTitle) }
			if floats && finished { return String.localized(.appUI.onboarding.tour.mail.pinnedTitle) }
			if floats { return String.localized(.appUI.onboarding.tour.mail.unpinTitle) }
			return recalled ? String.localized(.appUI.onboarding.tour.mail.repinTitle) : String.localized(.appUI.onboarding.tour.mail.focusTitle)
		}
	}

	private var detail: String {
		if let caption { return caption }
		switch stage {
		case .mail:
			return String.localized(.appUI.onboarding.tour.mail.detail)

		case .runway:
			return String.localized(.appUI.onboarding.tour.mail.profileDetail)

		case .little:
			if pip { return String.localized(.appUI.onboarding.tour.mail.pictureDetail) }
			if behind { return String.localized(.appUI.onboarding.tour.mail.behindDetail) }
			if floats && finished { return mailFocused ? String.localized(.appUI.onboarding.tour.mail.focusedDetail) : String.localized(.appUI.onboarding.tour.mail.pinnedDetail) }
			if floats { return String.localized(.appUI.onboarding.tour.mail.unpinDetail(destination.name)) }
			if recalled { return String.localized(.appUI.onboarding.tour.mail.repinDetail) }
			return String.localized(.appUI.onboarding.tour.mail.focusDetail)
		}
	}

	internal var body: some View {
		VStack(spacing: 0) {
			VStack(spacing: 7) {
				Text(heading)
					.font(.system(size: 30, weight: .semibold)).tracking(-0.9)
				Text(detail)
					.font(.system(size: 15)).foregroundStyle(.secondary)
			}
			.multilineTextAlignment(.center)
			.contentTransition(.opacity)
			.frame(width: 840, height: 74)

			GeometryReader { proxy in
				stageView(LinkDesktop(proxy.size))
					.coordinateSpace(name: "link-demo")
			}
			actions.frame(maxWidth: 832).frame(height: 48)
		}
		.frame(maxWidth: 1156, maxHeight: 657)
		.focusEffectDisabled()
		.background {
			if stage != .little {
				// ⌥⌘A is Arx's default. The second chord is a demo-only alias.
				// Neither shortcut is registered outside this lesson.
				ZStack {
					Button(String.localized(.appUI.onboarding.tour.mail.openInvitation), action: openSample)
						.keyboardShortcut("a", modifiers: [.option, .command])
					Button(String.localized(.appUI.onboarding.tour.mail.openInvitation), action: openSample)
						.keyboardShortcut("a", modifiers: [.shift, .command])
				}
				.focusable(false)
				.opacity(0)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
			}
		}
		.animation(motion ? .smooth(duration: 0.32) : nil, value: stage)
		.animation(motion ? .smooth(duration: 0.24) : nil, value: mailFocused)
		.animation(motion ? .smooth(duration: 0.22) : nil, value: floats)
		.animation(motion ? .smooth(duration: 0.36) : nil, value: pip)
		.transaction { if !motion { $0.disablesAnimations = true } }
		.onChange(of: stage) { _, now in
			if now != .runway {
				searching = false
				query = ""
			}
			if now != .little {
				spacesShown = false
				closeHovered = false
				commandAlone = false
			}
			if now == .mail {
				rightCorner = true
				bottomCorner = true
			}
		}
		.onChange(of: pip) {
			commandAlone = false
			spacesShown = false
			clearFeedback()
		}
		.onChange(of: query) { _, _ in
			guard stage == .runway else { return }
			let first = options.first.flatMap { Sample(id: $0.id) }
			send(.highlightProfile(first, keyboard: false))
		}
		.onDisappear { query = "" }
		.onModifierKeysChanged(mask: [.command, .control, .option, .shift], initial: false) { previous, current in

			// A bare Command recalls the window on release. Another modifier
			// cancels the gesture, including when Command precedes Option in ⌥⌘P.
			let recall = commandAlone && previous == .command && current.isEmpty
			commandAlone = false
			guard appearsActive, behind else { return }
			if previous.isEmpty && current == .command { commandAlone = true }
			if recall { bringForward() }
		}
		.task(id: caption) {
			guard caption != nil else { return }
			do { try await Task.sleep(for: .seconds(2)) } catch { return }
			guard !Task.isCancelled else { return }
			clearFeedback()
		}
	}

	@ViewBuilder
	private var actions: some View {
		if stage == .mail {
			Button(action: openSample) {
				HStack(spacing: 10) {
					Label(String.localized(.appUI.links.openInLittleArx), systemImage: "macwindow")
					ChromeKeyHint("⌥⌘A")
				}
			}
			.buttonStyle(.arx(.secondary))
			.accessibilityIdentifier("sample-little-open")
		} else if stage == .runway {
			if let option = options.first(where: { $0.id == selectedID }) {
				Button {
					profileTapped(option.id)
				} label: {
					HStack(spacing: 10) {
						Label(
							String.localized(.appUI.onboarding.tour.mail.openIn(option.name)),
							systemImage: option.isIncognito ? "eyeglasses" : "arrow.up.right"
						)
						ChromeKeyHint("⌥⌘A")
					}
				}.buttonStyle(.arx(.secondary))
			}
		} else if stage == .little {
			ZStack {
				HStack {
					Button(action: chooseAgain) {
						Label(
							String.localized(.appUI.onboarding.tour.mail.change),
							systemImage: "arrow.uturn.backward"
						)
					}.buttonStyle(.arx(.plain))
					Spacer()
					Button(action: togglePiP) {
						HStack(spacing: 9) {
							Label(
								pip ? String.localized(.appUI.onboarding.tour.mail.exitPicture) : String.localized(.appUI.onboarding.tour.mail.tryPicture),
								systemImage: pip ? "pip.exit" : "pip.enter"
							)
							ChromeKeyHint("⌥⌘P")
						}
					}
					.buttonStyle(.arx(.plain))
					.keyboardShortcut(KeyboardShortcut("p", modifiers: [.option, .command]))
					.accessibilityIdentifier("sample-page-pip")
				}
				if pip {
					Label(String.localized(.appUI.onboarding.tour.mail.picture), systemImage: "pip")
						.font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
				} else if behind {
					Button(action: bringForward) {
						Label(String.localized(.appUI.onboarding.tour.mail.bring), systemImage: "command")
					}.buttonStyle(.arx(.secondary))
				} else if !floats && !recalled {
					Button(action: focusMail) {
						Label(String.localized(.appUI.onboarding.tour.mail.focus), systemImage: "envelope")
					}.buttonStyle(.arx(.secondary))
				} else if finished && floats {
					Button(action: focusMail) {
						Label(
							mailFocused ? String.localized(.appUI.onboarding.tour.mail.focused) : String.localized(.appUI.onboarding.tour.mail.focus),
							systemImage: "envelope"
						)
					}.buttonStyle(.arx(.secondary)).disabled(mailFocused)
				} else {
					Button(action: togglePin) {
						Label(
							floats ? String.localized(.appUI.onboarding.tour.mail.unpin) : String.localized(.appUI.onboarding.tour.mail.pin),
							systemImage: floats ? "pin.slash" : "pin.fill"
						)
					}.buttonStyle(.arx(.secondary))
				}
			}
		}
	}

	private var presentation: AnyTransition {
		motion ? .scale(scale: 0.965).combined(with: .opacity) : .identity
	}

	private var studioInk: Color {
		scheme == .dark ? Color(
			red: 0.68,
			green: 0.80,
			blue: 1
		) : Color(
			red: 0.10,
			green: 0.24,
			blue: 0.84
		)
	}

	private var studioPaper: Color {
		scheme == .dark ? Color(
			red: 0.08,
			green: 0.12,
			blue: 0.23
		) : Color(
			red: 0.965,
			green: 0.965,
			blue: 0.935
		)
	}

	private var lights: some View {
		SampleWindowButtons()
			.frame(width: BrowserMetrics.Toolbar.windowControlsWidth, height: 16)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}

	private var invitationLabel: some View {
		HStack(spacing: 4) {
			Text(verbatim: "studio.example/open").underline()
			Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .medium))
		}
		.font(.system(size: 15, weight: .medium))
		.foregroundStyle(studioInk)
		.padding(.vertical, 7)
		.padding(.horizontal, 10)
		.background(
			studioInk.opacity(linkHovered ? 0.15 : 0.065),
			in: .rect(cornerRadius: 9, style: .continuous)
		)
		.overlay {
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.strokeBorder(studioInk.opacity(linkHovered ? 0.56 : 0.22))
		}
		.contentShape(.rect)
		.padding(.top, 16)
	}

	// Runway's clear button shares a binding with normal typing.
	private var runwayQuery: Binding<String> {
		Binding { query } set: { next in
			let cleared = stage == .runway && !query.isEmpty && next.isEmpty
			if cleared && NSApp.currentEvent?.type == .leftMouseUp { OnboardingSounds.shared.play(.skip) }
			query = next
		}
	}

	private var runway: some View {
		RunwayView(
			appearance: .compact,
			url: Self.invitation,
			options: options,
			selectedID: selectedID,
			query: runwayQuery,
			isSearching: $searching,
			onOpen: profileTapped,
			onDrop: { dropLink() }
		)
		.autocorrectionDisabled()
		.writingToolsBehavior(.disabled)
		.focusEffectDisabled()
		.task {
			// Give the field focus once Runway has joined the view hierarchy.
			await Task.yield()
			guard !Task.isCancelled, stage == .runway else { return }
			searching = true
			do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
			if !Task.isCancelled && stage == .runway && !searching { searching = true }
		}
		.onKeyPress(.upArrow) { move(-1) }
		.onKeyPress(.downArrow) { move(1) }
		.onSubmit { send(.confirm) }
		.onKeyPress(.return) {
			send(.confirm)
			return .handled
		}
		.onExitCommand { dropLink() }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(String.localized(.appUI.routing.pickProfile))
		.background { shortcuts }
	}

	// Register the profile keys shown by RunwayView without taking keyboard
	// focus out of its own search field. Only demo rows can be activated.
	private var shortcuts: some View {
		ZStack {
			ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
				Button(option.name) { profileTapped(option.id) }
					.keyboardShortcut(
						KeyEquivalent(Character(String(option.isIncognito ? 0 : index + 1))),
						modifiers: .command
					)
			}
			Button(String.localized(.appUI.onboarding.tour.mail.previous)) {
				_ = move(-1)
			}
			.keyboardShortcut(.upArrow, modifiers: [])
			Button(String.localized(.appUI.onboarding.tour.mail.next)) {
				_ = move(1)
			}
			.keyboardShortcut(.downArrow, modifiers: [])
			Button(String.localized(.appUI.onboarding.tour.mail.drop)) {
				dropLink()
			}
			.keyboardShortcut(.cancelAction)
			Button(String.localized(.appUI.onboarding.tour.mail.copy)) { dropLink(copied: true) }
				.keyboardShortcut("c", modifiers: [.shift, .command])
		}
		.focusable(false)
		.opacity(0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	// The sample lights never control the actual app window. The red one
	// closes only the invitation, even when the demo has Mail in front.
	private var littleLights: some View {
		lights
			.saturation(mailFocused && !closeHovered ? 0 : 1)
			.overlay(alignment: .leading) {
				Button(action: closeInvitation) {
					Image(systemName: "xmark")
						.font(.system(size: 7.5, weight: .bold))
						.foregroundStyle(.black.opacity(closeHovered ? 0.62 : 0))
						.frame(width: 22, height: 24)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.offset(x: -4)
				.onHover { closeHovered = $0 }
				.help(String.localized(.appUI.onboarding.tour.mail.close))
				.accessibilityLabel(String.localized(.appUI.onboarding.tour.mail.close))
				.accessibilityIdentifier("sample-little-close")
			}
	}

	// LittleWindowHeader's .windowControls moves the host NSWindow's actual
	// traffic lights. Compose its controls in place so the demo keeps its own.
	private var littleHeader: some View {
		HStack(spacing: 6) {
			littleLights
				.frame(width: BrowserMetrics.Toolbar.windowControlsWidth)
				.padding(.leading, BrowserMetrics.LittleArx.windowControlsInset)
			LittleWindowPinButton(keepOnTop: .init(isOn: floats, toggle: togglePin))
				.overlay {
					if targetPin {
						GuideTarget(motion: motion, radius: 9).transition(.identity)
					}
				}
			URLBar(
				url: Self.invitation,
				height: BrowserMetrics.LittleArx.addressHeight,
				centersAddress: true,
				prominentActions: true,
				leading: AnyView(profilePicker),
				onActivate: nil,
				onCopy: simulatedCopy
			)
			.frame(minWidth: BrowserMetrics.LittleArx.addressMinimumWidth, maxWidth: .infinity)
			.layoutPriority(1)
			ChromeSplitButton(
				height: BrowserMetrics.LittleArx.addressHeight,
				moreHelp: String.localized(.appUI.onboarding.tour.mail.choose),
				shortcut: .init("o", modifiers: .command),
				action: { spaceTapped(destination) },
				onMore: { setSpacesShown(!spacesShown) }
			) {
				Text(String.localized(.appUI.onboarding.tour.mail.openIn(spaceName)))
					.lineLimit(1)
					.truncationMode(.tail)
					.frame(maxWidth: 145)
				ChromeKeyHint("⌘O")
			}
			.popover(isPresented: Binding(get: { spacesShown }, set: setSpacesShown)) { spaces }
		}
		.font(.system(size: 12, weight: .medium))
		.foregroundStyle(BrowserTheme.secondary)
		.padding(.horizontal, BrowserMetrics.LittleArx.headerPadding)
		.frame(height: BrowserMetrics.LittleArx.toolbarHeight)
	}

	private var spaceName: String {
		destination.isIncognito ? String.localized(.appUI.routing.incognito) : destination.spaceName
	}

	private var profilePicker: some View {
		LittleWindowProfilePicker(
			options: profiles.map {
				.init(
					id: $0.id,
					name: $0.name,
					isEnabled: true
				)
			},
			currentID: destination.id,
			onSelect: profileTapped
		)
	}

	private var spaces: some View {
		VStack(alignment: .leading, spacing: 7) {
			Text(String.localized(.appUI.onboarding.tour.mail.spaces)).font(.headline)
			ForEach(profiles) { profile in
				Button {
					spaceTapped(profile)
				} label: {
					HStack(spacing: 9) {
						Image(
							systemName: profile.isIncognito ? "eyeglasses" : (profile.id == Sample.work.option.id ? "briefcase" : "house")
						)
							.frame(width: 17)
						Text(profile.isIncognito ? String.localized(.appUI.routing.incognito) : profile.spaceName)
						Spacer()
						if profile == destination {
							Image(systemName: "checkmark").foregroundStyle(.tint)
						}
					}
					.frame(width: 162, height: 23)
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityAddTraits(profile == destination ? .isSelected : [])
			}
		}
		.padding(16)
	}

	private func mailOffset(_ desktop: LinkDesktop) -> CGSize {
		switch stage {
		case .mail:
			.zero

		case .runway:
			.init(width: desktop.mailBesideRunway, height: 0)

		case .little:
			if pip { .init(width: desktop.mailLeft * (rightCorner ? 0.78 : -0.78), height: 0) }
			else { .init(width: desktop.mailLeft + (behind ? 25 : 0), height: desktop.mailLow) }
		}
	}

	private func stageView(_ desktop: LinkDesktop) -> some View {
		ZStack {
			// Animate the window as one unit. The invitation never becomes a new view on click.
			mail(desktop)
				.saturation(focusedMail ? 1 : 0.64)
				.overlay {
					if targetMail {
						GuideTarget(motion: motion, radius: SampleWindowChrome.radius).transition(.identity)
					}
				}
				.overlay {
					if stage == .little {
						Color.clear
							.contentShape(.rect)
							.onTapGesture(perform: focusMail)
							.accessibilityElement(children: .ignore)
							.accessibilityLabel(String.localized(.appUI.onboarding.tour.mail.focus))
							.accessibilityAddTraits(.isButton)
							.accessibilityAction { focusMail() }
					}
				}
				.geometryGroup()
				.offset(mailOffset(desktop))
				.zIndex(behind ? 3 : 0)
				.accessibilityHidden(stage == .runway)

			if stage == .runway {
				Color.clear
					.contentShape(.rect)
					.onTapGesture { dropLink() }
				runway
					.offset(x: desktop.runway)
					.transition(presentation)
					.zIndex(1)
			}
			if stage == .little {
				little(desktop)
					.modifier(PictureMotion(
						desktop: desktop,
						picture: pip,
						motion: motion,
						right: $rightCorner,
						bottom: $bottomCorner
					) {
						if pip { OnboardingSounds.shared.play(.valid) }
					})
					.transition(presentation)
					.zIndex(2)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private func mail(_ desktop: LinkDesktop) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: 15) {
				lights
					.saturation(focusedMail ? 1 : 0)
					.padding(.leading, 14)
				Label(String.localized(.appUI.onboarding.tour.mail.mail), systemImage: "envelope")
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(focusedMail ? Color.primary : .secondary)
				Spacer()
			}
			.frame(height: 42)
			VStack(alignment: .leading, spacing: 0) {
				HStack(spacing: 9) {
					LinkPrint()
						.foregroundStyle(studioPaper)
						.padding(3)
						.frame(width: 36 + desktop.amount * 6, height: 36 + desktop.amount * 6)
						.background(studioInk, in: Circle())
					Text(String.localized(.appUI.onboarding.tour.mail.studio))
						.font(.system(size: 15 + desktop.amount, weight: .semibold))
				}
				Text(String.localized(.appUI.onboarding.tour.mail.subject))
					.font(.system(size: 22 + desktop.amount * 2, weight: .semibold))
					.tracking(-0.45)
					.padding(.top, 18 + desktop.amount * 9)
				Text(String.localized(.appUI.onboarding.tour.mail.message))
					.font(.system(size: 15 + desktop.amount))
					.foregroundStyle(.secondary)
					.padding(.top, 6)

				// The glyphs belong to the same drawing surface as the message.
				// Keep button press styling and keyboard focus out of its movement.
				invitationLabel
					.onHover { linkHovered = $0 && stage == .mail }
					.onTapGesture(perform: inviteTapped)
					.allowsHitTesting(stage == .mail)
					.focusable(stage == .mail)
					.focusEffectDisabled()
					.onKeyPress(.space) {
						guard stage == .mail else { return .ignored }
						inviteTapped()
						return .handled
					}
					.accessibilityElement(children: .ignore)
					.accessibilityHidden(stage != .mail)
					.accessibilityAddTraits(.isButton)
					.accessibilityLabel(String.localized(.appUI.onboarding.tour.mail.invite))
					.accessibilityAction { inviteTapped() }
			}
			.padding(.horizontal, 26 + desktop.amount * 8)
			.frame(
				maxWidth: .infinity,
				maxHeight: .infinity,
				alignment: .leading
			)
			.compositingGroup()
			.foregroundStyle(.primary)
			.background {
				RoundedRectangle(cornerRadius: SampleWindowChrome.pageRadius, style: .continuous)
					.fill(scheme == .dark ? Color(
						red: 0.145,
						green: 0.155,
						blue: 0.18
					) : Color.white)
					.overlay {
						RoundedRectangle(cornerRadius: SampleWindowChrome.pageRadius, style: .continuous)
							.strokeBorder(BrowserTheme.pageBorder, lineWidth: 0.5)
					}
			}
			.padding([.horizontal, .bottom], SampleWindowChrome.inset)
		}
		.frame(
			width: desktop.mail.width,
			height: desktop.mail.height,
			alignment: .leading
		)
		.modifier(SampleWindowChrome(tint: ChromeTint(hue: 210, intensity: 0.13), prominent: focusedMail))
	}

	private func little(_ desktop: LinkDesktop) -> some View {
		let size = pip ? desktop.picture : desktop.little
		return VStack(spacing: 0) {
			if pip {
				// AppUI's real Page PiP header with a local drag target.
				PagePictureInPictureHeader(
					url: Self.invitation, isLoading: false,
					onReturnToTab: togglePiP, onCloseTab: closeInvitation,
					onBack: nil, onForward: nil, onCopy: simulatedCopy
				) {
					profilePicker
				} dragArea: {
					Color.clear.contentShape(Rectangle())
				}
				.transition(.opacity)
			} else {
				littleHeader.transition(.opacity)
			}
			printPage(desktop)
				.browserPageCard(cornerRadius: SampleWindowChrome.pageRadius)
				.padding([.horizontal, .bottom], SampleWindowChrome.inset)
				.contentShape(.rect)
				.onTapGesture(perform: bringForward)
		}
		.frame(width: size.width, height: size.height)
		.modifier(SampleWindowChrome(
			tint: ChromeTint(
				hue: destination.isIncognito ? 260 : (practice.window == .work ? 166 : 225),
				intensity: 0.28
			),
			prominent: !behind
		))

		.onExitCommand { if pip { togglePiP() } else { closeInvitation() } }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(
			pip ? String.localized(.appUI.onboarding.tour.mail.picture) : String.localized(.appUI.routing.littleArx)
		)
		.accessibilityValue(
			floats || pip ? String.localized(.appUI.onboarding.tour.mail.pinned) : (behind ? String.localized(.appUI.onboarding.tour.mail.behind) : String.localized(.appUI.onboarding.tour.mail.front))
		)
	}

	private func printPage(_ desktop: LinkDesktop) -> some View {
		let artwork: CGFloat = pip ? 124 + desktop.amount * 18 : 207 + desktop.amount * 51
		return HStack(spacing: pip ? 12 : 25) {
			VStack(alignment: .leading, spacing: 0) {
				Text(String.localized(.appUI.onboarding.tour.mail.studio)).font(.system(size: pip ? 12 : 16, weight: .semibold))
				Spacer(minLength: 0)
				Text(String.localized(.appUI.onboarding.tour.mail.printTitle))
					.font(.system(
						size: pip ? 34 : 58 + desktop.amount * 9,
						weight: .medium,
						design: .rounded
					))
					.tracking(pip ? -1.3 : -2.2)
				Spacer(minLength: 0)
				Text(String.localized(.appUI.onboarding.tour.mail.time)).font(.system(size: pip ? 11 : 13, weight: .medium))
			}.fixedSize(horizontal: true, vertical: false)
			Spacer(minLength: 0)
			LinkPrint().frame(width: artwork, height: artwork)
		}
		.padding(.horizontal, pip ? 18 : 36 + desktop.amount * 7)
		.padding(.vertical, pip ? 10 : 14)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.foregroundStyle(studioInk)
		.background(studioPaper)
	}

	private func clearFeedback() {
		didCopy = false
		openedSpace = nil
	}

	private func setSpacesShown(_ visible: Bool) {
		guard stage == .little, visible != spacesShown else { return }
		OnboardingSounds.shared.play(visible ? .pop : .skip)
		spacesShown = visible
	}

	private func simulatedCopy() {
		guard stage == .little else { return }
		OnboardingSounds.shared.play(.valid)
		openedSpace = nil
		didCopy = true
	}

	private func focusMail() {
		guard stage == .little else { return }
		clearFeedback()
		send(.focusMessage)
	}

	private func bringForward() {
		guard stage == .little else { return }
		clearFeedback()
		send(.bringForward)
	}

	private func togglePin() {
		guard stage == .little, !pip else { return }
		clearFeedback()
		send(.togglePin)
	}

	private func togglePiP() {
		guard stage == .little else { return }
		send(.togglePicture)
	}

	private func closeInvitation() {
		guard stage == .little else { return }
		clearFeedback()
		send(.closeWindow)
	}

	private func inviteTapped() {
		guard stage == .mail else { return }
		linkHovered = false
		clearFeedback()
		send(.openRunway)
	}

	private func move(_ step: Int) -> KeyPress.Result {
		guard stage == .runway else { return .ignored }
		let choices = options
		guard !choices.isEmpty else { return .handled }
		let current = choices.firstIndex { $0.id == selectedID } ?? 0
		let next = min(max(0, current + step), choices.count - 1)
		if next != current { OnboardingSounds.shared.play(.tick) }
		send(.highlightProfile(Sample(id: choices[next].id), keyboard: true))
		return .handled
	}

	private func dropLink(copied: Bool = false) {
		guard stage == .runway else { return }
		didCopy = copied
		send(.dismiss)
	}

	private func openSample() {
		guard stage != .little else { return }
		let target = stage == .runway ? selectedID : profiles.first?.id
		guard let target else {
			OnboardingSounds.shared.play(.invalid)
			return
		}
		profileTapped(target)
	}

	private func profileTapped(_ id: Profile.ID) {
		guard let profile = Sample(id: id) else { return }
		linkHovered = false
		clearFeedback()
		send(.openWindow(profile))
	}

	private func chooseAgain() {
		guard stage == .little else { return }
		clearFeedback()
		send(.openRunway)
	}

	private func spaceTapped(_ profile: RunwayOption) {
		guard stage == .little, let choice = Sample(id: profile.id) else { return }
		OnboardingSounds.shared.play(.valid)
		spacesShown = false
		didCopy = false
		openedSpace = profile.isIncognito ? profile.name : profile.spaceName
		send(.openWindow(choice))
	}
}

// Track window bounds in the same coordinate system as the lesson. Leave the
// Little Arx title bar exposed when Mail covers the page.
private struct LinkDesktop {
	internal let size: CGSize
	internal let amount: CGFloat
	internal init(_ size: CGSize) {
		self.size = size
		self.amount = max(0, min(1.35, (size.width - 896) / 160, (size.height - 363) / 102))
	}
	internal var mail: CGSize { .init(width: 498 + 70 * amount, height: 258 + 52 * amount) }
	internal var little: CGSize { .init(width: 622 + 100 * amount, height: 302 + 66 * amount) }
	internal var picture: CGSize { .init(width: 390 + 40 * amount, height: 207 + 28 * amount) }
	internal var mailLeft: CGFloat { -(size.width - mail.width) / 2 + 17 + 10 * amount }
	internal var mailLow: CGFloat {
		min((size.height - mail.height) / 2 - 13, 61)
	}
	internal var sideGap: CGFloat { 42 + 29 * amount }
	internal var mailBesideRunway: CGFloat { -(BrowserMetrics.LittleArx.Runway.compactWidth + sideGap) / 2 }
	internal var runway: CGFloat { (mail.width + sideGap) / 2 }
	internal var windowOffset: CGSize {
		.init(
			width: (size.width - little.width) / 2 - 17 - amount * 10,
			height: -(size.height - little.height) / 2 + 14 + 9 * amount
		)
	}
	internal var pictureLimits: CGSize {
		.init(
			width: max(0, (size.width - picture.width) / 2 - 16),
			height: max(0, (size.height - picture.height) / 2 - 12)
		)
	}
}

// Dragging invalidates only this transform. All window content, including its
// material, lives above the modifier. The rest of the lesson sees a drop only.
private struct PictureMotion: ViewModifier {
	internal let desktop: LinkDesktop
	internal let picture: Bool
	internal let motion: Bool

	@Binding
	internal var right: Bool

	@Binding
	internal var bottom: Bool

	internal let dropped: () -> Void

	@SwiftUI.State
	private var tracked: CGSize?

	private var corner: CGSize {
		let limits = desktop.pictureLimits
		return .init(
			width: right ? limits.width : -limits.width,
			height: bottom ? limits.height : -limits.height
		)
	}

	private var drag: some Gesture {
		DragGesture(minimumDistance: 2, coordinateSpace: .named("link-demo"))
			.onChanged { value in
				var tx = Transaction(animation: nil)
				tx.disablesAnimations = true
				withTransaction(tx) { tracked = position(value.translation) }
			}
			.onEnded { value in
				let landing = position(value.predictedEndTranslation)
				if picture && (right != (landing.width >= 0) || bottom != (landing.height >= 0)) { dropped() }
				withAnimation(motion ? .spring(duration: 0.30, bounce: 0.04) : nil) {
					right = landing.width >= 0
					bottom = landing.height >= 0
					tracked = nil
				}
			}
	}

	private func position(_ translation: CGSize) -> CGSize {
		let limits = desktop.pictureLimits
		return .init(
			width: min(limits.width, max(-limits.width, corner.width + translation.width)),
			height: min(limits.height, max(-limits.height, corner.height + translation.height))
		)
	}

	internal func body(content: Content) -> some View {
		content
			.simultaneousGesture(drag, isEnabled: picture)
			.offset(picture ? tracked ?? corner : desktop.windowOffset)
			.onChange(of: picture) { tracked = nil }
	}
}

private struct LinkPrint: View {
	internal var body: some View {
		Canvas { context, size in
			context.translateBy(x: size.width / 2, y: size.height / 2)
			let ellipse = Path(ellipseIn: CGRect(
				x: -size.width * 0.47,
				y: -size.height * 0.17,
				width: size.width * 0.94,
				height: size.height * 0.34
			))
			for _ in 0..<13 {
				context.stroke(
					ellipse,
					with: .foreground,
					lineWidth: size.width * 0.018
				)
				context.rotate(by: .degrees(180 / 13))
			}
		}
		.aspectRatio(1, contentMode: .fit)
		.accessibilityHidden(true)
	}
}
