# Apple Passwords helper: every command against what Arx uses

12 December 2026, DEV-1496 and DEV-1494. What Apple's `PasswordManagerBrowserExtensionHelper` answers, what Arx asks it, and why the rest is unused.

## Method

Static reading only: `strings` on the helper in `/System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app` (macOS 27.3, built 20 Nov 2026) and `otool -oV` for its Objective-C selectors. No session started the helper, and nothing here came from Max's passwords or codes.

Update, DEV-1532 (12 Dec): the handlers are Objective-C, not Swift. `xcrun dyld_info -arch arm64e -objc` lists `-[CommandHandler _handle…Command:completionHandler:]` with their addresses, and `xcrun objdump --macho --arch=arm64e -d` names each selector and string the handlers use. The key strings sit behind a pointer table in `__DATA_CONST,__const`, read from the file. So the shapes for 6, 7, 16, 17, 20 and 21 below are read from the helper's own code. They're still unconfirmed by a captured exchange, and the macOS 27.3 build is a seed, so a later build may differ.

Public sources (searched 12 Dec, notes in the orchestrator's `apw-protocol-public-sources.md`): no client documents 20 or 21. Apple's own extension (3.0.4, 3.4.1 on this Mac) knows 0–18 and 1984. Its strong-password row opens Passwords or Safari and never asks the helper for a password.

## Command numbers

The helper's `stringForExtensionCommand:` table lists its commands in order. Entries 0–17 match the numbers swift-keychain-tools already used, which also come from captured traffic, so 18–21 are taken from the same order:

| # | Helper's name | swift-keychain-tools | Arx before | Arx now |
|---|---|---|---|---|
| 0 | EndOp | `end` | no | no: closes an operation; the pipe needs none |
| 1 | Unused1 | `unused` | no | no |
| 2 | ChallengePIN | `handshake` | yes, pairing | yes |
| 3 | SetIconNTitle | `setIconAndTitle` | no | no: pushed by the helper for the extension's toolbar icon; Arx has its own key |
| 4 | GetLoginNames4URL | `getLoginNamesForURL` | yes | yes |
| 5 | GetPassword4LoginName | `getPasswordForLoginName` | yes | yes |
| 6 | SetPassword4LoginName_URL | `setPasswordForLoginNameAndURL` | no | client: `save`, since DEV-1524. Apple's extension 3.4.1 sends every save through 6: new accounts, changed and set passwords, each as `{ACT: MAYBE_ADD, URL: "", USR: "", PWD: "", NURL, NUSR, NPWD}` with its subject as the QID, and it ignores the reply. The helper runs the query directly and asks with its own "Save Password?" or "Update Password" alert |
| 7 | NewAccount4URL | `newAccountForURL` | no | no, since DEV-1524: the helper's 7 handler shows a local-authentication prompt (Touch ID) before running the query, and Apple's extension never sends 7 |
| 8 | TabEvent | `tabEvent` | no | no: the helper pushes these to the extension. Arx's tabs never reach the helper |
| 9 | PasswordsDisabled | `passwordsDisabled` | no | no: a push. Arx treats a refused search as unpaired |
| 10 | ReloginNeeded | `reloginNeeded` | no | no: a push. Same handling as 9 |
| 11 | LaunchiCP | `launchICloudPasswords` | no | no: opens the extension's popup; there is none |
| 12 | iCPStateChange | `iCloudPasswordsStateChange` | no | no: a push about the extension |
| 13 | LaunchPasswordsApp | `launchPasswordsApp` | no | no: Arx opens Passwords with `NSWorkspace`. The helper's `searchQueryURL` and `newPasswordWithSuggestedURL` keys suggest it can open a login or the new-password sheet. Follow-up |
| 14 | Hello | `getCapabilities` | no | client: `capabilities`, needs no pairing |
| 15 | OneTimeCodeAvailable | `oneTimeCodeAvailable` | no | no: a push when macOS receives a code. Useful once a code field is open. Follow-up |
| 16 | GetOneTimeCodes | `getOneTimeCodes` | no | client: `oneTimeCodes` (`ACT: GHOST_SEARCH`, no codes) and `oneTimeCode` (`ACT: SEARCH`) |
| 17 | DidFillOneTimeCode | `didFillOneTimeCode` | no | client: `didFillOneTimeCode`, for a Messages or Mail code only. The handler has two branches. A body with `oneTimeCode: {guid}` marks that code used (`consumeMessagesOneTimeCodeWithGUID:`) and is never answered. Any other body is a query (`TYPE`, `frameURLs`, `username`) that shows the local-authentication prompt and answers with the code: Apple's extension uses that to fetch a saved verification code. Arx used to send `guid` at the top level with `ACT: UPDATE`, which landed in the query branch. See "One-time codes" |
| 18 | SetUpTOTPGenerator | new, `setUpTOTPGenerator` | no | no: adds a code generator from an `otpauth://` URI on a page (`setUpTOTPURI`, `scanForOTPURI`). Needs a page scan and the person's yes. Follow-up |
| 19 | DidCancelPINPairing | new, `didCancelPINPairing` | no | no: Arx stops the helper when the pairing sheet is cancelled. Telling it first would be tidier. Small follow-up |
| 20 | GetStrongPasswordSuggestions | new in 27.3, `getStrongPasswordSuggestions` | no | client: `strongPassword`, used when Hello says `supportsAutomaticStrongPasswords`. Shape read from the handler: see "Strong passwords" |
| 21 | DidFillGeneratedPassword | new in 27.3, `didFillGeneratedPassword` | no | client: `didFillGeneratedPassword`, posted. The handler builds no reply |
| 1984 | OpenURLInSafari | `openURLInSafari` | no | no: a push asking the browser to open a URL in Safari. Never followed |

`ACT` values (the encrypted body's action): DELETE 0, UPDATE 1, SEARCH 2, ADD_NEW 3, MAYBE_ADD 4, GHOST_SEARCH 5. Arx uses 2, 4 and 5. Commands 20 and 21 don't read `ACT`. Arx still sends 3 with 21, which the helper ignores.

### How the helper answers (all commands)

`handleCommandObject:completionHandler:` switches on `cmd`. Every handler checks the session's `TID` (`_validateSMSGUsernameInInputObject:`), decrypts `payload.SMSG.SDATA`, and finishes by calling its completion handler. On any failure it calls the handler with nil, and the reader then writes nothing back. So a malformed request is dropped without a reply, never answered with an error status. A reply is `{cmd, payload: {SMSG: {TID, SDATA}, QID}, tabId, frameId}` under the request's own `cmd` (20 answers as 20), and repeats the request's `QID`.

## Capabilities (the Hello reply)

`canFillOneTimeCodes`, `scanForOTPURI`, `shouldUseBase64`, `canSaveAccountWithEmptyUserName`, `canOpenPasswordsAppToNewPasswordSheet`, `supportsAutomaticStrongPasswords`, `operatingSystem` {`name`, `majorVersion`, `minorVersion`}. Arx reads the first, the last two booleans and `canSaveAccountWithEmptyUserName`. Anything missing counts as off, so an older or newer macOS turns a feature off instead of failing.

**The reply's shape on macOS 27.3**, read from the 14 handler on 12 Dec (DEV-1532, second round):
- It's `{cmd: 14, capabilities: {…}}`, with the capabilities at the top level. There's no `payload`, no `STATUS` and no encryption, and it answers before pairing too.
- Five flags are `kCFBooleanTrue`, so JSON gets `true`: `shouldUseBase64`, `canFillOneTimeCodes`, `scanForOTPURI`, `canSaveAccountWithEmptyUserName` and `canOpenPasswordsAppToNewPasswordSheet`.
- `supportsAutomaticStrongPasswords` is a constant integer `@1` (`__objc_intobj`, encoding `i`), so JSON gets `1`, not `true`.
- `operatingSystem` is `{name: "macos", majorVersion, minorVersion}`, the numbers coming from `NSProcessInfo.operatingSystemVersion`.

Arx used to decode flags as strict `Bool`. The `1` threw, the whole `HelperResponse` decode failed before the reply was logged, and the failure surfaced as `unexpectedReply` after 0 ms. Capabilities never loaded, so 20 was never asked, and every strong password came from Security's generator.

Now:
- A flag reads as a boolean, a number (non-zero is on) or `"true"`/`"1"`.
- A capabilities block that can't be read leaves capabilities missing without failing the reply.
- A Hello that fails no longer stops Arx asking 20, which still has its 700 ms deadline.
- A reply Arx can't read is logged with its `cmd`, `STATUS` and key names, never its values.

## Strong passwords

- **Helper:** command 20, read from `_handleGetStrongPasswordSuggestionsCommand:completionHandler:`.
  - **Request body:** `URL` (it calls `URLWithString:` and takes the host, or keeps the string when that fails, so a bare host works), `passwordRules` (string), `minLength`, `maxLength` (numbers). It reads no `ACT`.
  - **Rules:** it parses `passwordRules` itself (`WBSPasswordRuleParser`), falls back to Safari's per-domain rules (`passwordRequirementsByDomain`, `defaultRequirementsForDomain:`), and makes `generatedPasswordMatchingRequirements:` plus `generated15CharacterAlphanumericPassword`.
  - **Reply:** the encrypted body is `{typablePassword, alphanumericPassword}` and nothing else, with **no `STATUS`**. Arx's parser required `STATUS` and treated this reply as unreadable, so every fill fell back to Security's generator. That's the "from the helper false" in Max's 12 Dec log. Fixed in DEV-1532 (`DecryptedPayload.parse(_:requiresStatus:)`).
  - **Silent drops:** no reply when the `TID` check fails, the body doesn't decrypt, `URL` is empty, or `WBSAutoFillQuirksManager` has no shared instance yet (`getSharedInstance:allowingUpdatingFromServer:` returned nil).
- **Fallback, public API:** `SecCreateSharedWebCredentialPassword()` (Security, macOS 11+) returns a password in Safari's own `xxxxxx-xxxxxx-xxxxxx` format. It ignores page rules. The client uses it when the helper doesn't say it makes passwords or answers with nothing usable. On the ticket's open question, the app offers a strong password only once Arx is paired, so the helper keeps every password it fills.
- **Filled:** command 21 tells the helper, which keeps the password among Passwords' generated passwords (`addGeneratedPassword:forProtectionSpace:inPrivateBrowsingSession:`) until the account is saved. It reads `URL`, `PWD` and `inPrivateBrowsing`, builds the site's HTML-form protection space, and **never answers**. Arx waited 30 s for that answer on a pipe that takes one request at a time, so every later fill queued behind it. That was the 6–30 s in DEV-1532. Arx now posts 21 without waiting. Arx never sends it for a private window.

## One-time codes

The helper answers command 16 from two places:

1. **Verification codes saved with a login** in the Passwords app (TOTP). Replies carry `username`, `domain`, `code`.
2. **Codes macOS received in Messages and Mail.** The helper holds `SFAppAutoFillOneTimeCodeProvider` and calls `currentOneTimeCodesForWebBrowserWithWebsiteFrameURLs:fieldClassification:` and `consumeMessagesOneTimeCodeWithGUID:`. Entries then carry `source` and `guid`, and command 17 marks the code used by its guid.

Read from the handlers (DEV-1532): command 16 with `ACT: SEARCH` fills in the codes (`shouldPopulateSensitiveData` is `ACT == 2`) without a prompt, which is how Arx reveals a picked code. Command 17 reports a Messages or Mail code used only as `{oneTimeCode: {guid}}`. Since then, Arx sends that, posted, and sends nothing after a code from Apple Passwords, since any other 17 body asks for Touch ID and fetches the code again.

So a paired experiment build may get Messages and Mail codes for free, the same ones Safari offers. That bears on DEV-910 (one-time codes from Messages and Mail). No public API gives them to a non-WebKit app: `NSTextContentType.oneTimeCode` works only in AppKit text fields, and Chromium's fields aren't. The `source` strings for each kind are inferred, and the client maps anything with "message", "sms" or "mail" in it.

## How it reaches the page (built 12 Dec)

- **Engine** (`autofill_bridge.mm`, needs the rebuild): the sign-in provider is asked about new-password and confirmation fields of a form Chromium's password manager parsed, and about fields with `autocomplete="one-time-code"`, once the app calls `ArxEngineSetSignInProviderKinds`. Only Apple Passwords experiment builds call it, so normal builds ask about sign-in fields alone, as before. Never where an extension owns the profile's passwords. The ask says `"field":"newPassword"` with `"maxLength"` when the page set one, or `"oneTimeCode"`, and never what the field holds. A fill for a new password also fills its confirmation; a fill for a code puts the code in the code field.
- **App** (`ApplePasswordsAutofill`): a new-password field gets **Use Strong Password** once Arx is paired. Until then it gets the row to pair, so no password is made that nothing keeps. On a pick, the password is made, filled and reported (21). A code field lists up to three **Verification Code** rows, labelled Apple Passwords with the account, From Messages, or From Mail. On a pick, the code is revealed, filled and reported (17). No row carries a password or a code.
- **Not available to the engine:** the page's `passwordrules` attribute. Chromium's `FormFieldData` doesn't carry it, so the helper is asked with `maxLength` only. A field shorter than the password gets its first characters.
- **Saving (DEV-1524, app only):** when Chromium offers to save a password (`passwordSaveOffers`, http and https alike) in a tab holding a strong password Arx filled for the same host, `PasswordSaveRouting` sends it to the helper as command 6 with `ACT: MAYBE_ADD` and `NURL` host[:port], posted without waiting, and answers Chromium Not Now, so Arx's own sheet doesn't offer it a second time. The helper's alert asks the person. An account with no user name is left to Arx's sheet unless Hello says `canSaveAccountWithEmptyUserName`.
- **Not built yet:** saving when Chromium makes no offer of its own: its save prompt is off in a profile where the iCloud Passwords extension took `passwordSavingEnabled`, and its submission detection doesn't fire on every form. That needs an engine hook on form submission. Follow-up.
- **What showed a save prompt in 0.5.0:** most likely the iCloud Passwords extension, which saves through the helper's own alert (and special-cases Discord in its code). Arx never sent saves to Apple Passwords before DEV-1524, which is why nothing offered one on http://localhost.

## Confirm on Max's run

Since DEV-1532, experiment builds log every helper request in category `ApplePasswords`, as `helper: …` lines with the command, `ACT`, time, and the reply's `cmd`, status and key names, never a value. Frames no request took are logged as `helper: skipped a frame`. Read them with `/usr/bin/log show --predicate 'subsystem == "dev.capturecontext.arx" AND category == "ApplePasswords"' --last 10m`.

1. After pairing, or at the first strong password: `helper: Hello says supportsAutomaticStrongPasswords true, canFillOneTimeCodes …`.
2. On Use Strong Password: `helper: GET_STRONG_PASSWORD_SUGGESTIONS (20), ACT none, answered as cmd 20 in N ms`, then `… reply status 0, keys [alphanumericPassword, typablePassword]`, then `strong password: from the helper true`. A `no answer (timedOut)` line means one of the silent drops above. The fill still falls back in 0.7 s, and the next line names the reason.
3. After the fill: `helper: posted DID_FILL_GENERATED_PASSWORD (21), ACT 3, no reply awaited`.
4. Command 16 on a site with a saved verification code lists it. With a fresh Messages code, a second entry has a `source` and a `guid`.
5. Submit the form after a strong password: `helper: posted SET_PASSWORD_FOR_LOGIN_NAME_AND_URL (6), ACT 4, no reply awaited` and `save: sent to Apple Passwords`, then the Passwords helper's Save Password alert, and no Arx save sheet.
