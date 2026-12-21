# ChromiumEngine

ABI11 inspection reads only already loaded ordinary main documents. The runtime
returns historical semantic nodes with declared omissions, never form values or
raw DOM. Trusted per-client/grant scopes, monotonic requests and page generations
reject late or foreign callbacks. `inspectionDocumentIsCurrent` checks native
document/page/scope liveness; DOM validity requires the asynchronous renderer
reference validation seam and never authorizes a later action. Scope revocation
cancels pending reads and invalidates retained snapshots. Native hard output and
handle limits are checked again before decoding/copying into Swift.

Swift runtime, page ownership, framework loading, and navigation API. The main actor confines calls to Chromium’s UI thread. The framework remains loaded for the process lifetime. Features consume domain contracts through services, not this native implementation directly.

ABI 2 adds asynchronous profile preparation, before-unload decisions, renderer failure and navigation-entry history. `makePage(profile:)` uses a dedicated native profile per UUID; nil preserves the legacy Default profile. Profile keep-alives remain owned by the runtime until shutdown.

DEV-1116: Chromium ends a navigation it doesn't commit, such as one that became a download or a stop, with `ERR_ABORTED` and no error page. `ChromiumPage` keeps the error the page already had, usually none, instead of reporting `ERR_ABORTED` as a page error.

ABI 3 adds preparePrivateProfile/releasePrivateProfile and clearCacheAndReload. A released private ID cannot be reopened as a disk-backed profile.

prepareProfile initializes persistent profile storage without a webpage; makePage(profile:) reuses that preparation. Nil continues to refer only to Chromium’s original Default directory.

ABI 4 exposes copied `ChromiumDownloadEvent` values and profile/GUID cancellation. Subscriptions replay current records and initialization markers, then observe updates independently of page lifetime. Native strings never escape the callback; runtime shutdown finishes subscriptions and drops in-memory records. Cancellation after shutdown is rejected before calling native code.

ABI5 exposes `capture(_:limits:)` and copied `ChromiumCapture` values. The runtime validates limits before dispatch and native lengths before copying borrowed bytes. Task cancellation removes and resumes the continuation immediately, then cancels native work; page close and shutdown drain outstanding continuations. Late callbacks cannot resume a canceled request or another capture. Native rendering, PNG encoding, and protected-surface behavior require the real framework fixture gate.

ABI5 also appends an explicit run option for Chromium’s supported mock Keychain. `mockKeychainForTesting` defaults to false, preserving the real Keychain path. Only the standalone runner passes true after validating its own fresh disposable fixture. Mock mode cannot establish production Keychain persistence or security.

`prepareHostAllocator()` forwards to the guarded host-only startup wrapper before Foundation configuration. Callers must stop on failure, which emits a native diagnostic without using AppKit. The framework loader checks the owned delegating zone before `dlopen` and PartitionAlloc replacement afterward; startup-order failures are typed `allocatorBootstrapFailed` errors. Missing files retain `frameworkMissing`. The Debug entry probe remains read-only and only logs when the runner supplies a nonempty smoke title.

ABI6 adds opt-in `observeMedia`, copied media snapshot/activation streams, and revision-checked `performMedia`. Requests drain once on cancellation, page close, or shutdown; stale generations cannot acknowledge a replacement source. Observation never starts a player. Private pages are refused before native dispatch. The boolean-only private metadata policy probe is for controlled validation, not permission to expose private media. Controlled native video fixtures complement wrapper tests; OS surface behavior remains separate acceptance.

ABI7 adds opt-in, profile-scoped extension inventories and revision-bound enable/disable/remove. The runtime copies bounded native metadata, preserves unknown disable reasons, rejects inventories from another runtime, and cancels/drains pending callbacks. Enable is limited to an MV3 extension disabled solely by the user; pending permission review is never granted. Private profiles are unavailable. `enableExtensions` defaults to false. The separate `extensionFixtureForTesting` option requires mock Keychain, uses native-owned fresh storage, and can load only the compiled-in MV3 fixture. Fixture-only permission escalation exercises rejection, not CRX update permission review.

ABI8 adds synchronous `isMediaSourceCurrent(_:generation:)`. Runtime state, exact page object ownership, non-private context and nonzero generation are checked before querying the live native observer. Cached media snapshots are not validation authority. Call immediately before focus on the same actor turn; missing native support is rejected at framework loading.

ABI32 adds `seekMedia(_:generation:revision:to:)`, which shares the media request queue, cancellation and generation checks with `performMedia` and needs the source's `.seek` action, plus synchronous `mediaPosition(_:)` and `setAudioMuted(_:_:)` for observed ordinary pages. `setAudioVolume(_:_:)` (DEV-800) calls `ArxEngineSetPageAudioVolume`, which `ChromiumFramework` looks up beside the ABI table; `supportsAudioVolume` is false on engines built before it. A position read copies one native value; nothing is published per frame.

DEV-873 adds `unload(_:reason:)`, `isUnloaded(_:)`, `restoreUnloadedPage(_:)` and `supportsPageUnloading`, over the engine's `ArxEngineUnloadPage`, `ArxEnginePageIsUnloaded` and `ArxEngineRestoreUnloadedPage` exports, which `ChromiumFramework` looks up beside the ABI table (all three, or none). `unload` answers `unloaded`, `alreadyUnloaded`, `refused` with the engine's `ChromiumPageUnloadBlockers`, `busy` while the page loads, or `unavailable` for older engines, closed pages and a stopped runtime. `ChromiumPage.Navigation.isUnloaded` follows each `page_changed`. DEV-1107 adds `ChromiumPageUnloadReason.windowClosedAnswered`, `unloadBlockers(_:reason:)` and `supportsAnsweredUnloads` over `ArxEnginePageUnloadBlockers` and `ArxEngineUnloadAnsweredPage`, looked up with the others but optional: without them nothing is asked and the answered reason is unavailable.

