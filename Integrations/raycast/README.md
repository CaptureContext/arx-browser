# Arx for Raycast

A private Raycast extension for Arx (DEV-909, DEV-1514), with the commands Arc's extension has:

| Command | What it does | Through |
| --- | --- | --- |
| Search Tabs | Finds an open, pinned or Favorite tab and shows it; copies its URL, opens it in Little Arx or closes it | `tabs`, `show tab`, `close tab` |
| Search Favorites and Pinned Tabs | The same, for Favorites and each space's pinned tabs | `tabs` |
| Search Spaces | Switches the main window to a space | `spaces`, `switch space` |
| Search History | Finds a page you visited and opens it again in the profile it was visited in | `history items`, `open page … in profile` |
| Search Downloads | Opens a download, shows it in Finder or Quick Look, or goes back to its page | `downloads` |
| Open in Space | Opens a page in a space | `arx://open` |
| New Window | Opens a window | `new window` |
| New Private Window | Opens a private window | `new window with private` |
| New Little Arx | Opens Little Arx, with a page or without | `arx://little` |
| Open URL in Little Arx | Opens the typed page, the selected text or the copied address in Little Arx | `arx://little` |
| Copy Current Tab URL | Copies the address of the tab in the front window | `active tab of browser window 1` |
| Close Tab | Closes the tab in the front window into the Tab Archive; pinned tabs and Favorites stay | `close tab` |

Everything goes through Arx's AppleScript dictionary (`Containers/macOS/Arx.sdef`) or its
`arx://` links, sent to the Arx chosen in the extension's preferences (Arx, Arx Preview or Arx
Dev). Lists read each property of every element in one Apple event, so a long history stays quick.
Nothing runs JavaScript in a page, and private windows, their tabs, history and downloads are
never listed. Profiles stay sandboxes: a history page reopens in its own profile.

The search commands don't launch Arx; they say it isn't running. The window commands and Little
Arx open it. A headless Arx lists nothing and ignores the links.

## Trying it

It isn't published to the Raycast Store. With Raycast installed:

```bash
npm install
npm run dev
```

`ray develop` adds the extension to Raycast and keeps it there after you stop it. macOS asks once
whether Raycast may control Arx; allow it. `npm run build` and `npm run lint` are what checks run.

The `license` field says MIT because Raycast's manifest accepts nothing else; Arx itself is
GPL-3.0.
