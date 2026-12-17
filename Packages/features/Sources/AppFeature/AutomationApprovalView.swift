import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

internal struct AutomationApprovalView: View {
	internal let store: StoreOf<AppFeature>

	internal init(store: StoreOf<AppFeature>) {
		self.store = store
	}

	internal var body: some View {
		if let context = approvalContext {
			let pending = context.pending
			let client = context.client

			VStack(alignment: .leading, spacing: 8) {
				HStack(alignment: .firstTextBaseline) {
					Text(localized: .appUI.automation.approval)
						.font(.headline)
					Spacer(minLength: 8)

					// Oldest first; the rest wait behind it (DEV-1464).
					if context.count > 1 {
						Text(localized: .appUI.automation.queuePosition(1, context.count))
							.font(.caption.monospacedDigit())
							.foregroundStyle(.secondary)
							.accessibilityIdentifier("automation-approval-queue")
					}
				}
				Text(localized: .appUI.automation.untrusted)
					.font(.caption)
					.foregroundStyle(.secondary)

				Text(client.name).bold()
				if case let .command(command) = pending.request.operation {
					Text(command.action.title)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(command.targetID)
					)

					if let source = command.sourceTabID {
						LabeledContent(String.localized(.appUI.automation.sourceTab), value: targetName(source))
					}
					if let id = command.presentationID, let handle = store.automation.hostHandles[id] {
						let tab = store.peeks[id: handle.hostID]?.tab
						?? store.littleWindows[id: handle.hostID]?.tab
						if let tab {
							LabeledContent(
								String.localized(.appUI.automation.presentation),
								value: tab.displayTitle
							)
						}
					}
					if let destination = command.destinationID {
						LabeledContent(
							String.localized(.appUI.automation.destination),
							value: targetName(destination)
						)
					}
					if let url = command.url {
						Text(url.absoluteString)
							.font(.caption.monospaced())
							.textSelection(.enabled)
							.lineLimit(4)
					}
					if command.action == .startDownload {
						Text(localized: .appUI.automation.startDownloadDetail)
							.font(.callout)
					}
					if let name = command.name {
						LabeledContent(String.localized(.appUI.automation.rename), value: name)
					}
					if let appearance = command.appearance {
						LabeledContent(
							String.localized(.appUI.automation.appearance),
							value: Self.appearanceSummary(appearance)
						)
						.lineLimit(4)
					}
					if command.focus {
						Text(localized: .appUI.automation.focus).font(.caption)
					}

				} else if case let .scroll(scroll) = pending.request.operation {
					Text(localized: .appUI.automation.scroll)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(scroll.target.targetID)
					)
					if let description = elementDescription(scroll.target, pending: pending) {
						LabeledContent(String.localized(.appUI.automation.pageElement), value: description)
							.lineLimit(4)
					}
					Text(localized: .appUI.automation.scrollWarning)
						.font(.callout)

				} else if case let .form(form) = pending.request.operation {
					Text(form.kind.title)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(form.target.targetID)
					)
					if let description = elementDescription(form.target, pending: pending) {
						LabeledContent(String.localized(.appUI.automation.pageElement), value: description)
							.lineLimit(4)
					}
					if let consequence = pending.consequence {
						consequenceWarning(consequence, targetID: form.target.targetID)
					}
					if form.kind == .upload {
						// Every file is shown; the client never sees them echoed back.
						ForEach(form.values ?? [], id: \.self) { path in
							Text(path)
								.font(.callout.monospaced())
								.lineLimit(2)
								.truncationMode(.middle)
						}
						Text(localized: form.values?.isEmpty == false ? .appUI.automation.uploadWarning : .appUI.automation.uploadCancel)
							.font(.callout)
					} else if form.kind.isPointer {
						Text(localized: .appUI.automation.pointerWarning)
							.font(.callout)
					} else {
						Text(localized: .appUI.automation.formWarning)
							.font(.callout)
					}

				} else if case let .click(click) = pending.request.operation {
					Text(localized: .appUI.automation.click)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(click.targetID)
					)
					if let description = elementDescription(click, pending: pending) {
						LabeledContent(String.localized(.appUI.automation.pageElement), value: description)
							.lineLimit(4)
					}
					if let consequence = pending.consequence {
						consequenceWarning(consequence, targetID: click.targetID)
					}
					Text(localized: .appUI.automation.clickWarning)
						.font(.callout)

				} else if case let .dialog(dialog) = pending.request.operation {
					Text(localized: dialog.action == .accept ? .appUI.automation.acceptDialog : .appUI.automation.dismissDialog)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(dialog.targetID)
					)

					// The user sees the answer they are approving; the client never gets it back.
					if let text = dialog.text {
						LabeledContent(String.localized(.appUI.automation.dialogAnswer), value: text)
							.lineLimit(4)
					}
					Text(localized: .appUI.automation.dialogWarning)
						.font(.callout)

				} else if case let .media(media) = pending.request.operation {
					Text(localized: .appUI.automation.mediaControl)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: media.targetID.map(targetName) ?? ""
					)
					LabeledContent(String.localized(.appUI.automation.mediaAction), value: Self.mediaActionTitle(media.action))
					if let seconds = media.seconds {
						LabeledContent(
							String.localized(.appUI.automation.mediaSeekTime),
							value: Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 2)))
						)
					}
					Text(localized: .appUI.automation.mediaWarning)
						.font(.callout)

				} else if case let .settings(settings) = pending.request.operation, let change = settings.change {
					Text(localized: .appUI.automation.settingsChange)
					LabeledContent(change.edit.name, value: settingsSummary(change.edit, clientID: pending.request.clientID))
						.lineLimit(6)
					Text(localized: .appUI.automation.settingsWarning)
						.font(.callout)

				} else if case let .script(script) = pending.request.operation {
					Text(localized: .appUI.automation.runScript)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(script.targetID)
					)

					// The user approves the exact script; the binding covers its text.
					Text(localized: .appUI.automation.scriptSource)
						.font(.callout)
					ScrollView {
						Text(verbatim: script.script)
							.font(.system(.caption, design: .monospaced))
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					.frame(maxHeight: 180)
					if let consequence = pending.consequence {
						consequenceWarning(consequence, targetID: script.targetID)
					}
					Text(localized: .appUI.automation.scriptWarning)
						.font(.callout)

				} else if case .passwordSignIn = pending.request.operation,
					let listing = store.automation.passwordSignIns[pending.request.id]
				{
					PasswordSignInApproval(store: store, requestID: pending.request.id, listing: listing)

				} else if case let .findInPage(find) = pending.request.operation {
					Text(localized: .appUI.automation.findInPage)
					LabeledContent(
						String.localized(.appUI.automation.target),
						value: targetName(find.targetID)
					)
					if let text = find.text {
						LabeledContent(String.localized(.appUI.automation.findInPage), value: text)
							.lineLimit(2)
					}
					Text(localized: .appUI.automation.findInPageWarning)
						.font(.callout)

				} else if case let .saveFile(request) = pending.request.operation {
					// The person sees where the file goes and what's in it, as the binding covers.
					Text(localized: .appUI.automation.saveFile)
					LabeledContent(String.localized(.appUI.automation.saveFileName), value: request.fileName)
						.lineLimit(2)
					LabeledContent(String.localized(.appUI.automation.saveFileFolder), value: request.folder.title)
					switch request.content {
					case let .text(text):
						ScrollView {
							Text(verbatim: String(text.prefix(4_000)))
								.font(.system(.caption, design: .monospaced))
								.textSelection(.enabled)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
						.frame(maxHeight: 180)

					case .conversation:
						Text(localized: .appUI.automation.saveFileConversation)
							.font(.callout)
					}
					Text(localized: request.ifExists == .replace ? .appUI.automation.saveFileReplaceWarning : .appUI.automation.saveFileWarning)
						.font(.callout)

				} else if case let .batch(plan) = pending.request.operation {
					Text(localized: .appUI.automation.batch(plan.steps.count))
					ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
						LabeledContent("\(index + 1). " + stepTitle(step), value: stepTarget(step))
							.font(.callout)
							.lineLimit(2)
						if let consequence = pending.stepConsequences[index], let targetID = step.consequenceTargetID {
							consequenceWarning(consequence, targetID: targetID)
						}
					}
					Text(localized: .appUI.automation.batchWarning)
						.font(.callout)
				}

				// Decline and Allow, with the choices that stop asking (DEV-1474, DEV-1560) in sight.
				AutomationApprovalAnswer(store: store, pending: pending, client: client)
					.id(pending.request.id)
			}
			.padding()
			.frame(maxWidth: 540, alignment: .leading)
			.pagePopupSurface()
		}
	}

	/// What a consequential press does, what it presses and where, and that it always asks (DEV-1008).
	private func consequenceWarning(
		_ consequence: AutomationConsequence,
		targetID: UUID
	) -> some View {
		let site = consequence.host ?? targetName(targetID)
		let effect: String = switch consequence.kind {
		case .pay: String.localized(.appUI.automation.consequencePay(site))
		case .send: String.localized(.appUI.automation.consequenceSend(site))
		case .post: String.localized(.appUI.automation.consequencePost(site))
		case .delete: String.localized(.appUI.automation.consequenceDelete(site))
		case .submit: String.localized(.appUI.automation.consequenceSubmit(site))
		}

		return VStack(alignment: .leading, spacing: 2) {
			if let label = consequence.label {
				Text(localized: .appUI.automation.consequencePresses(label))
					.lineLimit(2)
			}
			Text(verbatim: effect)
				.bold()
			Text(localized: .appUI.automation.consequenceAlwaysAsks)
				.font(.caption)
				.foregroundStyle(.secondary)
		}
		.font(.callout)
		.foregroundStyle(.red)
	}

	private func stepTitle(_ step: AutomationOperation) -> String {
		switch step {
		case let .command(command): command.action.title
		case .click: String.localized(.appUI.automation.click)
		case let .form(form): form.kind.title
		case .scroll: String.localized(.appUI.automation.scroll)
		case .findInPage: String.localized(.appUI.automation.findInPage)
		case let .dialog(dialog):
			String.localized(dialog.action == .accept ? .appUI.automation.acceptDialog : .appUI.automation.dismissDialog)
		case let .media(media): Self.mediaActionTitle(media.action)
		case .settings: String.localized(.appUI.automation.settingsChange)
		case .script: String.localized(.appUI.automation.runScript)
		case .passwordSignIn: String.localized(.appUI.automation.passwordSignIn)
		case .saveFile: String.localized(.appUI.automation.saveFile)
		case .inventory, .inspect, .wait, .capture, .record, .signIn, .batch, .data, .link, .load, .pdf, .logs, .person:
			String.localized(.appUI.automation.batchRead)
		}
	}

	private func stepTarget(_ step: AutomationOperation) -> String {
		switch step {
		case let .command(command): targetName(command.targetID)
		case let .click(click): targetName(click.targetID)
		case let .form(form): targetName(form.target.targetID)
		case let .scroll(scroll): targetName(scroll.target.targetID)
		case let .inspect(request): targetName(request.targetID)
		case let .wait(request): targetName(request.targetID)
		case let .capture(request): targetName(request.targetID)
		case let .record(request): targetName(request.targetID)
		case let .load(request): targetName(request.targetID)
		case let .pdf(request): targetName(request.targetID)
		case let .findInPage(request): targetName(request.targetID)
		case let .dialog(request): targetName(request.targetID)
		case let .media(request): request.targetID.map(targetName) ?? ""
		case let .script(request): targetName(request.targetID)
		case let .logs(request): targetName(request.targetID)
		case let .passwordSignIn(request): targetName(request.targetID)
		case let .saveFile(request): request.fileName
		case .inventory, .signIn, .batch, .data, .link, .settings, .person: ""
		}
	}

	private static func mediaActionTitle(_ action: AutomationMediaRequest.Action) -> String {
		switch action {
		case .list: String.localized(.appUI.automation.batchRead)
		case .play: String.localized(.appUI.media.play)
		case .pause: String.localized(.appUI.media.pause)
		case .enterPictureInPicture: String.localized(.appUI.media.enterPicture)
		case .exitPictureInPicture: String.localized(.appUI.media.exitPicture)
		case .seek: String.localized(.appUI.automation.mediaSeek)
		case .mute: String.localized(.appUI.automation.mediaMute)
		case .unmute: String.localized(.appUI.automation.mediaUnmute)
		case .position: String.localized(.appUI.automation.batchRead)
		}
	}

	/// The fields an appearance change chooses, inherits or clears, as the agent sent them.
	private static func appearanceSummary(_ change: AutomationAppearanceChange) -> String {
		let set = change.set
		var parts: [String] = change.clearsAll ? ["clear all"] : []
		if let theme = set.theme { parts.append("theme \(theme.rawValue)") }
		if let hue = set.tintHue { parts.append("tintHue \(hue.formatted())") }
		if let intensity = set.tintIntensity { parts.append("tintIntensity \(intensity.formatted())") }
		if let enabled = set.grainEnabled { parts.append("grainEnabled \(enabled)") }
		if let intensity = set.grainIntensity { parts.append("grainIntensity \(intensity.formatted())") }
		if let size = set.grainSize { parts.append("grainSize \(size.formatted())") }
		if let accent = set.accent { parts.append("accentColor \(ChromeAccent.automationName(of: accent))") }
		if let matchesSite = set.matchesSite { parts.append("matchesSite \(matchesSite)") }
		if let gradient = set.gradient { parts.append("gradient \(gradientSummary(gradient))") }
		parts += change.inherit.sorted().map { "\($0.rawValue) inherits" }
		return parts.joined(separator: ", ")
	}

	/// `plain`, or each added color's hue and intensity and the angle.
	private static func gradientSummary(_ gradient: ChromeGradient) -> String {
		guard !gradient.stops.isEmpty else { return "plain" }

		let stops = gradient.stops.map { "hue \($0.hue.formatted()) at \($0.intensity.formatted())" }
		return stops.joined(separator: " and ") + ", angle \(gradient.angle.formatted())"
	}

	/// What a settings change does, in Settings' own terms where Arx has them.
	private func settingsSummary(
		_ edit: AutomationSettingsEdit,
		clientID: UUID
	) -> String {
		func value(_ value: AutomationPreferenceValue) -> String {
			switch value {
			case let .bool(flag): String(flag)
			case let .string(text): text
			case let .number(number): number.formatted()
			}
		}
		func rule(_ id: UUID) -> String {
			store.settings.routingPreferences.rules.first { $0.id == id }?.name ?? id.uuidString
		}
		func destination(_ destination: AutomationRoutingDestination) -> String {
			let place = destination.id.map(targetName) ?? destination.scope.rawValue
			return "\(place) (\(destination.mode.rawValue))"
		}

		switch edit {
		case let .setPreferences(settings):
			return settings.map { "\($0.key.rawValue) → \(value($0.value))" }.joined(separator: "\n")
		case let .saveRoutingRule(value):
			return "\(value.name): \(value.host)\(value.pathPrefix ?? "") → \(destination(value.destination))"
		case let .deleteRoutingRule(id):
			return rule(id)
		case let .moveRoutingRule(id, offset):
			return "\(rule(id)) \(offset < 0 ? "↑" : "↓")"
		case let .setRoutingRuleEnabled(id, enabled):
			return "\(rule(id)) → \(enabled)"
		case let .saveSearchShortcut(shortcut, replacing):
			let replaced = replacing.map { " (replaces !\($0))" } ?? ""
			return "!\(shortcut.keyword) \(shortcut.name): \(shortcut.template)\(replaced)"
		case let .deleteSearchShortcut(keyword):
			return "!\(keyword)"
		case let .setSearchShortcutEnabled(keyword, enabled):
			return "!\(keyword) → \(enabled)"
		case let .setKeyboardShortcut(command, shortcut, replaces):
			let conflicts = shortcut.map { store.settings.keyboardShortcuts.conflicts(for: $0, excluding: command) } ?? []
			let taken = replaces && !conflicts.isEmpty
			? " (taken from " + conflicts.map(\.rawValue).joined(separator: ", ") + ")"
			: ""
			return "\(command.rawValue) → \(shortcut?.display ?? "none")\(taken)"
		case let .resetKeyboardShortcut(command, _):
			return "\(command.rawValue) → \(command.shortcut?.display ?? "none")"
		case let .setShortcutConflictResolution(command, resolution):
			return "\(command.rawValue) conflict resolution → \(resolution.rawValue)"
		case let .setExtensionEnabled(profileID, extensionID, enabled):
			return "\(extensionID) (\(targetName(profileID))) → \(enabled ? "enabled" : "disabled")"
		case let .installExtension(profileID, extensionID):
			// Approved in the Extensions sheet's review, never here; listed for completeness.
			return "\(extensionID) (\(targetName(profileID))) → install"
		case let .setSitePermission(profileID, origin, permission, setting):
			let site = origin ?? String.localized(.appUI.siteSettings.defaults)
			let value = setting.map { $0.rawValue } ?? String.localized(.appUI.siteSettings.remove)
			return "\(site) \(permission.rawValue) (\(targetName(profileID))) → \(value)"
		case let .undoPreferences(operationID):
			// DEV-1023: what the undo puts back.
			let change = store.automation.preferenceChange(operationID, clientID: clientID)
			return (change?.before ?? []).map { "\($0.key.rawValue) → \(value($0.value))" }.joined(separator: "\n")
		case let .setSiteZoom(profileID, host, factor):
			let site = host ?? String.localized(.appUI.siteSettings.defaultZoom)
			let value = factor.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? String.localized(.appUI.siteSettings.remove)
			return "\(site) (\(targetName(profileID))) → \(value)"
		}
	}

	/// The oldest request that waits, and how many wait (DEV-1464).
	private var approvalContext: (
		pending: AutomationState.Pending,
		client: AutomationClient,
		count: Int
	)? {
		let queue = store.automation.approvalQueue
		guard
			let pending = queue.first,
			let client = store.state.automationClient(for: pending.request)
		else { return nil }

		return (pending, client, queue.count)
	}

	private func elementDescription(
		_ click: AutomationClickRequest,
		pending: AutomationState.Pending
	) -> String? {
		let released = store.automation.releasedInspections.first {
			$0.request.sessionID == pending.request.sessionID
			&& $0.request.clientID == pending.request.clientID
			&& $0.result.request.targetID == click.targetID
			&& $0.result.snapshot.snapshotID == click.snapshotID
		}
		guard
			let released,
			let node = released.result.snapshot.nodes.first(where: { $0.reference == click.reference })
		else { return nil }

		return [node.role, node.name ?? node.text].compactMap { $0 }.joined(separator: ": ")
	}

	private func targetName(_ id: UUID) -> String {
		store.workspace.tabs.first(where: { $0.id.rawValue == id })?.displayTitle
		?? store.automation.agentSpaces.lazy.compactMap { $0.tabs[id: .init(rawValue: id)]?.displayTitle }.first
		?? store.automation.agentSpaces[id: .init(rawValue: id)]?.name
		?? store.workspace.spaces.first(where: { $0.id.rawValue == id })?.name
		?? store.workspace.folders.first(where: { $0.id.rawValue == id })?.name
		?? store.workspace.profiles.first(where: { $0.id.rawValue == id })?.name
		?? id.uuidString
	}
}