DEV-1539 adds `keep(_:running:drawn:)`, `holdsFrame(_:)`, `hasPainted(_:)` and `supportsKeepingPages`, over `ArxEngineSetPageKept`, `ArxEnginePageHoldsFrame` and `ArxEnginePageHasPainted` (`ChromiumPageKeep.swift`). An engine without all three keeps nothing, and `hasPainted` is nil.

DEV-1293: `setSharedHistory(_:back:forward:)` tells a page's swipe that the tab's WebKit page is right behind or ahead of its current entry, and `observeSharedHistorySwipes(_:)` hears a swipe released that way, through `ArxEngineSetPageSharedHistory` and `ArxEngineSetSharedHistoryHandler`, optional exports beside the ABI table; `supportsSharedHistory` is false on engines built before them, whose swipe reaches only the page's own history.

DEV-1487 (in every engine; only Apple Passwords experiment builds of the app register a provider): `provideSignIn(_:)` hears the engine's sign-in asks and picks (`ChromiumSignInEvent.ask(request:site:field:typed:)`, `.focused(request:site:)` for a sign-in form's password field taking focus, and `.picked(request:row:)`), `answerSignIn(_:request:rows:)` answers with `ChromiumSignInRow`s, and `fillSignIn(_:request:username:password:)` hands an account to Chromium's password manager to fill, clearing its bytes of the password after. They go through `ArxEngineSetSignInProvider`, `ArxEngineAnswerSignIn` and `ArxEngineFillSignIn`, optional exports beside the ABI table looked up together; `supportsSignInProvider` is false on engines built before them, where autofill shows only Chromium's own suggestions.

DEV-1519 (`ChromiumWidevine.swift`): `setWidevineEnabled(_:)` consents to Google's Widevine CDM and waits for the component updater to install it, or withdraws consent and removes it; `setWidevineSite(_:origin:profile:)` sets a profile's Helium DRM content setting for an https origin, or its default with no origin; `clearWidevineSites(profile:)` clears every origin's. They go through `ArxEngineWidevineIsAvailable`, `ArxEngineSetWidevineEnabled`, `ArxEngineSetWidevineSite` and `ArxEngineClearWidevineSites`, optional exports looked up together; `supportsWidevine` is false on engines built before Helium 0.23 or without the CDM component.

DEV-878: `navigationState(_:)` copies an ordinary page's back/forward entries through `ArxEngineCopyNavigationState`, `makePage(profile:restoring:at:)` makes a page that takes them (nil when the engine can't, the bytes are unreadable or they don't end at the address), and `loadRestoredPage(_:)` loads it. `ChromiumFramework` looks the three exports up beside the ABI table; `supportsNavigationState` is false on engines built before them.

DEV-907: `observePageBadges()` registers with `ArxEngineSetPageBadgeHandler`, when the engine has it, and hands each page's Badging API report to `onPageBadge`: nil clears it, `.some(nil)` is a badge without a number, else the count. The engine also clears it when the page commits a new document (a reload included); same-document navigation keeps it.

ABI53 (DEV-906) gives `ChromiumMediaSource` the `.nextTrack` and `.previousTrack` actions, which `performMedia` sends like the others and which complete once the session has them, plus the session's `artist` and `artwork` (PNG bytes, at most 256 px a side; larger than `maximumArtworkSize` is dropped). A snapshot with an action bit past the ABI's is refused.

ABI33 adds `startDownload(profileKey:url:)`, which returns the new item's GUID once Chromium has created it; the item's first `downloadEvents()` change arrives before it returns. It throws `ChromiumDownloadStartFailure` (`unavailable`, `failed(interruptReason:)`, `timedOut`) and refuses private profile keys and non-http(s) URLs or URLs with credentials. It isn't cancellable once sent; shutdown answers pending starts with `unavailable`.

ABI9 adds `approveClose`, `consumeClose` and `cancelClose`. Approval caches the native epoch accompanying the last published navigation, never substitutes a newly queried epoch for stale Swift state, and is bound to one runtime/page/request. Requests time out and cancel promptly while native retains its exact tagged physical callback slot until callback or reset. Consumption is synchronous: native validates/destroys, then Swift removes ownership and invalidates the page without a second destroy. Page closure/shutdown drain pending requests and revoke outstanding grants. `supportsAuthorizedClosing` reports the immutable native function set, so dependencies composed before startup retain the capability. Execution separately requires a running runtime.

Favorite icon reads require an explicit ordinary-profile allowlist and use Chromium's exact-page favicon database lookup; on a miss, native fetches the site's icon from its root page or `/favicon.ico` (never the saved URL) without cookies and stores it in that profile. The wrapper copies and validates PNG metadata within 32px/64KiB limits. Monotonic request IDs and profile-membership generations reject queued callbacks after cancellation, profile removal/recreation, and completion-before-task-resume races. No request may turn a private or released-private identity into ordinary storage. Missing icons return nil; unavailable/invalid/limited/timeout/busy responses remain typed failures.

Change notifications capture the ordinary profile membership generation while the page is alive. Their validity survives page closure, allowing a just-written favicon to refresh Favorites, but profile removal/recreation invalidates queued events and old-page callbacks.

