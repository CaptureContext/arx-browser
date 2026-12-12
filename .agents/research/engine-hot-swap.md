# What does "hot-swapping browser engines" mean in Bark, and how does it map onto Arx?

Researched 12 Dec 2026 for an exploratory prototype after 0.6.0 (branch `exp/engine-hot-swap`, flag `ARX_ENGINE_HOT_SWAP`, on by default since Max asked for it, 12 Dec; Max confirmed the scope is a per-tab WebKit ↔ Chromium switch in either direction, not reloading a rebuilt engine).

## Answer

In Bark it means **switching a live tab between rendering engines**: one tab in Chrome, another in Safari, with a one-click switch. It doesn't mean reloading a rebuilt engine in a running app. Bark's public code doesn't do the per-tab swap yet. It has the groundwork: a host contract that lets a second engine plug in, chosen at startup.

Arx already does the hard part for protected video (DEV-877, DEV-1000, DEV-1293, DEV-1361): `PageEngineRouter` moves a live tab between Chromium and WebKit, asks before-unload, copies the site's cookies and keeps one Back/Forward history across both engines. What Arx lacks is a **per-tab** choice. Today the choice is per site (Settings › Advanced › WebKit's list), and the router re-routes every navigation by that list. The prototype adds per-tab pins and scroll carry-over in Swift, with no engine Native change.

Swapping a rebuilt Chromium without restarting would need Chromium out of process (a remote-layer host), weeks of work for a developer-loop gain. It isn't recommended before v1.

## Findings

### The post

- The author calls it experimental and early. The post's own words: "One tab can be chrome, another safari and switch engines instantly via one click." Posted 12 Dec 2026 with an 18-second demo video. ([post](https://x.com/makisuo/status/2131763000776491358); x.com answered HTTP 402 to an automated fetch, so it was read through the [fxtwitter API mirror](https://api.fxtwitter.com/makisuo/status/2131763000776491358). The video wasn't viewed.)

### Bark's repository (MIT, `main` at `3ce65a4`, 12 Dec 2026)

- Bark is an Electron browser in Arc's spirit. Its UI is an Effect UI page in a full-window view. ([README](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/README.md))
- "Swapping browser engines" in its docs is about hosts. Electron is the production host, and an in-memory host runs the same browser logic in tests. A new host supplies four services: `Engine`, `UiHost`, `WindowHost` and `Desktop`. ([docs/engines.md](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/docs/engines.md))
- `apps/shell` "selects a host at startup". The host is fixed for the process. ([README › Layout](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/README.md#layout))
- The contract: plain methods for snapshots and immediate actions, `Effect`s for work that can fail, `Stream`s for page, window and download events, and handlers for questions the engine asks. `Page.restore(history)` and `PageHistory.entries[].state` (an opaque per-entry scroll/form state, "not saved to disk") are how a page's history moves between views. ([packages/engine/src/Engine.ts](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/packages/engine/src/Engine.ts))
- The "portable" host talks to a native peer over a command/event transport. View ids are allocated at once, the peer answers `Ready` or `Failed`, and commands are buffered until it does. This is the shape a WKWebView peer would take. ([transport.ts](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/apps/shell/src/engine/portable/transport.ts), [platform.ts](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/apps/shell/src/engine/portable/platform.ts))
- The engine boundary landed on 4 Dec 2026 ("Reach the web engine through Engine and Desktop services", `0ac5c56`). The host split and the portable adapter landed on 12 Dec 2026 (`eecc4e5`, merged as #31). No branch on GitHub contains a WebKit or Safari host. (`git ls-remote` and a grep of every branch, 12 Dec 2026.)
- Licence: MIT ([LICENSE](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/LICENSE)), compatible with GPL-3.0. **No Bark code was reused.** It's TypeScript/Electron, and Arx's router already covers what the contract does. Only the idea of a per-tab engine choice carried over.

### Arx today (main at `1f3ac661`)

- `PageEngine` (`chromium`, `webKit`) is per tab (`BrowserNavigation.engine`). `PageEngineRouter` sits behind the one `BrowserEngineClient` and sends each tab to one engine. (`Packages/core/Sources/BrowserCore/WebKitPages.swift`, `Packages/services/Sources/WebKitBrowserEngine/PageEngineRouter.swift`)
- `PageEngineClient.move(tab, engine, url)` asks the page's before-unload and copies the site's cookies Chromium → WebKit within `cookieTimeLimit`. It closes the old page and opens the new one, with the history joined by `SharedHistory.Timeline` (DEV-1293).
- Routing is by the list. A typed listed address moves a Chromium tab to WebKit, and a typed unlisted address moves a WebKit tab back (`command(_:_:)`). A Chromium page reaching a listed site follows it (`followListedSite`).
- Entry points: the site menu's Open in WebKit switch (`SiteMenuFeature.setWebKit`) and the agents' `setPageEngine` (DEV-1373) both edit the list and move the tab. The fallback prompt (DEV-1188) moves a tab after its protected media fails.
- Arx's own fixed scripts run in Chromium's developer world and WebKit's Arx world through `evaluateReaderScript` (DEV-1369). That's an engine-neutral path for reading and setting scroll; private pages run none.
- Cookies back to Chromium: `BrowserEngineClient.importCookies` (ABI46, DEV-830) sets cookies in an ordinary profile's Chromium store. A two-way sync needs no engine Native change.
- WebKit pages use the profile's own `WKWebsiteDataStore`, and private windows use `nonPersistent()` stores (`WebKitPages.swift`), so a swap never crosses profiles.

### Swapping a rebuilt engine at run time

- Arx's Chromium runs in process: `ChromiumEngine.framework` with a versioned C ABI (`Packages/engine/README.md`). Chromium's browser-process state (`ContentMain`, the V8 platform, `BrowserContext`s) lives for the process, and a second copy of the framework would collide on Objective-C classes and singletons. That's an inference from Chromium's process model, not something tested here.
- The only workable shape is the engine in a helper process that hosts views remotely, with IPC for every client call. That re-architects the ABI and puts input, IME, focus, drag and drop and accessibility at risk.

## Unknowns

- What Bark's unpublished per-tab swap carries across (scroll? cookies?) and how it draws the switch. The video wasn't viewed.
- Whether `window.scrollTo` with `behavior: 'instant'` lands at the same place on pages with lazy content or virtual lists. That needs on-screen checks.
- How often a page that swaps loses state the user cares about (typed input, media position).

## Sources

- [Makisuo on X, 12 Dec 2026](https://x.com/makisuo/status/2131763000776491358) (via [api.fxtwitter.com](https://api.fxtwitter.com/makisuo/status/2131763000776491358))
- [Makisuo/bark at 3ce65a4](https://github.com/Makisuo/bark/tree/3ce65a46ba96132c324c1c6deb4fab07bab4887c)
- [Bark: Swapping browser engines](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/docs/engines.md)
- [Bark: Engine contracts](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/packages/engine/src/Engine.ts)
- [Bark: portable transport](https://github.com/Makisuo/bark/blob/3ce65a46ba96132c324c1c6deb4fab07bab4887c/apps/shell/src/engine/portable/transport.ts)
- Arx: `Packages/services/Sources/WebKitBrowserEngine/PageEngineRouter.swift`, `Packages/services/Sources/BrowserEngineClient/PageEngineClient.swift`, `Packages/features/Sources/MainFeature/SiteMenuFeature.swift`, `Packages/engine/README.md`
