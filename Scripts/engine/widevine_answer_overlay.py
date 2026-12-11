"""Answer Widevine as Chrome on the Mac does, without any Widevine at all (DEV-1144).

Arx uses no Widevine: no CDM, no component, no download, never registered or loaded
(`component_updates.h` leaves it out). All protected playback in Arx is FairPlay, through
Arx's FairPlay helper or a WebKit page. Pages that see no Widevine at all may treat the
browser as a bot: Apple's online store answers its checkout steps with HTTP 541. So with
`kArxWidevineAnswer` on (the default), the renderer's key system list gets Chrome's Mac
Widevine entry: software-secure VP8, VP9, AV1 and H.264, `cenc` and `cbcs`, temporary
sessions. `requestMediaKeySystemAccess('com.widevine.alpha', ...)` resolves, and
`createMediaKeys()` then rejects cleanly with NotSupportedError.

Until DEV-1519 nothing here could reach a real Widevine CDM: the renderer ignored any Widevine
capability the browser reported, and `MediaInterfaceProxy::CreateLibraryCdm` refused Widevine
before it looked for a CDM factory. See DEV-1519 below for what Helium 0.23 changed.

`ARX_WIDEVINE_ANSWER=off` makes the engine add the feature to `--disable-features`
(`engine_bridge.mm`); Chromium copies feature state to renderers.

Since access now resolves, the DEV-877 hook can't report the first key system question any
more: Apple's store probes Widevine without playing anything. `protected_media_overlay.py`
no longer reports that question at all (DEV-1211). Instead, this overlay records a library CDM
that couldn't be created on its document, which is where a page that took the answer fails:
failed playback once a media element wants keys, keys without media until then (a bot check
may create keys it never uses). `protected_media_overlay.py` also reports a document left
without protected media: a
`requestMediaKeySystemAccess` the renderer refused (a configuration the answer doesn't cover,
or another protected key system) with no protected key system granted to the document within
3 seconds. Bot detection that probes every key system is granted Widevine, as Chrome is, and
isn't offered WebKit (DEV-1205).

DEV-1519, Helium 0.23: Helium now ships Widevine behind the person's consent and a per-site
permission (`HELIUM_DRM`). Its browser lists a real CDM for a document only where
`helium::IsWidevineAllowed` holds, and refuses Widevine in `MediaInterfaceProxy::CreateCdm`
elsewhere, before `CreateLibraryCdm`. So:

- the renderer uses the real CDM when the browser lists one, and the answer otherwise;
- `CreateLibraryCdm` no longer refuses Widevine itself, and Helium's refusal reports the failure,
  as `CreateLibraryCdm` did, so the app still offers WebKit (or Widevine) for the page;
- Helium's own permission bubble (`ChromeContentBrowserClient::RequestWidevineAccess`, called
  whenever a page asks for Widevine) never shows. The app grants consent and sites through
  `widevine_bridge.mm`.

Arx never gives consent unless the person chose Widevine, so by default nothing changes: no CDM is
registered or downloaded, and every page gets the answer.

If an anchor changes, the build stops.
"""
from .overlay import replace_once

SWITCHES_HEADER = "media/base/media_switches.h"
SWITCHES_SOURCE = "media/base/media_switches.cc"
KEY_SYSTEMS = "components/cdm/renderer/key_system_support_update.cc"
INTERFACE_PROXY = "content/browser/media/media_interface_proxy.cc"
CONTENT_CLIENT = "chrome/browser/chrome_content_browser_client.cc"

HOOKS = '#include "chrome/browser/arx/protected_media_hooks.h"  // nogncheck\n'

CAPABILITY = '''
// Arx (DEV-1144): Chrome's Mac Widevine entry, for a renderer whose browser has
// no Widevine CDM. Creating the keys then fails in the browser.
media::KeySystemCapability ArxWidevineCapabilityWithoutCdm() {
  media::CdmCapability capability;
  capability.audio_codecs = media::GetCdmSupportedAudioCodecs();
  const media::VideoCodecInfo all_profiles;
  capability.video_codecs.emplace(media::VideoCodec::kVP8, all_profiles);
  capability.video_codecs.emplace(media::VideoCodec::kVP9, all_profiles);
  capability.video_codecs.emplace(media::VideoCodec::kAV1, all_profiles);
#if BUILDFLAG(USE_PROPRIETARY_CODECS)
  capability.video_codecs.emplace(media::VideoCodec::kH264, all_profiles);
#endif  // BUILDFLAG(USE_PROPRIETARY_CODECS)
  capability.encryption_schemes = {media::EncryptionScheme::kCenc,
                                   media::EncryptionScheme::kCbcs};
  capability.session_types = {CdmSessionType::kTemporary};
  media::KeySystemCapability key_system_capability;
  key_system_capability.sw_cdm_capability_or_status = capability;
  return key_system_capability;
}
'''


