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
			passkeysSection
		}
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
					ForEach([TypedLimit.none, .one, .three, .five, .all], id: \.self) { limit in
						Text(limit.title).tag(limit)
					}
				}
				.labelsHidden()
				.fixedSize()
				.disabled(!sources.isOn(.typed))
			}
			#if APPLE_PASSWORDS_EXPERIMENT
			SettingsToggle(
				String.localized(.appUI.settings.signInSources.asksFirst),
				detail: String.localized(.appUI.settings.signInSources.asksFirstDetail),
				isOn: Binding(
					get: { sources.asksFirst },
					set: { isOn in change { $0.asksFirst = isOn } }
				)
			)
			#endif
			iCloudPasswordsRows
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

	/// Whether Apple's iCloud Passwords is in the profile (the default page asks about the one
	/// Settings shows): it fills sign-in fields there, behind Arx's key (DEV-1489).
	@ViewBuilder
	private var iCloudPasswordsRows: some View {
		if let target = profile ?? store.iCloudPasswordsProfile {
			Group {
				switch store.state.hasICloudPasswords(target.id) {
				case true?:
					SettingsRow(
						String.localized(.appUI.settings.signInSources.iCloudInstalled),
						detail: String.localized(.appUI.settings.signInSources.iCloudInstalledDetail)
					) {
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(.secondary)
							.accessibilityHidden(true)
					}
				case false?:
					SettingsICloudPasswordsRow(store: store, profile: target)
				case nil:
					EmptyView()
				}
			}
			.readsICloudPasswords(store: store, profileID: target.id)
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
			Image(systemName: source.symbol)
				.foregroundStyle(.secondary)
				.frame(width: 20)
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
