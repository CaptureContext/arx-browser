# PasswordsHelperClient

Reads saved logins from Apple Passwords through Apple's `PasswordManagerBrowserExtensionHelper`, the native host behind the iCloud Passwords extension (DEV-1487). An experiment: the target exists only when the build sets `ARX_APW_EXPERIMENT=1` (`make install ARGS="--apw-exp"`); releases refuse that switch.

- Arx starts the helper as its own child process. The helper's launch constraint accepts a parent holding `com.apple.developer.web-browser.public-key-credential`, which signed Arx builds carry for passkeys (DEV-558). Unsigned and Debug builds are refused.
- Pairing is SRP-6a with the six-digit code macOS shows. The session key stays in this process: every launch of Arx, and every time the helper quits, pairs again.
- The helper is told the browser is "Arx". It is never given another browser's name.
- `logins` asks for account names only. `password` asks for one account's password when the person picks it, to fill it at once; macOS may ask for Touch ID first.
- `capabilities` reads what the helper says it can do (its Hello reply, no pairing needed). Anything it doesn't say counts as off (DEV-1496).
- `strongPassword` suggests a password for a new-password field: the helper's, following the page's rules, when it says it makes them; otherwise one in the same format from Security's `SecCreateSharedWebCredentialPassword`. `didFillGeneratedPassword` and `save` report a fill and offer the account to Apple Passwords. The helper asks the person in its own alert before saving anything.
- `oneTimeCodes` lists the verification codes on offer for a site without the codes: Apple Passwords' own and, through macOS's code provider, recent Messages and Mail codes. `oneTimeCode` reveals one when it's picked, and `didFillOneTimeCode` reports it used (DEV-1494).
- `.agents/research/apple-passwords-helper-gaps.md` lists every helper command and whether Arx uses it.
- Nothing from Apple Passwords is logged, written to disk or sent anywhere. `PasswordsHelperSecret`, `PasswordsHelperGeneratedPassword` and `PasswordsHelperCode` redact themselves in descriptions and mirrors.
- Protocol and crypto come from `_ApplePasswordsHelper` (swift-keychain-tools' `ApplePasswordsHelper` module). Its Unix socket relay and session file aren't used.

Tests run against a fake helper that does the helper's side of SRP (`PasswordsHelperTests`); nothing starts Apple's helper.