def patches():
    yield SWITCHES_HEADER, "MEDIA_EXPORT BASE_DECLARE_FEATURE(kExternalClearKeyForTesting);\n", (
        "MEDIA_EXPORT BASE_DECLARE_FEATURE(kExternalClearKeyForTesting);\n"
        "// Arx (DEV-1144): answer Widevine without a CDM. widevine_answer_overlay.py.\n"
        "MEDIA_EXPORT BASE_DECLARE_FEATURE(kArxWidevineAnswer);\n")
    yield SWITCHES_SOURCE, "BASE_FEATURE(kExternalClearKeyForTesting, base::FEATURE_DISABLED_BY_DEFAULT);\n", (
        "BASE_FEATURE(kExternalClearKeyForTesting, base::FEATURE_DISABLED_BY_DEFAULT);\n\n"
        "// Arx (DEV-1144): the renderer lists Chrome's Mac Widevine entry while no\n"
        "// Widevine CDM is registered. ARX_WIDEVINE_ANSWER=off disables it.\n"
        "BASE_FEATURE(kArxWidevineAnswer, base::FEATURE_ENABLED_BY_DEFAULT);\n")
    yield KEY_SYSTEMS, '#include "components/cdm/renderer/widevine_key_system_info.h"\n', (
        '#include "components/cdm/renderer/widevine_key_system_info.h"\n'
        '#include "media/cdm/supported_audio_codecs.h"\n')
    yield KEY_SYSTEMS, "void OnKeySystemSupportUpdated(\n", (
        "#if BUILDFLAG(ENABLE_WIDEVINE)" + CAPABILITY + "#endif  // BUILDFLAG(ENABLE_WIDEVINE)\n\n"
        "void OnKeySystemSupportUpdated(\n")
    # DEV-1519: since Helium 0.23 the browser lists a real Widevine CDM for a document only where
    # Helium's per-site check allows it (`KeySystemSupportImpl`, `helium::IsWidevineAllowed`:
    # the person's consent, which Arx gives only when Widevine is chosen, and the site's
    # `HELIUM_DRM` setting). Such a document uses it, pending or ready, as in Chrome. Every
    # other document gets the answer, as before.
    yield KEY_SYSTEMS, (
        "  KeySystemInfos key_systems;\n"
        "  base::flat_set<std::string> pending_key_systems;\n"
        "  for (const auto& [key_system, capability] : key_system_capabilities) {\n"
        "    if (capability.IsPending()) {\n"), (
        "  KeySystemInfos key_systems;\n"
        "  base::flat_set<std::string> pending_key_systems;\n"
        "#if BUILDFLAG(ENABLE_WIDEVINE)\n"
        "  // Arx (DEV-1144): Widevine answered as in Chrome, without a CDM: the keys\n"
        "  // fail to be created. Arx (DEV-1519): unless the browser lists a real CDM,\n"
        "  // which it does only where the person chose Widevine.\n"
        "  if (!key_system_capabilities.contains(kWidevineKeySystem) &&\n"
        "      base::FeatureList::IsEnabled(media::kArxWidevineAnswer)) {\n"
        "    AddWidevine(ArxWidevineCapabilityWithoutCdm(), can_persist_data,\n"
        "                &key_systems);\n"
        "  }\n"
        "#endif  // BUILDFLAG(ENABLE_WIDEVINE)\n"
        "  for (const auto& [key_system, capability] : key_system_capabilities) {\n"
        "    if (capability.IsPending()) {\n")
    yield INTERFACE_PROXY, '#include "content/browser/media/media_interface_proxy.h"\n', (
        '#include "content/browser/media/media_interface_proxy.h"\n\n' + HOOKS)
    # Helium 0.23 refuses Widevine in CreateCdm, before CreateLibraryCdm, unless the site is
    # allowed. That's where a page that took the answer now fails, so it's reported there.
    yield INTERFACE_PROXY, (
        "       !GetContentClient()->browser()->IsWidevineAllowed(*frame))) {\n"
        "    std::move(create_cdm_cb)\n"), (
        "       !GetContentClient()->browser()->IsWidevineAllowed(*frame))) {\n"
        "    // Arx (DEV-1144, DEV-1519): Widevine answered without a CDM, or not chosen\n"
        "    // for this site. The embedder may offer WebKit or Widevine; it posts its work.\n"
        "    if (cdm_config.key_system == kWidevineKeySystem) {\n"
        "      arx::ReportProtectedMediaFailure(&render_frame_host());\n"
        "    }\n"
        "    std::move(create_cdm_cb)\n")
    yield INTERFACE_PROXY, "  auto* factory = GetCdmFactory(cdm_config.key_system);\n  if (!factory) {\n", (
        "  auto* factory = GetCdmFactory(cdm_config.key_system);\n"
        "  if (!factory) {\n"
        "    // Arx (DEV-1144): a page that wanted protected media and found no CDM, such\n"
        "    // as Widevine allowed while its CDM is still being installed. The embedder\n"
        "    // may offer another engine for the page; it posts its work.\n"
        "    arx::ReportProtectedMediaFailure(&render_frame_host());\n")
    # Helium 0.23 asks with its own permission bubble whenever a page asks for Widevine, bot
    # checks included. Arx never shows it: the app asks when protected video fails (DEV-1519).
    yield CONTENT_CLIENT, (
        "#if BUILDFLAG(ENABLE_WIDEVINE_CDM_COMPONENT)\n"
        "  helium::RequestWidevinePermission(frame, cdm_available);\n"
        "#endif\n"), (
        "  // Arx (DEV-1519): no Helium permission bubble. Arx asks in its own interface\n"
        "  // when a page's protected video fails, and allows sites through the engine.\n")

def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
