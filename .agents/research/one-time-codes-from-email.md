# One-time codes from email: design draft

12 December 2026, DEV-1494. A draft only: nothing here is built. A site emails a sign-in code, and Arx's list at the code field offers it, so nobody switches to their mail to copy it. This is a different task from Apple Passwords' codes (see `apple-passwords-helper-gaps.md`).

## Sources, cheapest first

| Source | What the person grants | Reach | Cost to Arx |
|---|---|---|---|
| **macOS Mail, through the Passwords helper** | Pairing with the helper (experiment) | Any account in Mail.app, iCloud Mail included, when Mail runs | Nothing new: command 16 already returns Mail codes with a `source` (inferred, see the gaps note). Experiment-only while the helper is private API |
| **Gmail API** | Google sign-in with the `gmail.readonly` scope, per profile | Gmail and Google Workspace | OAuth client, Google's verification. `gmail.readonly` is a *restricted* scope: a public app needs Google's security assessment (CASA), renewed yearly. Unverified, it's capped at 100 test users |
| **iCloud Mail over IMAP** | An app-specific password made at account.apple.com, per profile | iCloud Mail | IMAP client (`imap.mail.me.com:993`, TLS). Apple offers no OAuth or mail API for third parties, so an app-specific password is the only door |
| **Other IMAP (Fastmail, Outlook…)** | An app password or the provider's OAuth (Outlook: Microsoft identity, `IMAP.AccessAsUser.All`) | Most providers | Same IMAP client, a provider list |
| **A signed-in webmail tab** | Nothing new: the tab is already open in the profile | Whatever webmail is open | Reading another tab's page is the privacy cost of an agent. Fragile, changes with every redesign. Rejected |

**Recommendation:** ship in this order: (1) Mail codes through the helper inside the experiment, which is free once the code row exists; (2) Gmail, behind the explicit sign-in, once Google verification is done or for testers; (3) IMAP with app passwords for iCloud and others. Gmail and IMAP aren't private API, so they don't need the experiment switch. They ship in normal builds behind their own sign-in.

## Permission

- Off until the person connects a mailbox in Settings. Nothing reads mail before that, and nothing in Arx suggests connecting unprompted, except one quiet "Connect mail for codes…" row at a code field, once per profile, which can be dismissed for good.
- Gmail: `ASWebAuthenticationSession` with PKCE, scope `gmail.readonly` only. Never `gmail.modify` or full mail; Arx doesn't mark, move or delete mail. The refresh token goes in the Keychain, one item per profile and account (`ArxEdition` names the service, so Arx Dev and Preview keep their own).
- iCloud and IMAP: the person pastes an app-specific password once, and it goes to the Keychain. Settings says it can be revoked at account.apple.com and does so on Disconnect.
- Disconnect revokes the Google token (`oauth2.googleapis.com/revoke`) and deletes the Keychain item.

## Privacy

- **Read only when asked, only what's needed.** A search runs only when a one-time-code field has focus and the person opens the list. It asks for messages from the last 10 minutes (`newer_than:10m` for Gmail, `SINCE` plus a time filter over IMAP), at most 10, and only reads what code extraction needs: the subject, the sender and the plain-text part.
- **Nothing kept.** No mail, sender or code is written to disk or logged. A code lives in memory until it's filled or the list closes. The `ApplePasswords` log category's rule holds: reasons only, never content.
- **Nothing sent anywhere** but the provider itself. No Arx server and no AI model sees mail. Extraction is local: a pattern for 4–8 digits or a 6–8 character code next to words like code, verification or one-time in the message's language, preferring the sender's domain matching the page's site.
- **Agents:** the MCP `browser_*` tools never see email codes, as they never see passwords. An agent that reaches a code field gets a hand-off (`needs: oneTimeCode`), and the person picks the row.

## Profiles are sandboxes

- A mailbox is connected to one profile. Its token and its codes exist for that profile only: another profile's code field never lists them, and the same Gmail account connected in two profiles is two connections, signed in twice.
- Private windows never search mail.
- Mail codes through the helper are the exception the setting text must state: Mail.app is one per Mac account, so the helper's codes are offered in every profile that uses Apple Passwords, exactly as the Apple Passwords source already says of passwords.

## Interface

- **Settings › General › Sign-in sources** (and a profile's own page under Settings › Profiles) gains a **Verification codes** group: "Apple Passwords" (experiment builds), then the profile's connected mailboxes, then "Connect Mail Account…" with Gmail, iCloud Mail and Other IMAP. Each mailbox row shows the address and a Disconnect button. The rows are classified `user` in `SettingsRowIndex` (accounts).
- **At the field:** a field with `autocomplete="one-time-code"`, or one Chromium's autofill classifies as a one-time code, gets a **Verification code** row above everything else: the code's digits greyed, "from Gmail · noreply@site.com, 1 min ago". Picking it fills the field. Several codes list newest first, at most three. Nothing found shows nothing; no empty row.
- **Arriving later:** while the field keeps focus, Arx searches again every 5 seconds for up to 2 minutes (Gmail: `users.history.list` since the last check, cheap), and the list updates in place. No notification, no badge.
- **Field recognition** needs the engine change already asked for in DEV-1496/DEV-1494: today Arx's sign-in provider is never asked about a code field.

## What's possible, what isn't

- **Possible:** Gmail and IMAP, by the person's explicit grant, in normal builds; Mail codes through the helper in experiment builds.
- **Not possible:** reading Messages or Mail codes through a public macOS API in a Chromium browser. Security code autofill is WebKit and AppKit text fields only (`NSTextContentType.oneTimeCode`). Messages codes reach Arx only through the helper.
- **Not wanted:** reading Mail.app's store on disk (Full Disk Access, every mail), or an Arx-side mail relay.

## Open questions for Max

1. Is Google's restricted-scope verification worth it, or does Gmail stay a "testers" feature until there's demand?
2. Should a filled email code mark its message read? That needs `gmail.modify`, a wider scope. The draft says no.
3. Arx's `browser_*` tools hand codes to the person today. Should a person be able to let an agent fill a code it never sees, as `browser_password_sign_in` does for passwords?
