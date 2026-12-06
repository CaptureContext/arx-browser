import AppKit
import BrowserCore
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

	/// The page's file chooser (DEV-1375): an open panel on the page's window for the person, or
	/// the files an agent's upload names. A page in no window shows the panel once it's in one and
	/// meanwhile waits for an agent's upload.
	public func webView(
		_ webView: WKWebView,
		runOpenPanelWith parameters: WKOpenPanelParameters,
		initiatedByFrame frame: WKFrameInfo
	) async -> [URL]? {
		if let files = armedUpload {
			armedUpload = nil
			return files.isEmpty ? nil : files
		}

		let chooser = WebKitPendingFileChooser(
			allowsMultipleSelection: parameters.allowsMultipleSelection,
			allowsDirectories: parameters.allowsDirectories
		)
		fileChooser?.finish(nil)
		fileChooser = chooser
		defer { if fileChooser === chooser { fileChooser = nil } }

		return await withCheckedContinuation { continuation in
			chooser.resume = { continuation.resume(returning: $0) }
			showOpenPanel(chooser)
		}
	}

	private func showOpenPanel(_ chooser: WebKitPendingFileChooser) {
		guard !chooser.isFinished else { return }
		guard let window = webView.window else {
			whenInWindow { [weak self, weak chooser] in
				guard let self, let chooser, fileChooser === chooser else { return }

				showOpenPanel(chooser)
			}
			return
		}

		let panel = NSOpenPanel()
		panel.allowsMultipleSelection = chooser.allowsMultipleSelection
		panel.canChooseDirectories = chooser.allowsDirectories
		panel.canChooseFiles = true
		chooser.endSheet = { [weak window, weak panel] in
			guard let panel else { return }

			window?.endSheet(panel, returnCode: .abort)
		}
		panel.beginSheetModal(for: window) { [weak chooser, weak panel] response in
			guard let chooser else { return }

			chooser.finish(response == .OK ? panel?.urls : nil)
		}
	}

	/// Runs `action` once the page's view is in a window.
	private func whenInWindow(_ action: @escaping @MainActor () -> Void) {
		guard let view = webView as? WebKitPageView else { return }

		view.windowWaiters.append(action)
	}

	/// Shows the dialog and waits for its answer, which comes from the person or from an agent
	/// (DEV-1375). It's a sheet on the page's window; a page in no window, such as a tab in the
	/// background or an agent's windowless page, shows it once it's in one and meanwhile waits for
	/// an agent, as a Chromium page's dialog does, instead of a modal alert that would stop the app.
	private func present(_ dialog: WebKitPageDialog) async -> WebKitPageDialog.Answer {
		let pending = WebKitPendingDialog(dialog)
		pendingDialog?.cancel()
		pendingDialog = pending
		defer { if pendingDialog === pending { pendingDialog = nil } }

		return await withCheckedContinuation { continuation in
			pending.resume = { continuation.resume(returning: $0) }
			show(pending)
		}
	}

	private func show(_ pending: WebKitPendingDialog) {
		guard !pending.isFinished else { return }

		if let presentDialog {
			Task { @MainActor in pending.finish(await presentDialog(pending.page)) }
			return
		}
		guard let window = webView.window else {
			whenInWindow { [weak self, weak pending] in
				guard let self, let pending, pendingDialog === pending else { return }

				show(pending)
			}
			return
		}

		let dialog = pending.page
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

		let first = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
		pending.endSheet = { [weak window] answer in
			if let text = answer.text { field?.stringValue = text }
			window?.endSheet(alert.window, returnCode: .init(rawValue: first + answer.button))
		}
		alert.beginSheetModal(for: window) { [weak pending] response in
			pending?.finish(.init(button: response.rawValue - first, text: field?.stringValue))
		}
	}

	/// Answers the dialog the page is showing, as its OK or Cancel (DEV-1375); an accepted prompt
	/// answers `text`, or the page's suggested text without one.
	internal func answerDialog(
		accept: Bool,
		text: String?
	) {
		pendingDialog?.answer(accept: accept, text: text)
	}
}

/// A JavaScript dialog a WebKit page is waiting on (DEV-1375): what agents read of it, with the
/// token that binds an answer to it, and how an answer reaches it, by ending its sheet or, with
/// none showing, the wait itself.
@MainActor
internal final class WebKitPendingDialog {
	internal let page: WebKitPageDialog
	internal let dialog: BrowserPageDialog

	/// Hands the answer to WebKit; set once the page waits.
	internal var resume: ((WebKitPageDialog.Answer) -> Void)?

	/// Ends the sheet showing the dialog with an answer, which then finishes it.
	internal var endSheet: ((WebKitPageDialog.Answer) -> Void)?

	internal private(set) var isFinished: Bool = false

	internal init(_ page: WebKitPageDialog) {
		self.page = page
		self.dialog = .init(
			token: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
			kind: page.text != nil ? .prompt : page.buttons.count > 1 ? .confirm : .alert,
			message: page.message,
			defaultPrompt: page.text
		)
	}

	internal func answer(
		accept: Bool,
		text: String?
	) {
		let answer = WebKitPageDialog.Answer(
			button: accept || page.buttons.count < 2 ? 0 : 1,
			text: page.text == nil ? nil : accept ? text ?? page.text : nil
		)
		if let endSheet {
			endSheet(answer)
		} else {
			finish(answer)
		}
	}

	/// Answers as Cancel, or OK for an alert: the page closed or asked again.
	internal func cancel() {
		answer(accept: false, text: nil)
	}

	internal func finish(_ answer: WebKitPageDialog.Answer) {
		guard !isFinished else { return }

		isFinished = true
		endSheet = nil
		resume?(answer)
		resume = nil
	}
}

// MARK: - Pop-ups

extension WebKitPage {
	/// Lets the page open windows without a click when the site of the document it shows allows
	/// pop-ups (DEV-1362). WebKit reads the preference when a script asks, so a change reaches the
	/// page at once. The setting for a new document is in place when its response is accepted,
	/// before its scripts run, and is set again as it commits; a navigation that fails, or becomes
	/// a download, puts back the setting of the document still shown.
	internal func applyPopupSetting(for url: URL? = nil) {
		let allows = allowsPopups?(url ?? webView.url) ?? false
		let preferences = webView.configuration.preferences
		guard preferences.javaScriptCanOpenWindowsAutomatically != allows else { return }
		preferences.javaScriptCanOpenWindowsAutomatically = allows
	}
}

/// A file chooser a WebKit page is waiting on (DEV-1375), answered by the person's open panel or
/// an agent's upload.
@MainActor
internal final class WebKitPendingFileChooser {
	internal let allowsMultipleSelection: Bool
	internal let allowsDirectories: Bool

	/// Hands the files, or nil for Cancel, to WebKit.
	internal var resume: (([URL]?) -> Void)?

	/// Closes the open panel showing the chooser, if any.
	internal var endSheet: (() -> Void)?

	internal private(set) var isFinished: Bool = false

	internal init(
		allowsMultipleSelection: Bool,
		allowsDirectories: Bool
	) {
		self.allowsMultipleSelection = allowsMultipleSelection
		self.allowsDirectories = allowsDirectories
	}

	/// Answers with `files`, closing the panel first when one shows; nil or none cancels.
	internal func finish(_ files: [URL]?) {
		guard !isFinished else { return }

		isFinished = true
		let ending = endSheet
		endSheet = nil
		ending?()
		resume?(files.flatMap { $0.isEmpty ? nil : $0 })
		resume = nil
	}
}
