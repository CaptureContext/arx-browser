import AppKit
import WebKit

// MARK: - WKUIDelegate

extension WebKitPage: WKUIDelegate {
	public func webView(
		_ webView: WKWebView,
		createWebViewWith configuration: WKWebViewConfiguration,
		for navigationAction: WKNavigationAction,
		windowFeatures: WKWindowFeatures
	) -> WKWebView? {
		guard let url = navigationAction.request.url, url.hasWebScheme else { return nil }
		let isPageRequest = Self.isPageRequest(navigationAction, windowFeatures: windowFeatures)

		// A script's window keeps its opener (DEV-1365): WebKit loads it in the view returned here,
		// with the opener's configuration, once, and the tab the app opens adopts it. The view
		// gets content of its own: scripts and handlers are each page's.
		if let onPopup {
			configuration.userContentController = WKUserContentController()
			let view = WebKitPageView(frame: .zero, configuration: configuration)
			onPopup(view, url, isPageRequest)
			return view
		}

		// Without one, it opens as a new page in a tab, without `window.opener`.
		onNewTab?(url, isPageRequest)
		return nil
	}

	/// `window.close()` from a window a script opened (DEV-1365).
	public func webViewDidClose(_ webView: WKWebView) {
		onCloseRequest?()
	}

	/// Whether the page asked for the new window on its own, as `target="_blank"` or
	/// `window.open` without a size does (DEV-1312): no modifier key and no middle button, which
	/// are the person's choice of a tab, and no width or height, which make a popup such as a
	/// sign-in's.
	internal static func isPageRequest(
		_ action: WKNavigationAction,
		windowFeatures: WKWindowFeatures?
	) -> Bool {
		isPageRequest(
			modifiers: action.modifierFlags,
			buttonNumber: action.buttonNumber,
			isSized: windowFeatures?.width != nil || windowFeatures?.height != nil
		)
	}

	/// Whether a new window comes from a script (`window.open`) rather than a link or a form, so
	/// its window features decide whether it's a popup.
	internal static func isScriptWindow(_ type: WKNavigationType) -> Bool {
		type != .linkActivated && type != .formSubmitted
	}

	internal static func isPageRequest(
		modifiers: NSEvent.ModifierFlags,
		buttonNumber: Int,
		isSized: Bool
	) -> Bool {
		modifiers.intersection([.shift, .option, .command, .control]).isEmpty
		&& buttonNumber < 2
		&& !isSized
	}

	public func webView(
		_ webView: WKWebView,
		runJavaScriptAlertPanelWithMessage message: String,
		initiatedByFrame frame: WKFrameInfo
	) async {
		_ = await present(.init(message: message, host: frame.securityOrigin.host, buttons: [dialogButtons().ok]))
	}

	public func webView(
		_ webView: WKWebView,
		runJavaScriptConfirmPanelWithMessage message: String,
		initiatedByFrame frame: WKFrameInfo
	) async -> Bool {
		await present(.init(
			message: message,
			host: frame.securityOrigin.host,
			buttons: [dialogButtons().ok, dialogButtons().cancel]
		)).button == 0
	}

	/// `window.prompt` (DEV-1363): the page's message with a text field holding its suggested text.
	/// OK answers the field's text, Cancel `null`.
	public func webView(
		_ webView: WKWebView,
		runJavaScriptTextInputPanelWithPrompt prompt: String,
		defaultText: String?,
		initiatedByFrame frame: WKFrameInfo
	) async -> String? {
		let answer = await present(.init(
			message: prompt,
			host: frame.securityOrigin.host,
			buttons: [dialogButtons().ok, dialogButtons().cancel],
			text: defaultText ?? ""
		))
		return answer.button == 0 ? answer.text ?? "" : nil
	}

	/// The camera and microphone follow the profile's site settings and Arx's own prompt
	/// (DEV-1362). A grant goes on to macOS's own camera and microphone permission, as a Chromium
	/// page's does.
	public func webView(
		_ webView: WKWebView,
		decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
		initiatedBy frame: WKFrameInfo,
		type: WKMediaCaptureType
	) async -> WKPermissionDecision {
		guard let mediaCapture else { return .deny }
		return await mediaCapture(origin, frame, type) ? .grant : .deny
	}

	public func webView(
		_ webView: WKWebView,
		runOpenPanelWith parameters: WKOpenPanelParameters,
		initiatedByFrame frame: WKFrameInfo
	) async -> [URL]? {
		let panel = NSOpenPanel()
		panel.allowsMultipleSelection = parameters.allowsMultipleSelection
		panel.canChooseDirectories = parameters.allowsDirectories
		panel.canChooseFiles = true
		guard let window = webView.window else {
			return panel.runModal() == .OK ? panel.urls : nil
		}
		return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
	}

	/// The dialog as a sheet on the page's window, or a modal alert without one.
	private func present(_ dialog: WebKitPageDialog) async -> WebKitPageDialog.Answer {
		if let presentDialog { return await presentDialog(dialog) }

		let alert = NSAlert()
		alert.messageText = dialog.host.isEmpty ? dialog.message : dialog.host
		alert.informativeText = dialog.host.isEmpty ? "" : dialog.message
		for title in dialog.buttons { alert.addButton(withTitle: title) }
		var field: NSTextField?
		if let text = dialog.text {
			let input = NSTextField(string: text)
			input.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
			input.lineBreakMode = .byClipping
			input.usesSingleLineMode = true
			input.cell?.isScrollable = true
			input.identifier = WebKitPageDialog.textFieldIdentifier
			alert.accessoryView = input
			alert.window.initialFirstResponder = input
			field = input
		}
		let response: NSApplication.ModalResponse
		if let window = webView.window {
			response = await alert.beginSheetModal(for: window)
		} else {
			response = alert.runModal()
		}
		let button = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
		return .init(button: button, text: field?.stringValue)
	}
}

// MARK: - Pop-ups

extension WebKitPage {
	/// Lets the page open windows without a click when the site of the document it shows allows
	/// pop-ups (DEV-1362). WebKit reads the preference when a script asks, so a change reaches the
	/// page at once. A navigation that never commits, or becomes a download, leaves the document's
	/// own setting in place.
	internal func applyPopupSetting() {
		let allows = allowsPopups?(webView.url) ?? false
		let preferences = webView.configuration.preferences
		guard preferences.javaScriptCanOpenWindowsAutomatically != allows else { return }
		preferences.javaScriptCanOpenWindowsAutomatically = allows
	}
}
