# Apple Passwords helper: every command against what Arx uses

12 December 2026, DEV-1496 and DEV-1494. What Apple's `PasswordManagerBrowserExtensionHelper` answers, what Arx asks it, and why the rest is unused.

## Method

Static reading only: `strings` on the helper in `/System/Cryptexes/App/System/Library/CoreServices/PasswordManagerBrowserExtensionHelper.app` (macOS 27.3, built 20 Nov 2026) and `otool -oV` for its Objective-C selectors. No session started the helper, and nothing here came from Max's passwords or codes. The helper's handlers are Swift, so their bodies weren't read. Body shapes come from the key strings the helper holds, not from a captured exchange. Each one is marked **inferred** until a real run confirms it.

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
| 6 | SetPassword4LoginName_URL | `setPasswordForLoginNameAndURL` | no | no: updating a saved password. The `ACT: UPDATE` body shape is unknown. Follow-up |
| 7 | NewAccount4URL | `newAccountForURL` | no | client: `save` (`ACT: MAYBE_ADD`). The helper shows its own Save Password alert (`RememberLoginAndPassword` / `DoNotRemember`), so nothing is saved without the person's answer there. Engine wiring is a follow-up |
| 8 | TabEvent | `tabEvent` | no | no: the helper pushes these to the extension. Arx's tabs never reach the helper |
| 9 | PasswordsDisabled | `passwordsDisabled` | no | no: a push. Arx treats a refused search as unpaired |
| 10 | ReloginNeeded | `reloginNeeded` | no | no: a push. Same handling as 9 |
| 11 | LaunchiCP | `launchICloudPasswords` | no | no: opens the extension's popup; there is none |
| 12 | iCPStateChange | `iCloudPasswordsStateChange` | no | no: a push about the extension |
| 13 | LaunchPasswordsApp | `launchPasswordsApp` | no | no: Arx opens Passwords with `NSWorkspace`. The helper's `searchQueryURL` and `newPasswordWithSuggestedURL` keys suggest it can open a login or the new-password sheet. Follow-up |
| 14 | Hello | `getCapabilities` | no | client: `capabilities`, needs no pairing |
| 15 | OneTimeCodeAvailable | `oneTimeCodeAvailable` | no | no: a push when macOS receives a code. Useful once a code field is open. Follow-up |
| 16 | GetOneTimeCodes | `getOneTimeCodes` | no | client: `oneTimeCodes` (`ACT: GHOST_SEARCH`, no codes) and `oneTimeCode` (`ACT: SEARCH`) |
| 17 | DidFillOneTimeCode | `didFillOneTimeCode` | no | client: `didFillOneTimeCode`, by the code's `guid` |
| 18 | SetUpTOTPGenerator | new, `setUpTOTPGenerator` | no | no: adds a code generator from an `otpauth://` URI on a page (`setUpTOTPURI`, `scanForOTPURI`). Needs a page scan and the person's yes. Follow-up |
| 19 | DidCancelPINPairing | new, `didCancelPINPairing` | no | no: Arx stops the helper when the pairing sheet is cancelled. Telling it first would be tidier. Small follow-up |
| 20 | GetStrongPasswordSuggestions | new, `getStrongPasswordSuggestions` | no | client: `strongPassword`, used when Hello says `supportsAutomaticStrongPasswords` |
| 21 | DidFillGeneratedPassword | new, `didFillGeneratedPassword` | no | client: `didFillGeneratedPassword` |
| 1984 | OpenURLInSafari | `openURLInSafari` | no | no: a push asking the browser to open a URL in Safari. Never followed |

`ACT` values (the encrypted body's action): DELETE 0, UPDATE 1, SEARCH 2, ADD_NEW 3, MAYBE_ADD 4, GHOST_SEARCH 5. Arx uses 2, 4 and 5. It uses 3 for a filled generated password (inferred).

## Capabilities (the Hello reply)

`canFillOneTimeCodes`, `scanForOTPURI`, `shouldUseBase64`, `canSaveAccountWithEmptyUserName`, `canOpenPasswordsAppToNewPasswordSheet`, `supportsAutomaticStrongPasswords`, `operatingSystem` {`name`, `majorVersion`, `minorVersion`}. Arx reads the first, the last two booleans and `canSaveAccountWithEmptyUserName`. Anything missing counts as off, so an older or newer macOS turns a feature off instead of failing.

## Strong passwords

- **Helper:** command 20. The helper holds `passwordRules`, `minLength`, `maxLength` (request, inferred) and `typablePassword`, `alphanumericPassword` (reply variants, as Safari's "Other Options…"). It parses `passwordrules` itself (`parsePasswordRules:error:`, `generatedPasswordMatchingRequirements:`). The client reads `PWD`, `password` or `strongPassword` first, then the two variants.
- **Fallback, public API:** `SecCreateSharedWebCredentialPassword()` (Security, macOS 11+) returns a password in Safari's own `xxxxxx-xxxxxx-xxxxxx` format. It ignores page rules. The client uses it when the helper isn't paired, doesn't say it makes passwords, or answers with nothing usable. This answers the ticket's open question: a suggestion doesn't wait for pairing. Saving it to Apple Passwords does.
- **Filled:** command 21 tells the helper, which keeps the password among Passwords' generated passwords (`addGeneratedPassword:forProtectionSpace:inPrivateBrowsingSession:`) until the account is saved. Arx never sends it for a private window.

## One-time codes

The helper answers command 16 from two places:

1. **Verification codes saved with a login** in the Passwords app (TOTP). Replies carry `username`, `domain`, `code`.
2. **Codes macOS received in Messages and Mail.** The helper holds `SFAppAutoFillOneTimeCodeProvider` and calls `currentOneTimeCodesForWebBrowserWithWebsiteFrameURLs:fieldClassification:` and `consumeMessagesOneTimeCodeWithGUID:`. Entries then carry `source` and `guid`, and command 17 marks the code used by its guid.

So a paired experiment build may get Messages and Mail codes for free, the same ones Safari offers. That bears on DEV-910 (one-time codes from Messages and Mail). No public API gives them to a non-WebKit app: `NSTextContentType.oneTimeCode` works only in AppKit text fields, and Chromium's fields aren't. The `source` strings for each kind are inferred, and the client maps anything with "message", "sms" or "mail" in it.

## What's still needed to show any of it on a page

The engine's sign-in provider (`autofill_bridge.mm`, `SignInFields`) asks Arx only about username and current-password fields. It deliberately skips new-password and confirmation fields, and one-time-code fields never reach it. Rows for "Use Strong Password" and "Verification code" need:

1. **Engine:** the ask carries a field kind (`newPassword`, `oneTimeCode`), with the field's `passwordrules`, `minlength` and `maxlength`. One fill fills a password into the new and confirmation fields, another fills a code into the code field. Native change and rebuild.
2. **App:** `ApplePasswordsAutofill` answers those kinds with rows from the client above. After the fill, it reports 17 or 21 and offers to save (7) when the form submits.

## Confirm on Max's run

In the order a run would reach them, each on an experiment build Max installs:

1. Hello's reply has `supportsAutomaticStrongPasswords` and `canFillOneTimeCodes` true on macOS 27.3.
2. Command 20 answers a password, with `PWD` or another key. If it answers `unknownAction` (status 8), the `ACT` is wrong; try 5.
3. Command 16 on a site with a saved verification code lists it. With a fresh Messages code, a second entry has a `source` and a `guid`.
