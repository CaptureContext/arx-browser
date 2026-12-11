# Widevine in Helium 0.23 and what Arx can use

12 December 2026, DEV-1519 (protected video: Widevine, WebKit or ask each time), alongside DEV-1486 (engine bump to Helium 0.23.1.1, Chromium 159.0.8154.58).

## Question

Can Arx play protected video with Widevine in its Chromium pages, "just as Helium does", and could that reach Netflix-class services? What does Helium 0.23 do, what do Arx's flags and overlays change about it, and what would it take?

Read: helium-macos `0.23.1.1` (`flags.macos.gn`, `sign_and_package_app.sh`) and its `helium-chromium` submodule at `42bc6558` (`flags.gn`, `patches/helium/core/drm-consent.patch`, `core/widevine-vmp.patch`, `macos/widevine-helper-entitlements.patch`, `ui/drm-permission-prompt.patch`, `settings/drm-settings.patch`, `ui/drm-page-info.patch`, and `chromium/chrome/browser/{component_updater/helium_widevine_install.cc,media/helium_widevine*.cc}`). Castlabs' EVS and VMP wiki pages (github.com/castlabs/electron-releases/wiki/EVS, /wiki/VMP) and the `castlabs-evs` package on PyPI. Arx: `Scripts/engine/widevine_answer_overlay.py`, `protected_media_overlay.py`, `component_updates_overlay.py`, `Packages/engine/Native/component_updates.h`, `Scripts/release.py`, `Scripts/engine/bundle.py`.

## Findings

### Helium 0.23 ships Widevine, off until the person agrees

- **Build flags.** `flags.gn`: `enable_widevine=true`, `proprietary_codecs=true`, `ffmpeg_branding="Chrome"`. `flags.macos.gn`: `enable_cdm_host_verification=true`. Library CDMs are Chromium's default on the Mac, so `ENABLE_WIDEVINE_CDM_COMPONENT` is on. Nothing is bundled: the CDM is Google's component (`oimompecagnajdejgnnjijobebaeigek`), downloaded by the component updater.
- **Consent first** (`drm-consent.patch`, `helium_widevine_install.cc`). A local-state pref `helium.widevine_consent` (default false). `RegisterWidevineCdmComponent` refuses to register without it and deletes any Widevine directory it finds, so nothing is downloaded, loaded or sideloaded until consent. Granting it registers the component and runs an on-demand foreground update; removing it unregisters, cancels and deletes the files (a relaunch is needed if a CDM was already loaded).
- **Per site.** A new content setting, `ContentSettingsType::HELIUM_DRM` (`"helium-drm"`), default Ask, values Allow, Block and Ask, secure origins only, per profile. `helium::IsWidevineAllowed(frame)` = consent and Allow for the frame's origin, in an active, primary, non-fenced, trustworthy frame chain with the `encrypted-media` permissions policy, and protected content on.
- **Where it's enforced** (all in content):
  - `KeySystemSupportImpl::OnKeySystemCapabilitiesUpdated` drops Widevine from a document's capabilities unless it's allowed.
  - `MediaInterfaceProxy::CreateCdm` refuses Widevine (`kCdmNotSupported`) unless it's allowed, and refuses every key system when protected content is off. This runs **before** `CreateLibraryCdm`.
  - The renderer's `KeySystemsImpl::UpdateIfNeeded` calls a new `KeySystemSupport.RequestWidevineAccess()` whenever a page asks for Widevine; the browser's `ChromeContentBrowserClient::RequestWidevineAccess` shows Helium's permission bubble (`helium_widevine_permission.cc`, a `PermissionRequest` through `PermissionRequestManager`) that installs the CDM and allows the site.
- **Protected content toggle.** `kEnableEncryptedMedia` moves from the profile to local state (`helium.protected_content_enabled`, default on). A profile that had turned protected content off turns the browser-wide one off once.
- **Clear Key.** Turning protected content off now turns off Clear Key too.
- **VMP signing.** `sign_and_package_app.sh` runs `python3 -m castlabs_evs.vmp -n sign "<framework>/Helium Framework" "<framework>/Resources/Helium Framework.sig"` when `EVS_PASSWD` is set, before Apple code signing. `widevine-vmp.patch` keeps the CDM host file paths (the framework's `.sig`) under `ENABLE_CDM_HOST_VERIFICATION` instead of Chrome branding, and turns off Chromium's own host-verification signing step.
- **Library validation.** Google signs the CDM, so the helpers that load it can't use library validation. `widevine-helper-entitlements.patch` signs `Helium Helper` and `Helium Helper (Aperitif)` with `com.apple.security.cs.disable-library-validation` and a library constraint (the team's libraries and the CDM) in place of the `library` option.

