import AppKit
import BrowserCaptureClient
import BrowserCore
import BrowserDownloadsClient
import BrowserEngineClient
import BrowserExtensionsClient
import BrowserMediaClient
import BrowserPageInspectionClient
import BrowserPageInteractionClient
import BrowserPageWaitClient
import BrowserSurfaceClient
import BrowserSiteIconClient
import ChromiumEngine

extension ChromiumBrowserEngine {
	// MARK: - Autofill

	/// The page view a tab's autofill suggestions are anchored in.
	public func autofillView(_ id: Tab.ID) -> NSView? {
		guard let page = pages[id], !page.isPrivate, !page.isClosed else { return nil }
		return page.view
	}

	/// This engine's ordinary tabs' suggestions; the runtime is shared, so other
	/// engines' pages are skipped.
	internal func autofillEvents() -> AsyncStream<BrowserAutofillEvent> {
		let events = runtime.autofillEvents()
		return .init { continuation in
			let task = Task { @MainActor [weak self] in

				// The tab of each page with suggestions shown, so their hide still
				// arrives after the tab closed and left `pages`.
				var shown: [UInt64: Tab.ID] = [:]
				for await event in events {
					guard let self else { break }
					let live = pages.first(where: { $0.value.identifier == event.page && !$0.value.isPrivate })?.key
					switch event {
					case .shown:
						guard let live else { continue }
						shown[event.page] = live
						continuation.yield(Self.autofillEvent(event, tab: live))
					case .hidden:
						guard let tab = live ?? shown[event.page] else { continue }
						shown[event.page] = nil
						continuation.yield(Self.autofillEvent(event, tab: tab))
					}
				}
				continuation.finish()
			}
			continuation.onTermination = { _ in task.cancel() }
		}
	}

	/// The engine's sign-in asks for this engine's ordinary tabs (DEV-1487). The runtime has one
	/// provider, so the latest stream wins; ending it stops the asks.
	internal func signInEvents() -> AsyncStream<BrowserSignInEvent> {
		guard runtime.supportsSignInProvider else { return .finished }

		return .init { continuation in
			runtime.provideSignIn { [weak self] page, event in
				guard
					let self,
					!page.isPrivate,
					let tab = tabID(of: page)
				else { return }

				switch event {
				case let .ask(request, site, field, typed):
					let kind: BrowserSignInEvent.Field = switch field {
					case .username: .username
					case .password: .password
					case let .newPassword(maxLength): .newPassword(maxLength: maxLength)
					case .oneTimeCode: .oneTimeCode
					}
					continuation.yield(.ask(tab, request: request, site: site, field: kind, typed: typed))
				case let .focused(request, site):
					continuation.yield(.focused(tab, request: request, site: site))
				case let .picked(request, row):
					continuation.yield(.picked(tab, request: request, row: row))
				case let .key(request, field, rtl, reason):
					continuation.yield(.key(tab, request: request, field: field, isRightToLeft: rtl, reason: reason))
				case let .keyClicked(request, reason):
					continuation.yield(.keyClicked(tab, request: request, reason: reason))
				case let .refreshed(request, reason):
					continuation.yield(.refreshed(tab, request: request, reason: reason))
				}
			}
			continuation.onTermination = { [runtime] _ in
				Task { @MainActor in runtime.provideSignIn(nil) }
			}
		}
	}

	internal static func autofillEvent(
		_ event: ChromiumAutofillEvent,
		tab: Tab.ID
	) -> BrowserAutofillEvent {
		switch event {
		case let .shown(native):
			return .shown(.init(
				tabID: tab,
				session: native.session,
				field: native.field,
				isRightToLeft: native.isRightToLeft,
				selected: native.selected,
				items: native.items.map { item in
					.init(
						id: item.index,
						kind: autofillKind(item),
						title: item.title,
						subtitle: item.subtitle,
						store: item.store.flatMap(BrowserAutofillItem.PasskeyStore.init(rawValue:))
					)
				},
				staysBelow: native.staysBelow,
				isGrouped: native.isGrouped,
				anotherDeviceWithheld: native.anotherDeviceWithheld
			))
		case let .hidden(_, session, open, reason):
			return .hidden(tab, session: session, open: open.map(autofillList), reason: reason)
		}
	}

	internal static func autofillKind(_ item: ChromiumAutofillItem) -> BrowserAutofillItem.Kind {
		switch item.kind {
		case .password: .password
		case .passkey: .passkey
		case .address: .address
		case .card: .card
		case .text: .text
		case .listed: .listed
		case .undo: .undo
		case .managePasswords: .manage(.passwords)
		case .manageAddresses: .manage(.addresses)
		case .manageCards: .manage(.cards)
		case .applePassword: .applePassword
		case .passkeyFromAnotherDevice: .passkeyFromAnotherDevice
		case .openPasswords: .openPasswords
		case .source: .source(autofillSource(item.source), count: item.count ?? 0)
		case .back: .back(autofillSource(item.source))
		}
	}

	private static func autofillSource(_ source: ChromiumAutofillItem.Source?) -> BrowserAutofillSource {
		switch source {
		case .applePasswords: .applePasswords
		case .passkeys: .passkeys
		case .saved, nil: .saved
		case .typed: .typed
		case .listed: .listed
		}
	}

	private static func autofillList(_ list: ChromiumAutofillEvent.SettingsList) -> BrowserAutofillList {
		switch list {
		case .passwords: .passwords
		case .addresses: .addresses
		case .cards: .cards
		case .passwordsApp: .passwordsApp
		}
	}
}
