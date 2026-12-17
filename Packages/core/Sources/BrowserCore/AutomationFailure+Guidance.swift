import Foundation

/// What every failure tells the agent (DEV-1465): what happened, and the one next step. The
/// `code` stays the failure's raw value, for programs. Agent-facing texts are English, like
/// every MCP text. The MCP server says more where the call knows more: what the person declined
/// or didn't answer, and why a refusal was made (`AutomationDenial`).
extension AutomationFailure {
	/// Both sentences together, for places that carry one line.
	public var message: String? { says + " " + fix }

	/// What happened, naming who stopped it where that is known.
	public var says: String {
		switch self {
		case .authenticationProtected:
			"The tab is held for a sign-in: a sign-in privacy lock is on, or a password is filled in it."
		case .disabled:
			"Arx's MCP server is turned off."
		case .denied:
			"Arx refused this call: your access in Arx doesn't cover it. Nothing was done."
		case .deniedByProfile:
			"Your own access covers this, and the permission preset of the profile it acts in doesn't. Nothing was done."
		case .invalidRequest:
			"Arx couldn't use the call's arguments, or the request no longer applies."
		case .invalidCredential:
			"Arx didn't accept this connection's credential: the client was removed or set up again."
		case .staleSession:
			"Arx restarted, or ended this bridge's session (after a sign-in, or while the Mac slept), and this call "
			+ "couldn't be carried over to a new session."
		case .sessionDisconnected:
			"The user ended this bridge's session with Disconnect in Arx under Settings › MCP. It stays ended: the "
			+ "bridge doesn't reconnect."
		case .tooManySessions:
			"Arx already has as many MCP sessions open as it allows (256, across all clients); every agent "
			+ "session runs its own arx mcp helper."
		case .staleReference:
			"The element reference is from a snapshot that expired (30 seconds, or any change to the page) "
			+ "or was used up. Nothing was done."
		case .notInteractable:
			"The element can't take that action: it's hidden, disabled or not the kind of element that does."
		case .noScrollableContainer:
			"Nothing at that place scrolls."
		case .invalidDelta:
			"The scroll distance isn't usable: it's zero, not a number or too large."
		case .unsupportedControl:
			"That control isn't one this tool sets."
		case .invalidValue:
			"The value doesn't fit the field or setting."
		case .optionNotFound:
			"None of the control's options matches the value."
		case .ambiguousOption:
			"More than one of the control's options matches the value."
		case .obscured:
			"Something covers the element at that point, so the click would land on something else. Nothing was pressed."
		case .noFileChooser:
			"No file chooser is waiting on this page."
		case .fileUnavailable:
			"An upload path isn't an existing, readable regular file (it's missing, a folder or a symbolic link), "
			+ "or the folder a file was to be saved in is gone."
		case .staleTarget:
			"The tab navigated, or what you named changed, since you read its revision. Nothing was done."
		case .staleCursor:
			"The page changed between pages of the read."
		case .appUnavailable:
			"Arx isn't running, or it isn't answering."
		case .disconnected:
			"The connection to Arx ended during the call; whether the call ran is unknown."
		case .busy:
			"Arx is still doing another request of this kind for you."
		case .timedOut:
			"The call ran out of time before it finished."
		case .pageNotAnswering:
			"The page stopped answering; Arx ended it and loaded it again. What the call did there is unknown."
		case .cancelled:
			"The call was cancelled before it finished."
		case .unsupported:
			"Arx can't do this here: this page, tab or Arx version doesn't support it."
		case .notLoaded:
			"The tab is saved but not loaded."
		case .notReady:
			"There's nothing to read or capture yet: the page is still loading, or it isn't on screen."
		case .engineFailed:
			"The page's renderer ended or failed."
		case .approvalDeclined:
			"The user said no in Arx. Nothing was done."
		case .userActionRequired:
			"This needs the user's yes, and nobody is there to ask: Arx runs unattended. Nothing was done."
		case .waitingForUser:
			"Arx is still asking the user, and the request stays open for 15 minutes."
		case .duplicateOperation:
			"That operationID was already used for a different change."
		case .limitExceeded:
			"The request or its result is too big, or Arx holds as many background tabs or viewports as it allows."
		case .crossProfileTransferUnsupported:
			"Only moveTab crosses profiles, by reopening the tab there. Pins, folders and Little Arx can't."
		case .routeUnresolved:
			"Air Traffic Control has no usable destination for this URL."
		case .protectedSetting:
			"Security settings, developer mode and automation access can only be changed by the user."
		case .shortcutConflict:
			"Another command or search shortcut already uses this."
		case .shortcutReserved:
			"⌘A, ⌘C, ⌘X, ⌘V, ⌘Z, ⇧⌘Z, ⌘H, ⌥⌘H and ⌘M stay with macOS editing and window commands."
		case .developerModeRequired:
			"Scripts and console and network logs need developer mode, which only the user turns on."
		case .paused:
			"The user stopped this assistant in Arx."
		case .installationUnavailable:
			"This Arx can't install extensions from the Chrome Web Store."
		case .userTyping:
			"The user is typing, so Arx didn't take keyboard focus."
		case .wrongTarget:
			"The item is in the other target, or the action doesn't apply to a background tab."
		case .fileExists:
			"A file with that name is already in the folder. Nothing was written."
		case .folderNotAllowed:
			"The user hasn't allowed saving files to that folder."
		}
	}