extension AutomationFormRequest.Kind {
	internal var title: String {
		switch self {
		case .replaceText: String.localized(.appUI.automation.replaceText)
		case .selectValue: String.localized(.appUI.automation.selectValue)
		case .keyPress: String.localized(.appUI.automation.keypress)
		case .hover: String.localized(.appUI.automation.hover)
		case .pointerClick: String.localized(.appUI.automation.pointerClick)
		case .drag: String.localized(.appUI.automation.drag)
		case .typeText: String.localized(.appUI.automation.typeText)
		case .keyChord: String.localized(.appUI.automation.keyChord)
		case .selectValues: String.localized(.appUI.automation.selectValues)
		case .setChecked: String.localized(.appUI.automation.setChecked)
		case .upload: String.localized(.appUI.automation.upload)
		}
	}
}

extension AutomationCommand.Action {
	internal var title: String {
		switch self {
		case .openTab: String.localized(.appUI.automation.openTab)
		case .selectTab: String.localized(.appUI.automation.selectTab)
		case .navigate: String.localized(.appUI.automation.navigate)
		case .reload: String.localized(.appUI.automation.reload)
		case .back: String.localized(.appUI.automation.back)
		case .forward: String.localized(.appUI.automation.forward)
		case .stop: String.localized(.appUI.automation.stop)
		case .setPageEngine: String.localized(.appUI.automation.setPageEngine)
		case .setViewport: String.localized(.appUI.automation.setViewport)
		case .moveToUser: String.localized(.appUI.automation.moveToUser)
		case .sendToBackground: String.localized(.appUI.automation.sendToBackground)
		case .keepBackground: String.localized(.appUI.automation.keepBackground)
		case .pinTab: String.localized(.appUI.automation.pinTab)
		case .unpinTab: String.localized(.appUI.automation.unpinTab)
		case .moveTab: String.localized(.appUI.automation.moveTab)
		case .moveFolder: String.localized(.appUI.automation.moveFolder)
		case .createFolder: String.localized(.appUI.automation.createFolder)
		case .renameFolder: String.localized(.appUI.automation.renameFolder)
		case .openPeek: String.localized(.appUI.automation.openPeek)
		case .openLittleArx: String.localized(.appUI.automation.openLittleArx)
		case .promotePeekToTab: String.localized(.appUI.automation.promotePeekToTab)
		case .promotePeekToLittleArx: String.localized(.appUI.automation.promotePeekToLittleArx)
		case .promoteLittleArx: String.localized(.appUI.automation.promoteLittleArx)
		case .closeTab: String.localized(.appUI.automation.closeTab)
		case .createProfile: String.localized(.appUI.automation.createProfile)
		case .renameProfile: String.localized(.appUI.automation.renameProfile)
		case .deleteProfile: String.localized(.appUI.automation.deleteProfile)
		case .createSpace: String.localized(.appUI.automation.createSpace)
		case .renameSpace: String.localized(.appUI.automation.renameSpace)
		case .setSpaceTheme: String.localized(.appUI.automation.setSpaceTheme)
		case .setSpaceAppearance: String.localized(.appUI.automation.setSpaceAppearance)
		case .setProfileAppearance: String.localized(.appUI.automation.setProfileAppearance)
		case .moveSpace: String.localized(.appUI.automation.moveSpace)
		case .deleteSpace: String.localized(.appUI.automation.deleteSpace)
		case .selectSpace: String.localized(.appUI.automation.selectSpace)
		case .addFavorite: String.localized(.appUI.automation.addFavorite)
		case .removeFavorite: String.localized(.appUI.automation.removeFavorite)
		case .updateSavedURL: String.localized(.appUI.automation.updateSavedURL)
		case .removeSavedEntry: String.localized(.appUI.automation.removeSavedEntry)
		case .ungroupFolder: String.localized(.appUI.automation.ungroupFolder)
		case .deleteFolder: String.localized(.appUI.automation.deleteFolder)
		case .openSplit: String.localized(.appUI.automation.openSplit)
		case .swapSplit: String.localized(.appUI.automation.swapSplit)
		case .closeSplit: String.localized(.appUI.automation.closeSplit)
		case .focusWindow: String.localized(.appUI.automation.focusWindow)
		case .restoreArchived: String.localized(.appUI.automation.restoreArchived)
		case .cancelDownload: String.localized(.appUI.automation.cancelDownload)
		case .revealDownload: String.localized(.appUI.automation.revealDownload)
		case .startDownload: String.localized(.appUI.automation.startDownload)
		}
	}
}