### What Arx does today

- **No Widevine at all, on purpose (DEV-874, DEV-1144).** `component_updates_overlay.py` replaces Helium's component allowlist (which allows Widevine) with Arx's own (`component_updates.h`: CRLSet, PKI Metadata, SSL Error Assistant). The renderer never lists a real Widevine CDM (`widevine_answer_overlay.py`), and `CreateLibraryCdm` refuses Widevine before looking for a factory.
- **The Widevine answer (DEV-1144).** With `kArxWidevineAnswer` on, the renderer lists Chrome's Mac Widevine entry without a CDM, so bot checks see Widevine (Apple's store); creating keys fails and is reported to the app (`ReportProtectedMediaFailure`).
- **WebKit pages (DEV-877, DEV-1188, DEV-1211).** Listed streaming sites open in WebKit pages, where FairPlay plays them; a streaming page whose protected media fails in Chromium offers WebKit with a prompt; Spotify plays FairPlay in the Chromium tab through Arx's FairPlay helper.
- **Release signing.** `Scripts/release.py` signs `Arx Helper` and `Arx Helper (Aperitif)` with `restrict,library,runtime,kill`, so **a signed Arx can't load Google's CDM** even if it were downloaded.

### What the bump changes by itself

Two things would change today's behaviour if nothing were done:

1. **Helium's permission bubble.** Every page that asks for Widevine (bot checks included) would call `RequestWidevineAccess`, and Helium's bubble would go to Arx's `PermissionRequestManager` prompt factory. Arx has to make that call a no-op.
2. **The WebKit fallback.** Helium's new refusal in `CreateCdm` returns before `CreateLibraryCdm`, where Arx reports the failure. Without moving the report there, a streaming page that took the Widevine answer would fail silently and never offer WebKit.

The protected-media overlays' anchors still match at 0.23.1.1 (`make engine-anchor-check`); these are semantic fixes, made in `widevine_answer_overlay.py`.

### Netflix-class services: not reachable for Arx now

- Castlabs' VMP page: without VMP, the CDM reports `PLATFORM_UNVERIFIED`, and "on macOS/Windows this means production streaming services will typically not work".
- EVS is free with signup, but its signing covers "application packages derived from official releases of Electron for Content Security". Custom Chromium builds need **Widevine 3PL commercial certification** through castlabs (an audit, then 3PL access; contact 3pl@castlabs.com). A Google licence agreement is no longer needed with EVS. Helium signs with EVS, so it has that access; Helium's signature covers Helium's framework binary and can't be reused for Arx's.
- Without VMP, the CDM still loads and plays software-secure (L3) content for services that don't require a verified platform. Which services those are isn't documented; it needs trying.

## Recommendation

- Keep WebKit the default (DEV-1519 scope).
- In the engine, make the two bump fixes, and the minimal hooks that let Widevine work once the rest is in place: allow the Widevine component (it still registers only after consent), let the renderer use a real Widevine CDM where Helium's filter allows it (the answer stays for every other page), and three optional exports for the app: grant or withdraw consent (install or remove the CDM), set a profile's default for `HELIUM_DRM`, and set or clear one origin.
- In the app, put the Widevine choice behind a feature flag that's off by default (`ARX_WIDEVINE`), since a signed Arx can't load the CDM yet.

## What would unlock Widevine

1. **Loading the CDM in a signed Arx** (Max's decision: it weakens a hardening option). Sign `Arx Helper` and `Arx Helper (Aperitif)` with `com.apple.security.cs.disable-library-validation` and without the `library` option, ideally with a library constraint as Helium does. Without it, the choice can only work in unsigned or ad-hoc builds.
2. **Netflix-class services.** Apply to castlabs for Widevine 3PL access for Arx, then VMP-sign `Arx Framework.framework/Arx Framework` into `Resources/Arx Framework.sig` with `castlabs_evs.vmp sign` before Apple signing, in `make dmg` and `make install`. Read castlabs' terms before applying.
3. **Privacy page.** Say in the manual that choosing Widevine downloads Google's CDM from Google's component updater.

## Open questions

- Which services play with an unverified (L3, no VMP) CDM on macOS today. Needs a signed-without-library-validation build and the screen.
- Whether Arx wants Helium's per-site permission UI anywhere besides its own Settings (no: Arx's prompt replaces it).
