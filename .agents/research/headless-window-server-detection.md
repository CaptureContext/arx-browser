# Headless runs: where the window server is usable

5 December 2026, DEV-869 (follows DEV-596). Why `HeadlessWindowServer` checks what it checks.

## Question

`Arx --headless` still runs `NSApplication`, a transparent host window and Chromium's compositor, all through WindowServer. DEV-596 refused every run whose `CGSessionCopyCurrentDictionary` was nil, which rules out SSH, launchd daemons and CI jobs started from them. Is the session dictionary the right test, and what can a run outside a GUI session use?

## Evidence

A probe (`CGSessionCopyCurrentDictionary`, `SessionGetInfo`, `CGSMainConnectionID`, the display lists, `NSScreen`, `NSApp.run`, an `NSWindow`, Metal, a login-keychain read, and Arx's prebuilt engine taking `--headless=new` screenshots with four GPU flag sets) ran on macOS 27.3 (26C5035r) in three contexts:

| Context | Session dictionary | `SessionGetInfo` graphic access | Everything else |
| --- | --- | --- | --- |
| Terminal in the logged-in session | present | yes | works |
| LaunchDaemon in the system domain, as the user, while the user was logged in at the console | nil | no | works: a WindowServer connection, one online display, `NSScreen` at 2×, `NSApp.run`, `NSWindow`, Metal, the login keychain, all four screenshots |
| Same, with `SessionCreate` | nil | no | works the same |

So the session dictionary says whether the process is *in* a GUI session, not whether it can *use* the window server. While someone is logged in at the console, the window server serves processes outside the session too.

Not tested, by decision: nobody logged in at all (the login window). It stays unsupported and must fail cleanly. Third-party reports (Cypress and Blender under launchd or SSH) show AppKit aborting with `_RegisterApplication(), FAILED TO establish the default connection to the WindowServer` there, so nothing that may connect is called in that case.

## Decision

`HeadlessWindowServer.evaluate` asks, stopping at the first no:

1. The session dictionary. Present with a completed login: run (`host=session`), display or not (DEV-865). Present at the login window: refuse.
2. Outside a session: is someone other than `loginwindow` the console user? `SCDynamicStoreCopyConsoleUser` asks configd, never the window server.
3. Is `com.apple.windowserver.active` in the bootstrap namespace? `bootstrap_look_up` opens no connection.
4. Does `CGGetOnlineDisplayList` report a display? This connects, so it comes last.

All yes: run (`host=sessionless`). Any no: `error` `startupFailed` with `reason` `windowServerUnavailable`, exit 70, before the profile lock and the engine.

A sessionless run can't answer a Keychain prompt, so `HeadlessKeychain` reads a persistent profile's Safe Storage key itself, with interaction not allowed, before the engine starts: `error` `keychainUnavailable` with `osStatus` instead of the engine's stderr-only exit.

## Sources

- `CGSession.h`: the dictionary is "NULL if the caller is not running within a Quartz GUI session".
- `man launchd.plist` (`SessionCreate`, `LimitLoadToSessionType`), `man launchctl` (`asuser`).
- Apple DTS on GUI code outside a session: https://developer.apple.com/forums/thread/765060, https://developer.apple.com/forums/thread/696859.
- The probe kit and its results stay outside the repository, on the Mac that ran them (`~/Library/Caches/arx-sessionless-probe`).
