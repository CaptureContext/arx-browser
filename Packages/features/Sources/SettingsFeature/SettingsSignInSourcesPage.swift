import AppUI
import BrowserCore
import BrowserEngineClient
import SwiftUI
import UniformTypeIdentifiers
import _ComposableArchitecture

/// Passwords and Passkeys (DEV-1487): where sign-in fields' suggestions come from, in order, how
/// many typed-before rows show, and where passkey requests go. A profile's page sets its own; the
/// default's, under Settings › General, is what profiles follow until given their own and what new
/// profiles start with.
internal struct SettingsSignInSourcesPage: View {
	internal let store: StoreOf<SettingsFeature>

	/// Nil for the default for profiles.
	internal let profile: Profile?

	@SwiftUI.State
	private var dragged: SignInSource?

	private var settings: SignInSettings { store.generalPane.signIn }

	private var sources: SignInSources {
		profile.map { settings.sources(for: $0.id) } ?? settings.fallbackSources
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			header
			sourcesSection
			optionsSection
			listEndSection
			passkeysSection
			if let profile {
				profileSection(profile)
			} else {
				perProfileFootnote
			}
		}
	}

	/// The default page has no profile's own rows: iCloud Passwords is switched on for each profile,
	/// and each keeps its own saved passwords. The link opens Settings › Profiles.
	private var perProfileFootnote: some View {
		Text(Self.perProfileText)
			.font(.callout)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
			// In line with the sections' headers (AppUI's SettingsGroupMetrics.inset).
			.padding(.horizontal, 14)
			.environment(\.openURL, OpenURLAction { url in
				guard url == Self.profilesURL else { return .systemAction }

				store.send(.ui(.categorySelected(.profiles)))
				return .handled
			})
	}

	/// The footnote's link, handled here; never opened outside Settings.
	internal static let profilesURL: URL = URL(string: "arx-settings:profiles")!

	/// The footnote with "Settings › Profiles" as a link.
	internal static var perProfileText: AttributedString {
		let link: String = String.localized(.appUI.settings.signInSources.profilesLink)
		var text: AttributedString = AttributedString(String.localized(.appUI.settings.signInSources.perProfile(link)))
		if let range = text.range(of: link) {
			text[range].link = profilesURL
		}
		return text
	}

	// MARK: - Sections

	@ViewBuilder
	private var header: some View {
		if let profile {
			if settings.hasOwnSources(profile.id) {
				SettingsSection {
					SettingsRow(String.localized(.appUI.settings.signInSources.custom)) {
						Button(String.localized(.appUI.settings.signInSources.useDefault)) {
							store.send(.generalPane(.ui(.signInSourcesFollowDefault(profile.id))))
						}
					}
				}
			} else {
				caption(String.localized(.appUI.settings.signInSources.followingDefault))
			}
		} else {
			caption(String.localized(.appUI.settings.signInSources.defaultExplanation))
		}
	}

	private var sourcesSection: some View {
		SettingsSection(
			String.localized(.appUI.settings.signInSources.sources),
			content: {
				ForEach(sources.offeredOrder, id: \.self) { source in
					sourceRow(source)
				}
			},
			footer: {
				Text(localized: .appUI.settings.signInSources.sourcesFooter)
			}
		)
	}

	@ViewBuilder
	private var optionsSection: some View {
		SettingsSection {
			SettingsRow(
				String.localized(.appUI.settings.signInSources.typedLimit),
				detail: String.localized(.appUI.settings.signInSources.typedLimitDetail)
			) {
				Picker(
					String.localized(.appUI.settings.signInSources.typedLimit),
					selection: Binding(
						get: { sources.typedLimit },
						set: { limit in change { $0.typedLimit = limit } }
					)
				) {
					ForEach(TypedLimit.menu, id: \.self) { limit in
						Text(limit.title).tag(limit)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(!sources.isOn(.typed))
			}
			SettingsToggle(
				String.localized(.appUI.settings.signInSources.asksFirst),
				detail: String.localized(.appUI.settings.signInSources.asksFirstDetail),
				isOn: Binding(
					get: { sources.asksFirst },
					set: { isOn in change { $0.asksFirst = isOn } }
				)
			)
		}
	}

	/// The rows at the end of the list, each a switch, in the list's order (Max, DEV-1487).
	private var listEndSection: some View {
		SettingsSection(String.localized(.appUI.settings.signInSources.listEnd)) {
			SettingsToggle(
				String.localized(.appUI.autofill.passkeyFromAnotherDevice),
				detail: String.localized(.appUI.settings.signInSources.anotherDeviceDetail),
				isOn: Binding(
					get: { sources.showsAnotherDevice },
					set: { isOn in change { $0.showsAnotherDevice = isOn } }
				)
			)
			SettingsToggle(
				String.localized(.appUI.autofill.managePasswords),
				detail: String.localized(.appUI.settings.signInSources.manageDetail),
				isOn: Binding(
					get: { sources.showsManagePasswords },
					set: { isOn in change { $0.showsManagePasswords = isOn } }
				)
			)
			SettingsToggle(
				String.localized(.appUI.autofill.openPasswords),
				detail: String.localized(.appUI.settings.signInSources.openPasswordsDetail),
				isOn: Binding(
					get: { sources.showsOpenPasswords },
					set: { isOn in change { $0.showsOpenPasswords = isOn } }
				)
			)
		}
	}

	private var passkeysSection: some View {
		SettingsSection {
			SettingsRow(
				String.localized(.appUI.settings.passkeySource.title),
				detail: String.localized(.appUI.settings.passkeySource.explanation)
			) {
				if let profile {
					Picker(
						String.localized(.appUI.settings.passkeySource.title),
						selection: Binding(
							get: { store.generalPane.signInOverrides[profile.id].passkeys },
							set: { store.send(.generalPane(.ui(.profilePasskeySource(profile.id, $0)))) }
						)
					) {
						Text(String.localized(.appUI.siteMenu.defaultSetting(store.generalPane.passkeySource.title)))
							.tag(PasskeySource?.none)
						Divider()
						ForEach(PasskeySource.allCases, id: \.self) { source in
							Text(source.title).tag(Optional(source))
						}
					}
					.labelsHidden()
					.fixedSize()
				} else {
					Picker(
						String.localized(.appUI.settings.passkeySource.title),
						selection: Binding(
							get: { store.generalPane.passkeySource },
							set: { store.send(.generalPane(.ui(.passkeySource($0)))) }
						)
					) {
						ForEach(PasskeySource.allCases, id: \.self) { source in
							Text(source.title).tag(source)
						}
					}
					.labelsHidden()
					.fixedSize()
				}
			}
		}
	}

	/// The profile's own: Apple's iCloud Passwords, on or off as in the Extensions sheet, or the row to
	/// get it (DEV-1489), and its saved passwords, as Data & Settings opens them (DEV-1487).
	///
	/// The section reads the profile's extensions, not the iCloud row: until they're read that row
	/// draws nothing, and SwiftUI starts no task for a view that draws nothing, so the read never ran
	/// and the switch never showed (Max, on a normal build).
	private func profileSection(_ profile: Profile) -> some View {
		SettingsSection {
			if let iCloud = store.state.iCloudPasswords(profile.id) {
				iCloudPasswordsToggle(iCloud, profile: profile)
			} else {
				SettingsICloudPasswordsRow(store: store, profile: profile)
			}
			SettingsDrillDownRow(
				String.localized(.appUI.settings.passwords),
				symbol: ProfileDataRowSymbol.passwords.rawValue
			) {
				store.send(.profileData(.ui(.showSavedPasswords(profile.id))))
			}
		}
		.readsICloudPasswords(store: store, profileID: profile.id)
	}

	/// What the switch says follows it at once: with the extension on, it fills sign-in fields.
	private func iCloudPasswordsToggle(_ iCloud: BrowserExtension, profile: Profile) -> some View {
		let isOn: Bool = iCloud.state == .enabled
		// Arx's key opens its list beside the extension's, in every build (DEV-1487).
		let detail: String = if isOn {
			String.localized(.appUI.settings.signInSources.iCloudOnDetailKey)
		} else {
			String.localized(.appUI.settings.signInSources.iCloudOffDetail)
		}
		let binding: Binding<Bool> = Binding(
			get: { isOn },
			set: { store.send(.ui(.iCloudPasswordsEnabled(profile.id, $0))) }
		)
		guard SignInIcon.isInUse else {
			return AnyView(
				SettingsToggle(
					String.localized(.appUI.settings.autofillSource.iCloudPasswords),
					detail: detail,
					isOn: binding
				)
				.disabled(!iCloud.allows(isOn ? .disable : .enable))
			)
		}
		// Max's icon set: the Passwords app with an iCloud badge, in the sources' icon column.
		return AnyView(HStack(spacing: 10) {
			SignInIconView(.passwordsICloud, size: Self.iconSize, fallback: "icloud")
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(String.localized(.appUI.settings.autofillSource.iCloudPasswords))
				Text(detail)
					// As SettingsRow's detail.
					.font(.system(size: 11))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 16)
			Toggle(String.localized(.appUI.settings.autofillSource.iCloudPasswords), isOn: binding)
				.toggleStyle(.switch)
				// As SettingsToggle's.
				.controlSize(.small)
				.labelsHidden()
		}
		.settingsGroupRow()
		.disabled(!iCloud.allows(isOn ? .disable : .enable)))
	}

	/// Where the page's profile's passkey requests go, or the default's.
	private var passkeys: PasskeySource {
		profile.map { settings.passkeys(for: $0.id) } ?? store.generalPane.passkeySource
	}

	/// The sources' icon column.
	private static let iconSize: CGFloat = 20

	/// Max's icon set (DEV-1487); the symbol where the set is off, and for a source his set has no
	/// icon for.
	@ViewBuilder
	private func sourceIcon(_ source: SignInSource) -> some View {
		if SignInIcon.isInUse, let icon = source.icon(passkeys: passkeys) {
			SignInIconView(icon, size: Self.iconSize, fallback: source.symbol)
		} else {
			Image(systemName: source.symbol)
				.foregroundStyle(.secondary)
				.frame(width: Self.iconSize)
		}
	}

	// MARK: - Rows

	private func sourceRow(_ source: SignInSource) -> some View {
		let order = sources.offeredOrder
		let index = order.firstIndex(of: source) ?? 0
		return HStack(spacing: 10) {
			Image(systemName: "line.3.horizontal")
				.foregroundStyle(.tertiary)
				.frame(width: 16)
				.help(String.localized(.appUI.settings.signInSources.reorder))
				.accessibilityHidden(true)
			sourceIcon(source)
				.accessibilityHidden(true)
			Text(source.title)
			Spacer(minLength: 16)
			Toggle(
				source.title,
				isOn: Binding(
					get: { sources.isOn(source) },
					set: { isOn in
						change { if isOn { $0.enabled.insert(source) } else { $0.enabled.remove(source) } }
					}
				)
			)
			.toggleStyle(.switch)
			.controlSize(.mini)
			.labelsHidden()
		}
		.settingsGroupRow()
		.contentShape(.rect)
		.opacity(dragged == source ? 0.4 : 1)
		.onDrag {
			dragged = source
			return NSItemProvider(object: source.rawValue as NSString)
		}
		.onDrop(of: [.plainText], delegate: SourceDrop(target: source, dragged: $dragged) { moved in
			move(moved, to: source)
		})
		.contextMenu {
			Button(String.localized(.appUI.routing.moveUp)) { move(source, by: -1) }
				.disabled(index == 0)
			Button(String.localized(.appUI.routing.moveDown)) { move(source, by: 1) }
				.disabled(index == order.count - 1)
		}
		.accessibilityAction(named: Text(localized: .appUI.routing.moveUp)) { move(source, by: -1) }
		.accessibilityAction(named: Text(localized: .appUI.routing.moveDown)) { move(source, by: 1) }
	}

	private func caption(_ text: String) -> some View {
		Text(text)
			.font(.callout)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
			// In line with the sections' headers (AppUI's SettingsGroupMetrics.inset).
			.padding(.horizontal, 14)
	}

	// MARK: - Changes

	private func change(_ edit: (inout SignInSources) -> Void) {
		var next = sources
		edit(&next)
		guard next != sources else { return }

		store.send(.generalPane(.ui(.signInSources(profile?.id, next))))
	}

	/// Puts `source` where `target` is, the others keeping their order.
	private func move(_ source: SignInSource, to target: SignInSource) {
		guard source != target else { return }

		change { sources in
			sources.order = SettingsSignInSourcesPage.moving(source, to: target, in: sources.order)
		}
	}

	private func move(_ source: SignInSource, by offset: Int) {
		let order = sources.offeredOrder
		guard let index = order.firstIndex(of: source), order.indices.contains(index + offset) else { return }

		withAnimation(.snappy) { move(source, to: order[index + offset]) }
	}

	/// `order` with `source` moved to `target`'s place.
	internal static func moving(
		_ source: SignInSource,
		to target: SignInSource,
		in order: [SignInSource]
	) -> [SignInSource] {
		guard let from = order.firstIndex(of: source), let to = order.firstIndex(of: target) else { return order }

		var order = order
		order.remove(at: from)
		order.insert(source, at: to)
		return order
	}
}

/// Moves the dragged source as the pointer passes over another, so the list shows the new order
/// while dragging.
private struct SourceDrop: DropDelegate {
	let target: SignInSource

	@Binding
	var dragged: SignInSource?

	let move: (SignInSource) -> Void

	func dropEntered(info: DropInfo) {
		guard let dragged, dragged != target else { return }

		withAnimation(.snappy) { move(dragged) }
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		.init(operation: .move)
	}

	func performDrop(info: DropInfo) -> Bool {
		dragged = nil
		return true
	}

	func dropExited(info: DropInfo) {}
}