	/// The one next step.
	public var fix: String {
		switch self {
		case .authenticationProtected:
			"Wait for the user to finish, or navigate that tab away."
		case .disabled:
			"Ask the user to turn the server on in Arx under Settings › MCP."
		case .denied:
			"Don't retry the same call; tell the user what you tried, and call again once they allow it in Arx."
		case .deniedByProfile:
			"Don't retry there; tell the user which profile. They can allow it in Arx, and another profile may allow it."
		case .invalidRequest:
			"Check the arguments against the tool's schema, then call again."
		case .invalidCredential:
			"Ask the user to connect you again in Arx under Settings › MCP › Clients."
		case .staleSession:
			"Call again: the bridge reconnects by itself. Start from browser_inventory, and don't replay a change "
			+ "that may have run."
		case .sessionDisconnected:
			"Stop using Arx and tell the user. If they want you back, they restart the arx server in your client "
			+ "(for example /mcp in Claude Code)."
		case .tooManySessions:
			"Ask the user to disconnect sessions they no longer use in Arx under Settings › MCP › Clients, or to "
			+ "end agent sessions they've finished, then reconnect."
		case .staleReference:
			"Take a new snapshot (browser_inspect or browser_find) and act on the element anew."
		case .notInteractable:
			"Pick another element, or scroll it into view first."
		case .noScrollableContainer:
			"Scroll the page, or pick the element that scrolls from browser_inspect."
		case .invalidDelta:
			"Call again with a smaller, non-zero distance."
		case .unsupportedControl:
			"Use browser_click or browser_type on it instead."
		case .invalidValue:
			"Read the field or setting again and call with a value it takes."
		case .optionNotFound:
			"Read the options with browser_inspect and call with one of them."
		case .ambiguousOption:
			"Call again with the option's exact label or value."
		case .obscured:
			"Close or answer what covers it, or scroll, then act again."
		case .noFileChooser:
			"Click the file input with browser_click (x/y, clickCount or modifiers) first; a chooser opened right "
			+ "after that is held for about a minute."
		case .fileUnavailable:
			"Call again with absolute paths of existing regular files; to save, use another folder or ask the user "
			+ "to choose the folder again."
		case .staleTarget:
			"Read browser_inventory again, then retry with the new revision."
		case .staleCursor:
			"Start the read again without cursor."
		case .appUnavailable:
			"Ask the user to open Arx, then call again."
		case .disconnected:
			"Read browser_inventory and the page before repeating a change."
		case .busy:
			"Wait for that request to finish, then call again."
		case .timedOut:
			"Look at the page before trying again; ask the user if it keeps happening."
		case .pageNotAnswering:
			"Read browser_inventory and the page again, and check before repeating a change."
		case .cancelled:
			"Call again only if the task still needs it."
		case .unsupported:
			"Do it another way, or tell the user it can't be done here."
		case .notLoaded:
			"Pass load: true, or reload it with browser_tabs."
		case .notReady:
			"Call browser_wait, or pass offscreen: true for a capture."
		case .engineFailed:
			"Reload the tab once with browser_tabs; if it fails again, tell the user."
		case .approvalDeclined:
			"Don't do it another way; say so in your answer, or ask the user what to do instead."
		case .userActionRequired:
			"Don't retry; report what needs the user's yes."
		case .waitingForUser:
			"Tell the user what Arx asks, then call this tool again with exactly the same arguments, the same "
			+ "operationID included, to get its result. A new operationID would be a second request."
		case .duplicateOperation:
			"Use a new UUID for a new change."
		case .limitExceeded:
			"Ask for less: a smaller scale, jpeg, a region, a lower limit, or close a background tab."
		case .crossProfileTransferUnsupported:
			"Ask the user to move it to another profile in Arx."
		case .routeUnresolved:
			"Open the tab in an explicit space, or ask the user to check the routing rules in Arx Settings."
		case .protectedSetting:
			"Ask the user to change it in Arx Settings."
		case .shortcutConflict:
			"Read the section to see which; for keyboard shortcuts pass replace: true to take it from the other "
			+ "command, as Settings' Replace does."
		case .shortcutReserved:
			"Pick another shortcut."
		case .developerModeRequired:
			"Use the semantic tools, or ask the user to turn on developer mode in Arx Settings."
		case .paused:
			"Don't retry; ask the user to resume you in Settings › MCP › Clients when they want you to continue."
		case .installationUnavailable:
			"Don't retry; the user can install it themselves. Installed extensions can still be enabled or disabled."
		case .userTyping:
			"Try again in a few seconds, without focus, or work in the background target."
		case .wrongTarget:
			"Read browser_inventory: each tab's target is user or background. Background tabs can navigate, "
			+ "reload, close and moveToUser; pinning, selecting and moving between spaces are for the user's tabs."
		case .fileExists:
			"Pass ifExists: rename to keep both, or another name. Replacing needs the user's leave in Settings › "
			+ "MCP › Clients › this client."
		case .folderNotAllowed:
			"Use a folder the user allowed, or ask them to allow it in Settings › MCP › Clients › this client."
		}
	}
}