Ordinary page close and terminal loading/URL/error transitions also emit generation-bound refreshes, recovering database updates whose weak native notification was discarded during document teardown. Every page change carries `pageURLs`: the address Chromium reported or the page showed, plus the web addresses its current load went through (redirects, same-document changes; at most eight, reset when a new load starts, after one change names the outgoing addresses, since a replaced document's notification can be lost), because Chromium's favicon database updates those aliases alongside it (DEV-940). Server redirects whose middle addresses no snapshot showed arrive through ABI51's `site_icon_redirects`; addresses new to the page then send one more change, and a chain native reports as truncated (more than eight addresses, or one too long) makes that load's changes profile-wide until the next load starts, so earlier aliases refresh after the favicon is stored. Until Chromium reports the page's icon, native also sends each same-document commit's address (Chromium maps the coming icon to those too), and a trail that overflows in that window turns the load profile-wide the same way. A native change also carries the favicon's `iconURL`, and each lookup answer its bitmap's `iconURL`, since every page mapped to one favicon shares its bitmap. A page that never showed a web address emits nothing. Only clearing a profile's history emits a profile-wide change (`pageID` nil, `pageURLs` empty, `isProfileWide`). When a subscriber's bounded buffer drops an older change, a profile-wide change for that profile takes its place. Changes carry no icon bytes. Loading progress, title and history-only snapshots do not trigger refreshes; private, removed and replaced profile scopes remain excluded.

`documentRevision(for:)` synchronously reads the existing ABI9 page close-generation authority for an exactly owned live page. It returns nil before readiness, after disposal, for foreign pages or when the native query is absent. Screenshot authorization uses this value to reject native navigation that precedes queued Swift page-change delivery. It introduces no ABI change and makes no DOM/action-reference guarantee.

Reference clicks use `ChromiumReferenceClickRequest` and return a nonthrowing
`ChromiumReferenceClickResult`, preserving whether the input was not dispatched,
was dispatched, or might have been dispatched when cancellation or timeout wins.
A dispatch receipt is not proof of website success or navigation completion.
Requests retain the exact inspection snapshot and an independent operation UUID;
page and trusted client/grant scope remain separate runtime arguments. The app
must require its latest snapshot actually released to that client. Native code
may conservatively reject an older snapshot as soon as a newer scoped snapshot
is created, even if that newer read is never released. Neither layer replays a
mutation automatically, and duplicate receipts preserve the earlier disposition.

`clickInspectionReference(_:on:scope:authorize:)` checks the live source and calls
its MainActor authorization closure immediately before C submission without
suspension. The app must also recheck grants before returning current page data.
`supportsReferenceClick` describes immutable ABI availability; it is not readiness
or permission. Both Swift and native retain bounded operation receipts through
shutdown/disposal so an old operation cannot be replayed through a new scope or
connection. Timeout is bounded to 1...2000 milliseconds.

ABI13 exposes `performInspectionFormAction(_:on:scope:authorize:)` and immutable
`supportsReferenceFormActions`. It shares the click wrapper's receipt ledger,
monotonic request IDs and physical pending slots. SHA-256 bindings include kind
and exact bytes; receipts never store text. The final synchronous authorization
callback is followed by cancellation and live source checks without suspension
before C submission. Results preserve `unchanged`, typed failures and possible
effects after cancellation; they never throw away uncertainty. Unchanged is a
successful fully validated no-op, not permission to overwrite an interleaved
edit. Input byte limits are enforced before copying or hashing unbounded values.


ABI14 exposes `scrollInspectionReference(_:on:scope:authorize:)` with the same operation receipts,
physical slots, final authorization and lifecycle rules. The axis and exact
finite CSS-pixel delta (absolute value at most 8192) bind the operation; negative
zero is canonicalized to zero before a fixed-width SHA-256 input. Native code
selects the nearest containing-block scroll area with user-scrollable positive
extent on that axis, clamps its current offset and requests instant movement.
There is no residual chaining, focus/activation, wheel input, or website
completion promise. A fully validated clamped no-op returns `unchanged` without
invoking the setter. The public receipt contains no page offsets. Capability
availability is separate from readiness and authorization. The existing native
click cancellation entry also cancels this shared action family.

`referenceSubmissionsAreSettled(on:)` is the trusted sign-in handoff's readiness
check. Every submitted reference action records its native page and the page's
close/navigation epoch at submission. Only a validated success reply releases
it; an early cancellation, timeout or failure keeps it uncertain. Uncertainty
is scoped to that page document: other pages are unaffected, an epoch change
(a primary main-frame navigation start) or page closure releases it, and runtime
teardown clears everything. An entry submitted without a known epoch blocks
every document of its page. Released entries no longer count toward the 16-entry
uncertainty admission bound.

`linkContextEvents()` copies bounded native menu bytes into ephemeral values. The wrapper retains exact original payload authority until dismissal, page close, observer replacement or shutdown; forged payloads with a valid token fail synchronous `linkContextIsCurrent`. No selection, history or MCP read is exposed.

ABI15 adds a user-triggered renderer link-context callback and synchronous current/dismiss functions. URL and own link-text pointers are bounded and borrowed only during that callback. A unique token binds source and primary documents; coordinates are proven root-page viewport DIP with a top-left origin. The app must revalidate the original page/profile/session and token synchronously at menu selection. The runtime requires the matching framework before launch.

ABI16 exposes explicit profile retirement through an opt-in run configuration with a stable persisted installation UUID and permanent Default owner. The default run remains unconfigured. Typed bounded snapshots distinguish durable retirement from quarantine, a required Mac restart, verification, and erased data. Paths and boot UUIDs remain native-private. Queue callbacks survive task cancellation after dispatch, because cancellation cannot undo a committed retirement; shutdown fails unresolved requests for reconciliation against persisted intent. Actual packaged startup and reboot acceptance remain separate gates.

The ABI16 document-capture adapter adds `capture(_:limits:fullDocument:)`, a separate borrowed native snapshot and copied `ChromiumDocumentCaptureGeometry`. Output layout-pixel scale remains independent of root viewport/device scale; unsupported scaling is rejected before bytes are copied. Mode-bound callback kinds, cancellation, page close and shutdown retain the existing continuation ownership. `supportsDocumentCapture` follows the running native predicate. The developer fixture run option and explicit `runDocumentCaptureFixture` method do not enable production capture. The wrapper requires the matching ABI16 framework; an ABI15 cache cannot satisfy this table.

The gesture fixture option is default off and requires mock Keychain plus
fresh native-owned storage. `runGestureFixture` refuses ordinary runtimes,
private/foreign/closed pages and non-loopback origins. It exposes no ordinary
input-injection capability. The coordinated ABI16 suffix follows retirement and
full-document capture and requires the matching ABI16 cache.

The staged `keyPress` form action uses a separate native capability getter and
kind4 on the existing shared mutation lane. Missing capability fails unavailable;
exact duplicate receipts still reconcile after capability loss. The bounded key
is hashed with its distinct action kind and never retained in receipts. Only an
explicit supported already focused field can be addressed. Event delivery can
have author side effects; native default edits are suppressed after focus or
selection redirection. No focus, activation, IME, modifier or system input is
synthesized. Final ABI assignment and matching native acceptance remain required.
The staged content-hosting opt-in adds native popup delegation. Chromium's popup
blocker remains authoritative; its source-view indicator offers the original
blocked request through Chrome's normal click-through delegate. Allowed child
WebContents are adopted exactly once with their existing opener and browser
context, under weak source/primary-document and epoch checks. A synchronous
rejection destroys only the unadopted child. Reentrant source destruction waits
for Chromium's popup caller to unwind; atomic authorized close returns busy
before consuming its grant during that offer. Menu labels omit credentials,
queries and fragments. The bounded wrapper callback copies its target URL and
never replaces adoption with a new navigation. This draft requires the next
coordinated ABI and matching native acceptance before production enablement.

ABI22 `ChromiumRuntime.setExtensionTabPlacements(_:)` places pages in Arx windows for the extensions tabs and windows APIs (`ChromiumExtensionTabPlacement`). `ChromiumPage.Navigation.userActionRequests` reports WebAuthn and FedCM prompts an unattended run refused for the current document; `ChromiumBrowserEngine` publishes them as `BrowserNavigation.cancelledSignInPrompts`. `configureUnattendedShutdown(deadline:expired:)` sets Chromium's shutdown deadline and reports a forced exit before it happens.

ABI21 `ChromiumPage.Navigation.authenticationCancellations` reports how many HTTP authentication challenges an unattended run cancelled for the current document. `ChromiumBrowserEngine` publishes it as `BrowserNavigation.authenticationCancelled`.

ABI34 `ChromiumRuntime.evaluateScript(_:source:maximumBytes:timeoutMilliseconds:)` runs an agent's script in a page's developer world and returns a `ChromiumScriptValue`; exceptions and syntax errors throw `ChromiumDeveloperFailure.exception` or `.syntax`. `setDeveloperLog(_:enabled:)` and `developerLog(_:kind:after:limit:)` keep and read a page's console and network log natively (`ChromiumDeveloperLog`). Private pages are refused. `ChromiumDevelopers` tracks the pending requests, each answered once by `developer_completed`.

ABI57 `ChromiumRuntime.evaluateTranslationScript(_:source:maximumBytes:timeoutMilliseconds:)` (DEV-996) runs one of the app's page translation scripts the same way, in the page's translation world, apart from the developer world; private pages are accepted. `supportsTranslationScripts` says whether the engine has it.

ABI58 (DEV-1009): `ChromiumPage.Navigation.unresponsive` (0 while the page answers, else its hang's number, read on each `page_changed`), `ChromiumRuntime.waitForPage(_:)` and `endRenderer(_:)`. DEV-1016: `ChromiumPage.Navigation.rendererEnd` (`RendererEnd`: number, status, exit code, whether the engine ended it).

ABI35 (DEV-708) `ChromiumRuntime.signInCredentials(_:)` lists the accounts saved in a page's own profile for exactly its origin (`ChromiumSignInCredentials`, bound to that document), and `signIn(_:document:frame:credential:timeoutMilliseconds:)` fills, submits and returns a `ChromiumSignInResult`: an outcome, a fixed reason, whether a value went in and whether a password field is still showing. `passwordSaveOffers()` and `answerPasswordSave(_:token:answer:)` carry the save prompt. Private pages are refused. `ChromiumPasswords` tracks the pending requests, each answered once by `sign_in_completed`.

ABI36 (DEV-721) `ChromiumRuntime.savedPasswordList(profile:)`, `savePassword(profile:listing:credential:url:username:passwordField:)`, `removeSavedPassword(profile:listing:credential:)`, `revealSavedPassword(profile:listing:credential:reason:mode:)` and `importPasswords(profile:file:)` manage one prepared ordinary profile's saved passwords; private and unprepared profiles throw `unavailable` before native code. Lists (`ChromiumSavedPasswordList`) hold sites, origins and usernames with IDs bound to a listing token, and a mutation returns a fresh list. `passwordField` and `ChromiumPasswordReveal.show` lend an `NSTextField` by pointer, so Swift never reads or sets the value. `ChromiumPasswordImport` reports imported, conflicting (kept) and skipped rows by site and username. `ChromiumSavedPasswords` tracks the pending requests, each answered once by `saved_passwords_completed`.

ABI52 (DEV-875, DEV-893) `ChromiumRuntime.autofillEvents()` streams `ChromiumAutofillEvent.shown` (page, session, field rectangle in the page view from its top left, the arrow keys' selection, items with an index, kind, title and optional subtitle) and `.hidden` (with the Settings list a Manage item asks for). `acceptAutofillSuggestion(_:session:index:)`, `selectAutofillSuggestion` and `dismissAutofillSuggestions` answer them; `setAutofillAuthentication(_:passwordReason:cardReason:)` is app-wide and may be set before the runtime runs. Malformed or empty replies are dropped (`ChromiumAutofillTests`).

ABI52 (DEV-893) `ChromiumRuntime.autofillListing(profile:)`, `saveAutofillAddress(profile:_:)`, `saveAutofillCard(profile:_:numberField:)` and `removeAutofillData(profile:id:)` manage an ordinary profile's addresses and cards and reply with its listing; a card number goes only through the lent field. `setAutofillProducts(addresses:cards:)` is app-wide (`ChromiumAutofillDataTests`).

ABI37 (DEV-713) `ChromiumRuntime.focusedLink(on:)` returns the page's keyboard-focused http(s) link as a `ChromiumFocusedLink` (the URL and the document revision native read it in), from any frame. It returns nil when there is none, for private or hidden pages, and when the document revision changed before the answer arrived. `ChromiumFocusedLinks` keeps one continuation per request; native always replies within two seconds and stopping the runtime resolves the rest with nil. `supportsFocusedLink` reports the capability.

DEV-1084 `ChromiumRuntime.formEdits(on:)` (`ChromiumFormEdits.swift`) asks the engine whether the page holds typed, unsent form input in any frame: `.clean`, `.typed` or `.unknown`, or nil when the engine has no `ArxEngineCheckPageFormEdits`, isn't running, or the page is closed. Each request retains a box passed as the reply's context, so the runtime keeps no table of pending checks; a five-second fallback answers `.unknown` should the engine stop before replying.

ABI38 (DEV-716) `ChromiumRuntime.siteSettingsList(profile:)`, `setSitePermission(profile:origin:permission:setting:)` and `setSiteZoom(profile:host:factor:)` read and change an ordinary prepared profile's permission defaults and site exceptions (camera, microphone, location, notifications, pop-ups, clipboard) and its default and per-host zoom, each answering with a fresh `ChromiumSiteSettings`. A nil origin or host is the profile's default; a nil setting or factor removes the site's own. Private and unknown profiles throw `unavailable`; a setting policy, an extension or supervision decides throws `managed`. `siteSettingsChanges()` yields a listed profile (nil for the default) after any change, coalesced natively. `ChromiumSiteSettingsRequests` keeps the pending requests; native replies to each once and stop fails the rest.

ABI39 (DEV-647) `ChromiumRuntime.countBrowsingData(profile:kinds:since:)`, `clearBrowsingData(profile:kinds:since:)`, `downloadSettings(profile:)` and `setDownloadSettings(profile:directory:ask:)` (`ChromiumProfileData.swift`) count and clear `ChromiumBrowsingDataKind`s of an ordinary prepared profile and read and set its downloads folder. Requests are refused before native for no kinds, a negative time or a relative folder.

ABI40 (DEV-633) `ChromiumRuntime.siteDataScope(profile:url:)` and `clearSiteData(profile:url:kinds:)` name the site an http(s) page's data belongs to and clear its cookies (with site storage) and cache, for the site menu. `supportsSiteData` needs both table entries, so an ABI39 engine keeps profile data without them. Other kinds, other schemes and addresses over 8 KB are refused before native.

ABI41 (DEV-726) `ChromiumRuntime.pageZoom(_:)` reads a page's zoom factor (ordinary or private) and `setPageZoom(_:_:)` sets it for the page's host as Chrome's Zoom In does, or returns it to the default with 0, answering with the factor now in effect. Both are synchronous and return nil for a stopped runtime or a page it doesn't own.

ABI42 (DEV-733) `ChromiumRuntime.developerToolsLayout(for:)` returns an open DevTools' `ChromiumDeveloperToolsLayout`: its dock (pending, right, left, bottom, undocked), the docked frontend view and the page's bounds inside it; `pageFrame(in:isFlipped:)` places the page as Chrome does. `onDeveloperToolsLayout` reports each change. `showDeveloperToolsPanel(_:for:)` and `startDeveloperToolsInspection(for:)` open DevTools at a panel or in Inspect Element's picker.

ABI43 (DEV-727) `ChromiumRuntime.onCrossSiteLink` receives a plain click on an http(s) link to another site in an ordinary page's current document, after native has deferred the navigation. True takes it: native cancels the navigation and the page keeps its state; false lets it go on. Private pages never ask.

ABI50 (DEV-857) `ChromiumRuntime.onExternalLink` receives a page's link for another app as a `ChromiumExternalLink` (the escaped link, profile key, source origin, gesture, redirect and private flags, and the document revision), for the page's current document only. True takes it: Chrome shows no dialog and launches nothing. False leaves it to Chrome. `isExternalLinkCurrent(_:token:)` rechecks the taken link's source (the same document, and Chrome's guard for the frame that asked) before the app acts.

ABI48 (DEV-828, DEV-819) `ChromiumRuntime.runExtensionAction(_:on:at:)` runs an extension's toolbar action for an ordinary page at an AppKit screen point and returns `.popup` or `.clicked`, or throws `ChromiumExtensionActionFailure` (`unavailable`, `invalid`, `refused`); malformed IDs and non-finite points never reach native. `documentType(of:)` reads the page's committed document as `.web` or `.pdf`. `supportsExtensionActions` and `supportsDocumentTypes` need their table entries (`ChromiumPageActions`). `extensionActionIcon(_:on:scale:)` (DEV-824 follow-up, `ChromiumOptionalExports`) reads the PNG of the icon an extension set for the page, at scale 1 or 2, and is nil without the export.

ABI45 (DEV-795) `ChromiumRuntime.configurePageMenu(titles:)` turns on the native page menu with the host's titles; `onPageMenuChoice` receives the page and the `ChromiumPageMenuItem` chosen (Inspect Element stays native). `savePage(_:to:kind:)` saves the page's http(s) document as HTML only, complete or MHTML through Chromium's SavePackage, which runs as a download. `navigate(to:)` also accepts `view-source:` of an http(s) address and `file:` addresses.

ABI46 (DEV-830) `ChromiumRuntime.importPasswordRecords(profile:records:)`, `importCookies(profile:cookies:)`, `checkCookies(profile:keys:)` and `undoCredentialImport(profile:passwords:cookies:)` move another Chromium browser's decrypted passwords and cookies into an ordinary, prepared profile (`supportsCredentialImport`; private profiles throw `.unavailable`). `ChromiumCredentialImport` owns the pending requests; each call lends native one allocation of NUL-terminated strings (`Arena`) that is zeroed with `memset_s` before it's freed. Replies decode into keys and counts only (`ChromiumPasswordKey` with the store's creation stamp, `ChromiumCookieKey` with all seven identity fields); `ChromiumImportedPassword` and `ChromiumImportedCookie` redact their descriptions. Native has no cancel: a cancelled task stops waiting and the late reply is dropped. `make password-smoke` covers it with `IMPORT_RECORDS`, `IMPORT_COOKIES` and `IMPORT_UNDO` (`PasswordSmokeCredentialImport.swift`).

ABI48 (DEV-814) `ChromiumRuntime.configureContextMenus(titles:)` turns on the native menus for text fields, selections, images, video and audio; `onContextMenuItems` answers which app items (`ChromiumContextMenuItem.isCarriedOutByApp`) the page's host can carry out as a menu opens, and `onContextMenuChoice` receives a `ChromiumContextMenuChoice` with the item, its http(s) address or selected text, and where the menu opened. The engine carries out every other item itself. `ChromiumPageMenuItem.share` (DEV-818) adds Share… to the page menu.

Additive exports outside the ABI table, each looked up with `dlsym` in `ChromiumFramework` so older engines still load without the feature: `processes()` and `endProcess(_:)` (DEV-898, `ArxEngineCopyProcesses`, `ArxEngineEndProcess`), `downloadControl`, `setDownloadPaused` and `removeDownload` (DEV-892, `ArxEngineDownloadControl`, `ArxEngineSetDownloadPaused`, `ArxEngineRemoveDownload`), and `setNetworkCapture` and `readNetworkCapture` (DEV-924, `ArxEngineSetNetworkCapture`, `ArxEngineReadNetworkCapture`).

`ChromiumOptionalExports.swift` looks up exports newer than the ABI table once after loading the framework: `ArxEngineSetContentBlocking` (DEV-884, `setContentBlocking`) and `ArxEngineAppendLinkExtensionItems` (DEV-890, `appendLinkExtensionItems`). Extension rows carry `allowedInPrivate`/`canAllowInPrivate` and take `allowInPrivate`/`disallowInPrivate` (DEV-889); site settings know the `ads` permission (DEV-884).

ABI55 (DEV-885) web notifications: `onPageActivationRequest` hears a page's own request to come forward during a click on its site's notification; `onNotificationWindow` adopts the page a service worker's `clients.openWindow()` opened (`receiveNotificationWindow` admits only fresh native IDs, http(s) or about:blank targets and prepared ordinary profiles; refusal closes only the wrapper); `onNotificationClick` reports a finished click as `ChromiumNotificationClick` (profile key, origin, persistent, handled, page gone), read only for http(s) origins without a path.

ABI60 (DEV-1111, `ChromiumLinkHover.swift`): `onLinkHover` hears the link under the pointer in a page's current document as a `ChromiumHoveredLink` (its URL and whether it goes to another site) and, since DEV-1118, its `target`: the main frame, a frame inside the page, a new context (`_blank`) or unknown; `setLinkHoverReports(_:)` turns the reports on, off by default, or nil once it's gone; a report for a document the page has left is dropped. The runtime keeps the last request and applies it once the engine is ready (`didBecomeReady`), since the app's window asks before the engine runs: dropping that request left the link status off in every launch.

DEV-877 (`ChromiumProtectedMedia.swift`): `observeProtectedMedia` hears pages that ask for protected media key systems (`ArxEngineSetProtectedMediaHandler`), and `siteCookies(for:page:profile:)` reads a site's unpartitioned cookies as `ChromiumSiteCookie` values (`ArxEngineCopySiteCookies`). Both are optional exports; older engines report nothing and read no cookies. DEV-1211: with `ArxEngineSetProtectedMediaReasonHandler`, each report carries a `ChromiumProtectedMediaReason` (`.playbackFailed` or `.keysWithoutMedia`); an engine without it reports `.playbackFailed`, as every report was before.

DEV-915 (`ChromiumBatterySaver.swift`): `setBatterySaverMode`, `batterySaverIsActive` and `observeBatterySaver` set Chrome's Battery Saver pref and hear it turn on and off (`ArxEngineSetBatterySaverMode`, `ArxEngineBatterySaverIsActive`, `ArxEngineObserveBatterySaver`). Optional exports; older engines do nothing.

DEV-1020, DEV-1562 (`ChromiumDarkPages.swift`): `supportsDarkPages`, `setDefaultDarkPages(enabled:)` for pages created later, and `setDarkPages(_:enabled:offSites:)` for one page (`ArxEngineSetPageDarkPages`). `supportsPageTones`, `setDefaultPageTone(_:)` and `setPageTones(_:tone:sites:)` (`ArxEngineSetPageTones`) give a page a `ChromiumPageTone` (original, darken, lighten, keepDark, keepLight) and its sites their own, first match first. Optional exports; older engines do nothing, and an engine without the second has no Light looks.

DEV-905 (`ChromiumDeviceChoosers.swift`): `observeDeviceChoosers`, `deviceChooser(on:)`, `answerDeviceChooser`, `rescanDeviceChooser`, `deviceGrants(profile:)` and `revokeDeviceGrant` over the device chooser exports. Optional; without them Chrome cancels every request, as before.

DEV-1442, DEV-1488 (`ChromiumPasskeySheets.swift`): `observePasskeySheets`, `passkeySheet(on:)`, `actOnPasskeySheet` and `setPasskeySource` over the passkey sheet exports. Optional; without them Chrome's own dialog shows, as before.

DEV-1492 (`ChromiumSignInRoutes.swift`): `setSignInRoute(profileKey:passkeys:suggestions:)` and `supportsSignInRoutes`, each profile's passkey source and autofill sign-in rows. Optional; without it only the app-wide passkey source reaches the engine.

ABI63 (#8, `ChromiumHttpAuthPrompts.swift`): `observeHttpAuthPrompts`, `httpAuthPrompt(on:)` and `answerHttpAuthPrompt` over the HTTP sign-in exports: each page's current Basic, Digest or proxy sign-in, answered with credentials or a cancel. Optional; without them, or with no observer, Chromium's own dialog shows, as before.

Casting (DEV-927): `ChromiumCast.swift` looks up the Cast picker's exports (all or none) into `ChromiumOptionalExports.cast`. `observeCastPickers(menuTitle:_:)` hands each page's picker to the app as `ChromiumCastPicker` (nil when it closes; an unreadable one is closed), and `showCastPicker`, `chooseCastDevice(_:mode:on:)`, `stopCasting(route:on:)` and `closeCastPicker(on:)` answer it. `supportsCasting` is false on older engines, which cast nothing.

Hide Element (DEV-1019): `ChromiumElementHiding.swift` looks up `ArxEngineStartElementPicker`, `ArxEngineCopyHiddenElements` and `ArxEngineShowHiddenElement` (all or none) into `ChromiumOptionalExports.elementHiding`. `ChromiumRuntime` gains `supportsElementHiding`, `startElementPicker(on:)` (uBlock Origin's picker, which only the extensions smoke still opens), `hiddenElements(on:)` (`ChromiumHiddenElements`, `{hostname: [filter]}` from My filters, keeping only lists of non-empty single-line strings) and `showHiddenElement(_:on:)`. Arx no longer saves to My filters: `ChromiumBrowserEngine` reads these lines once per profile to move them into Arx's own store, and takes each out of My filters. An engine without them lists nothing.

Arx's own element picker (DEV-1201) lives in the engine-neutral `ElementPicker` target, which WebKit pages run too. `ChromiumElementPicker.swift` adapts a Chromium page to it (`ChromiumElementPickerPage`: the page's view, its address, and `evaluateTranslationScript` in the page's translation world, so the page's scripts can't see or drive the picker and its content security policy doesn't apply). `supportsElementPicker` needs translation scripts; `canPickElements(on:)` an ordinary http(s), non-private page. `pickElement(on:style:save:)` and `hideElements(on:style:cursor:save:events:)` run `ElementPicker`'s sessions, handing each pick's `site##selector` line to `save`, and `sendHidingCommand(_:on:)` hands Hide Element's mode the app's commands. `ChromiumPage.focusContent()` prefers the picker's view while one is open (`ElementPicker.inputView(over:)`).

The hidden elements' sheet (DEV-1019): `ChromiumHiddenElementStyles.swift` looks up `ArxEngineSetPageDocumentStartScript` into `ChromiumOptionalExports.documentStartScript`. `setHiddenElements(_:on:)` gives a page the profile's lines by site as `HiddenElementStyles.documentStartScript`, which the engine runs in each frame's translation world as its document commits (none stops it), and `supportsDocumentStartScripts` says whether the engine has it. `applyHiddenElements(_:on:)` applies the sheet to the document a page shows now and its same-origin frames (`HiddenElementStyles.updateScript`, asked again while another translation script holds the page): a change to the profile's lines, or, on an engine built before the export, each committed document.

Boosts (DEV-1555): `ChromiumBoostStyles.swift`'s `applyBoosts(_:on:)` puts a profile's Boost sheet into the page's open document, as `applyHiddenElements` does; the document-start script carries it into later documents.

`setDocumentStartScripts(_:on:)` sets a page's whole document-start script from several of the app's, each in a `try` block of its own so one that throws leaves the others running. Transparent pages (DEV-1505): `ChromiumTransparentBackground.swift` looks up `ArxEngineSetPageTransparentBackground` into `ChromiumOptionalExports.transparentBackground` and `ArxEngineTranslucentBackgroundsEnabled` into `translucentBackgroundsEnabled`; `supportsTransparentBackgrounds` says whether the engine can clear a page's base color, `hasTranslucentBackgrounds` whether it scales background colors (Blink's `kArxTranslucentBackgrounds`, on for `ARX_TRANSPARENT_PAGES`), and `setTransparentBackground(_:on:)` sets a page's.
Hide Element's mode (DEV-1298): `Style.keepsOpen` keeps the picker open after a pick, which the script tells in the next look's `picks` (selector, label and kind, one of `ElementPicker.kinds`) while the element fades away and the outline moves on to what's under the pointer. `ChromiumRuntime.hideElements(on:style:cursor:save:events:)` runs it: it saves each pick through `save` as it's told (`hidden` or `refused`), reports `opened`, the outline's box in the view's points whenever it changes (`target`), and the keys the app answers (`ElementPicker.Key`: Esc, Return, ⌘Z or Edit › Undo, and ↑, ↓ and Delete while the toast's list is open; Space hides what's outlined, and ↑ and ↓ widen and narrow while it's closed). `sendHidingCommand(_:on:)` hands it `unhide` (the session's element shows again with its own inline display; `shown` says whether it does, and the selector's rule leaves the page's hidden-elements sheet with it, so it's false only where something else hides the element), `describe` (each line's element named as the label names it, found even while hidden), `listOpen` and `close`. The view over the page shows the `cursor` it's given, answers ⌘Z in `performKeyEquivalent` and `undo:`, and goes by `ElementPicker.inputIdentifier`, which the app's Edit › Undo leaves ⌘Z to.

Errors (DEV-969): a read or best-effort action on a page that may have closed goes through `performIfOpen`, which answers nil for a stopped runtime or a closed page and reports anything else with IssueReporting. JSON exchanged with the native bridge goes through `ChromiumReply`: a reply that does not decode, or a request that does not encode, breaks the bridge's contract and is reported before the caller returns its own failure. Every remaining `try?` says why the error does not matter there.

ABI59 (DEV-1065): `ChromiumPage.Navigation.document`, the page's main-frame documents so far (0 before the first).

DEV-1144: `ChromiumPageMedia.swift` looks up the page media bridge's exports, `ArxEngineSetPageMediaBridge` and `ArxEngineSendPageMedia`, beside the ABI table. `supportsPageMedia` is false on engines built before them. `setPageMediaBridge(origins:script:handler:)` runs an app-supplied script in the main world of those exact https origins' top-level documents from their next navigation, and hands each message to the handler with the page and the engine's number for the sending document. `sendPageMedia(_:to:on:)` answers that document only. DEV-1151: `setPageMediaKeepsRunning(_:document:on:)` (`ArxEngineSetPageMediaKeepsRunning`, looked up on its own, since engines built between the two lack it) keeps the page out of Chromium's freezing while that document's media plays outside Chromium. The engine side is in the Native README's "Page media bridge".

DEV-1188: `permitsClosing` asks a page its beforeunload question once at a time. Chromium refuses another close request while the page answers, so a caller that asks meanwhile (Open in WebKit and the page router following the site it had just listed, for one) waits for the same answer instead of hearing a refusal. A page that closes, or a runtime that stops, answers the waiting callers false.

DEV-1316 (`ChromiumExtensionPopupWindows.swift`): `setExtensionPopupWindows(_:)` gives the engine the app's window for an extension's action popup through `ArxEngineSetExtensionPopupPresenter`, an optional export: `makeWindow` returns a window holding the popup's view at the page's size, not yet shown, given the extension's name and the icon its toolbar button shows (the engine's PNG, else its icon file read within 512 KiB, `extensionPopupIcon`), `resizeWindow` resizes it keeping its top-left corner, and `closing` (`ChromiumExtensionPopupClosing`: `.unlessMoved`, `.onFocusLoss`, `.staysOpen`) says how it answers losing focus. The engine places, shows, focuses and closes it. Nil goes back to the engine's own window. `supportsExtensionPopupWindows` is false on engines built before it, which keep their popover. Before handing the window over, `focusPage` makes the popup's page view its first responder: a window shown with none has AppKit pick a key view as Tab would, which the engine answers by focusing the page's first control, so a field the page focused itself before the window showed lost the keyboard.

DEV-1371 (`ChromiumPagelessExtensionPopups.swift`): `openExtensionPopupWithoutPage(_:in:placement:)` opens an extension's action popup with no page in an ordinary profile, `.anchored(point)` (AppKit screen coordinates) or `.centered`, through `ArxEngineOpenExtensionPopup`; it throws `ChromiumExtensionActionFailure` (`.refused` for an extension with no popup, `.unavailable` for a private or unloaded profile). `extensionPopupsWithoutPage(in:)` reads `ArxEngineCopyExtensionPopups`' list of the extensions that would open (`ChromiumPagelessExtensionPopup`: ID and name; malformed lines are skipped, a list over 1 MiB isn't read). Both are optional exports, loaded together (`ChromiumPagelessPopupFunctions`); `supportsPagelessExtensionPopups` is false on engines built before them, which list nothing.