extension AutomationOperation {
	/// The tab a step that can be consequential acts on.
	fileprivate var consequenceTargetID: UUID? {
		switch self {
		case let .click(request): request.targetID
		case let .form(request): request.target.targetID
		case let .script(request): request.targetID
		default: nil
		}
	}
}

/// The card's answer: what to remember, what that covers, and Decline and Allow (DEV-1560).
///
/// Every choice is on the card, not in a menu: just this once, for a while, and always in this
/// tab, on this site, in this space, in this profile or for this client, as far as the request
/// acts in one of each. A line under them says what the chosen one lets through, kind by kind,
/// and presses Arx can't undo carry a warning.
private struct AutomationApprovalAnswer: View {
	let store: StoreOf<AppFeature>
	let pending: AutomationState.Pending
	let client: AutomationClient

	/// What to remember, Just this once to start with.
	@State private var remember: Remember = .once
	@State private var period: AutomationApprovalRule.Period = .oneHour

	enum Remember: Hashable {
		case once
		case forAWhile
		case always(AutomationApprovalRule.Scope.Kind)
	}

	var body: some View {
		let choices = store.state.automationApprovalChoices(of: pending)
		let scopes = choices.compactMap { choice -> AutomationApprovalRule.Scope.Kind? in
			guard case let .always(kind) = choice else { return nil }
			return kind
		}
		let periods = choices.compactMap { choice -> AutomationApprovalRule.Period? in
			guard case let .allowFor(period) = choice else { return nil }
			return period
		}
		let actions = store.state.automationApprovalActions(of: pending) ?? []

		VStack(alignment: .leading, spacing: 8) {
			if !choices.isEmpty {
				Divider()
				Picker(String.localized(.appUI.automation.approvalChoice.remember), selection: $remember) {
					Text(localized: .appUI.automation.approvalChoice.once).tag(Remember.once)
					if !periods.isEmpty {
						Text(localized: .appUI.automation.approvalChoice.forAwhile).tag(Remember.forAWhile)
					}
					ForEach(scopes, id: \.self) { kind in
						Text(verbatim: title(kind)).tag(Remember.always(kind))
					}
				}
				.pickerStyle(.radioGroup)
				.accessibilityIdentifier("automation-approval-remember")

				if remember == .forAWhile {
					Picker(String.localized(.appUI.automation.approvalChoice.forAwhile), selection: $period) {
						ForEach(periods, id: \.self) { period in
							Text(verbatim: Self.duration(period)).tag(period)
						}
					}
					.pickerStyle(.menu)
					.fixedSize()
				}

				if remember != .once {
					Text(verbatim: coverage(actions))
						.font(.callout)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("automation-approval-covers")
					if actions.contains(where: \.isConsequential) {
						Text(localized: .appUI.automation.approvalChoice.consequenceWarning)
							.font(.callout)
							.bold()
							.foregroundStyle(.red)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
			}

			HStack {
				if let rule = store.state.automationSiteRuleKey(of: pending), let key = AutomationSiteRule.key(of: rule.consequence) {
					// Never on This Site sits with Decline (DEV-1466), payments too (DEV-1560).
					let press = key.press.capitalized
					Menu(String.localized(.appUI.automation.decline)) {
						Button(String.localized(.appUI.automation.siteRule.never)) {
							store.send(.automation(.ui(.answerForSite(pending.request.id, .never))))
						}
						.help(String.localized(.appUI.automation.siteRule.neverHelp(press, key.site)))
					} primaryAction: {
						store.send(.automation(.ui(.decline(pending.request.id))))
					}
					.fixedSize()
				} else {
					Button(String.localized(.appUI.automation.decline)) {
						store.send(.automation(.ui(.decline(pending.request.id))))
					}
				}
				Button(String.localized(remember == .once ? .appUI.automation.approve : .appUI.automation.approvalChoice.allow)) {
					switch remember {
					case .once:
						store.send(.automation(.ui(.approve(pending.request.id))))
					case .forAWhile:
						store.send(.automation(.ui(.approveWithRule(pending.request.id, .allowFor(period)))))
					case let .always(kind):
						store.send(.automation(.ui(.approveWithRule(pending.request.id, .always(kind)))))
					}
				}
			}
		}
	}

	private var context: AutomationApprovalContext {
		store.state.automationApprovalContext(of: pending.request)
	}

	private func title(_ kind: AutomationApprovalRule.Scope.Kind) -> String {
		switch kind {
		case .tab: String.localized(.appUI.automation.approvalChoice.alwaysInTab)
		case .site: String.localized(.appUI.automation.approvalChoice.alwaysOnSite(siteName))
		case .space: String.localized(.appUI.automation.approvalChoice.alwaysInSpace)
		case .profile: String.localized(.appUI.automation.approvalChoice.alwaysInProfile)
		case .everywhere: String.localized(.appUI.automation.approvalChoice.alwaysForClient(client.name))
		}
	}

	private var siteName: String {
		context.origin.map(AgentDenialText.siteName) ?? ""
	}

	/// "Allows file uploads by Claude in this space without asking."
	private func coverage(_ actions: Set<AutomationApprovalRule.Action>) -> String {
		let tier = AutomationApprovalRule.Tier(pending.request.operation.riskTier) ?? .mutate
		let what = AutomationApprovalRule.Action.allCases
			.filter(actions.contains)
			.map { AutomationApprovalView.actionName($0, tier: tier) }
			.formatted(.list(type: .and))
		let place: String = switch remember {
		case .once: ""
		case .forAWhile: String.localized(.appUI.automation.approvalChoice.placeForPeriod(Self.duration(period)))
		case .always(.tab): String.localized(.appUI.automation.approvalChoice.placeTab)
		case .always(.site): String.localized(.appUI.automation.approvalChoice.placeSite(siteName))
		case .always(.space): String.localized(.appUI.automation.approvalChoice.placeSpace)
		case .always(.profile): String.localized(.appUI.automation.approvalChoice.placeProfile)
		case .always(.everywhere): String.localized(.appUI.automation.approvalChoice.placeClient)
		}
		return String.localized(.appUI.automation.approvalChoice.covers(what, client.name, place))
	}

	private static func duration(_ period: AutomationApprovalRule.Period) -> String {
		period.duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .wide))
	}
}

extension AutomationApprovalView {
	/// A kind of action as the card and Settings › MCP name it, in a sentence.
	internal static func actionName(
		_ action: AutomationApprovalRule.Action,
		tier: AutomationApprovalRule.Tier
	) -> String {
		switch action {
		case .changes:
			tier == .mutate
			? String.localized(.appUI.automation.approvalAction.changes)
			: String.localized(.appUI.automation.approvalAction.changesAndRemovals)
		case .upload: String.localized(.appUI.automation.approvalAction.upload)
		case .sitePermission: String.localized(.appUI.automation.approvalAction.sitePermission)
		case .acceptDialog: String.localized(.appUI.automation.approvalAction.acceptDialog)
		case .background: String.localized(.appUI.automation.approvalAction.background)
		case .download: String.localized(.appUI.automation.approvalAction.download)
		case .script: String.localized(.appUI.automation.approvalAction.script)
		case .pay: String.localized(.appUI.automation.approvalAction.pay)
		case .send: String.localized(.appUI.automation.approvalAction.send)
		case .post: String.localized(.appUI.automation.approvalAction.post)
		case .delete: String.localized(.appUI.automation.approvalAction.delete)
		case .submit: String.localized(.appUI.automation.approvalAction.submit)
		}
	}
}
