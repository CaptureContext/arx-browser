// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import SwiftUI

/// Arx's key at a sign-in field an extension owns (Apple's iCloud Passwords, DEV-1487).
///
/// The extension draws its own list below the field and keeps Arx's from showing by itself. The key
/// sits beside the field, at its trailing side, where the page view has room; otherwise inside the
/// field, before the extension's own key. Clicking it opens Arx's list (Auto's: the other sources and
/// the actions) below the field, over the extension's list, which Arx can't close. The engine says
/// where the field is and takes the key away when the field moves, loses focus or goes; the window
/// resizing, closing or moving to the back takes it too.
@MainActor
internal final class AutofillKeyButton {
	/// Figma frames 8 and 9: 28 pt beside the field, 6 pt from it.
	internal static let besideSize: CGFloat = 28
	internal static let besideGap: CGFloat = 6

	/// Frame 10: 24 pt inside the field, its trailing edge 32 pt from the field's, clear of the
	/// extension's key.
	internal static let insideSize: CGFloat = 24
	internal static let insideInset: CGFloat = 32

	/// Room around the key in its panel for its shadow.
	internal static let shadowMargin: CGFloat = 3

	private let client: BrowserEngineClient
	private let view: @MainActor (BrowserCore.Tab.ID) -> NSView?
	private var panel: AutofillPanel?
	private var shown: (tabID: BrowserCore.Tab.ID, request: UInt64)?
	private var observers: [any NSObjectProtocol] = []

	internal init(
		client: BrowserEngineClient,
		view: @escaping @MainActor (BrowserCore.Tab.ID) -> NSView?
	) {
		self.client = client
		self.view = view
	}

	/// Shows the key at the field, or takes it away with nil.
	internal func show(
		tabID: BrowserCore.Tab.ID,
		request: UInt64,
		field: CGRect?,
		isRightToLeft: Bool
	) {
		guard let field else {
			// Only the field's own key goes; a newer field's stays.
			if shown?.tabID == tabID { hide() }
			return
		}
		guard
			let view = view(tabID),
			let window = view.window,
			window.isVisible, !window.isMiniaturized,
			!view.isHiddenOrHasHiddenAncestor
		else {
			hide()
			return
		}

		let placed = Self.frame(field: field, isRightToLeft: isRightToLeft, in: view.bounds.size)
		let local = view.isFlipped
			? placed
			: NSRect(x: placed.minX, y: view.bounds.height - placed.maxY, width: placed.width, height: placed.height)
		guard view.bounds.contains(local) else {
			hide()
			return
		}

		shown = (tabID, request)
		let panel = self.panel ?? makePanel()
		if panel.parent !== window {
			panel.parent?.removeChildWindow(panel)
			observe(window)
			window.addChildWindow(panel, ordered: .above)
		}
		let margin = Self.shadowMargin
		panel.setFrame(window.convertToScreen(view.convert(local, to: nil)).insetBy(dx: -margin, dy: -margin), display: true)
		panel.orderFront(nil)
	}

	internal func hide() {
		shown = nil
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers.removeAll()
		guard let panel else { return }

		panel.parent?.removeChildWindow(panel)
		panel.orderOut(nil)
	}

	/// Where the key goes, in the page view's points from its top left: beside the field at its
	/// trailing side when the view has room there, otherwise inside it before the extension's key.
	internal static func frame(
		field: CGRect,
		isRightToLeft: Bool,
		in size: CGSize
	) -> CGRect {
		let room = isRightToLeft
			? field.minX - besideGap - besideSize >= 0
			: field.maxX + besideGap + besideSize <= size.width
		if room {
			return CGRect(
				x: isRightToLeft ? field.minX - besideGap - besideSize : field.maxX + besideGap,
				y: field.midY - besideSize / 2,
				width: besideSize,
				height: besideSize
			)
		}
		return CGRect(
			x: isRightToLeft ? field.minX + insideInset : field.maxX - insideInset - insideSize,
			y: field.midY - insideSize / 2,
			width: insideSize,
			height: insideSize
		)
	}

	private func open() {
		guard let shown else { return }

		let opened = client.openSignInList(shown.tabID, shown.request)
		applePasswordsLog.notice("key: clicked, request \(shown.request, privacy: .public), list opened \(opened, privacy: .public), window key \(self.panel?.parent?.isKeyWindow ?? false, privacy: .public)")
		if !opened { hide() }
	}

	private func makePanel() -> AutofillPanel {
		let panel = AutofillPanel(content: NSHostingView(rootView: AutofillKeyButtonView { [weak self] in self?.open() }))
		panel.hasShadow = false
		panel.setAccessibilityLabel(String.localized(.appUI.autofill.keyButton))
		self.panel = panel
		return panel
	}

	private func observe(_ window: NSWindow) {
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers = [
			NSWindow.didResignKeyNotification,
			NSWindow.willCloseNotification,
			NSWindow.didResizeNotification,
			NSWindow.didMiniaturizeNotification,
		].map { name in
			NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.hide() }
			}
		}
	}
}

/// Figma 605:695: the key on the panel material, a hairline, a soft shadow, 7 pt corners.
///
/// A tap, as the list's rows take one, not a SwiftUI button: a button in a panel that can't be
/// key tracks the click in a loop of its own, and the page's field must keep its focus (DEV-1487).
internal struct AutofillKeyButtonView: View {
	internal var action: () -> Void

	internal var body: some View {
		Group {
			GeometryReader { proxy in
				ZStack {
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(.regularMaterial)
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
					// The plain key, upright (Max).
					Image(systemName: "key.fill")
						.font(.system(size: 13))
						.foregroundStyle(.primary)
						.opacity(0.8)
				}
				.frame(width: proxy.size.width, height: proxy.size.height)
				.shadow(color: .black.opacity(0.12), radius: 2, y: 1)
			}
			.padding(AutofillKeyButton.shadowMargin)
		}
		.contentShape(.rect)
		.onTapGesture(perform: action)
		.accessibilityAddTraits(.isButton)
		.accessibilityAction { action() }
		.help(String.localized(.appUI.autofill.keyButton))
		.accessibilityLabel(String.localized(.appUI.autofill.keyButton))
	}
}
#endif
