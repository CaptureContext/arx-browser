import BrowserCore
import _ComposableArchitecture

/// The window's chat panel: opening it, its width, pinning chats to tabs and opening them in tabs.
/// An action group on the window's state (`CombineReducers(filter:)`).
@CasePathable
public enum ChatPanelAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	/// A chat tab follows its chat (DEV-761): the chat it shows and its title.
	case retargetChatTab(BrowserCore.Tab.ID, ChatTabAddress, title: String)

	@CasePathable
	public enum UI: Sendable {
		/// The Chats command, the panel's close button and Hide Chat (⇧esc).
		case chatOpenChanged(Bool)

		/// The chat panel's edge was dragged or double-clicked.
		case chatWidthCommitted(Double)

		/// Pin Chat to This Tab or Open Chat in Tab from the command bar or a menu.
		case chatPlacement(ChatPlacementRequest)

		/// Pin to This Tab: the chat becomes the tab's (DEV-761). Also follows a pinned panel
		/// moving to another chat.
		case chatPinned(BrowserCore.Tab.ID, UUID)

		/// Unpin from This Tab, for the tab.
		case chatUnpinned(BrowserCore.Tab.ID)

		/// Open in Tab: a chat tab for the chat, or a new one, after the current tab.
		case openChatTab(ChatTabAddress, title: String)
	}

	@CasePathable
	public enum Event: Sendable {
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}
