"""Keep certificate revocation data and other security components updating (DEV-874).

Helium routes component update checks through its own services and returns a
dummy host until the person consents on Helium's onboarding page, which Arx
never shows, so the CRLSet and PKI metadata never updated after a build. Arx
checks Google's component update service directly instead, for the components
in `chrome/browser/arx/component_updates.h` only:

* only those components register, and the update service asks for no other
  even if one registers some other way;
* responses are CUP-signed again (ungoogled-chromium turned signing off), and
  downloads stay CRX3 files checked against each component's key;
* no pings, no background downloader, and each update check is cut down to the
  fields in `kComponentRequestKeys` and `kComponentAppKeys` before it is signed.
"""
from .overlay import replace_once

INSTALLER = "components/component_updater/component_installer.cc"
CRLSET = "chrome/browser/component_updater/crl_set_component_installer.cc"
SERVICE = "components/component_updater/component_updater_service.cc"
CONFIGURATOR = "chrome/browser/component_updater/chrome_component_updater_configurator.cc"
COMPONENTS_PAGE = "chrome/browser/ui/webui/components/components_handler.cc"

INCLUDE = '#include "chrome/browser/arx/component_updates.h"  // nogncheck\n'

SERIALIZER = '''// Arx (DEV-874): an update check carries only the fields in
// arx::kComponentRequestKeys and arx::kComponentAppKeys. The request is cut
// down here, before CUP signs it. A request that can't be parsed is not sent.
template <size_t N>
void ArxKeepOnly(base::DictValue& dict,
                 const std::array<std::string_view, N>& kept) {
  std::vector<std::string> removed;
  for (const auto entry : dict) {
    if (std::ranges::find(kept, std::string_view(entry.first)) == kept.end()) {
      removed.push_back(entry.first);
    }
  }
  for (const std::string& key : removed) {
    dict.Remove(key);
  }
}

class ArxComponentRequestSerializer final
    : public update_client::ProtocolSerializer {
 public:
  ArxComponentRequestSerializer()
      : json_(update_client::ProtocolHandlerFactoryJSON().CreateSerializer()) {}

  std::string Serialize(
      const update_client::protocol_request::Request& request) const override {
    std::optional<base::DictValue> root = base::JSONReader::ReadDict(
        json_->Serialize(request), base::JSON_PARSE_RFC);
    if (!root) {
      return std::string();
    }
    // Pruned before `body` points into it: removing entries moves the rest.
    ArxKeepOnly(*root, std::to_array<std::string_view>({"request"}));
    base::DictValue* body = root->FindDict("request");
    if (!body) {
      return std::string();
    }
    ArxKeepOnly(*body, arx::kComponentRequestKeys);
    if (base::ListValue* apps = body->FindList("apps")) {
      for (base::Value& app : *apps) {
        if (base::DictValue* fields = app.GetIfDict()) {
          ArxKeepOnly(*fields, arx::kComponentAppKeys);
        }
      }
    }
    return base::WriteJson(*root).value_or(std::string());
  }

 private:
  std::unique_ptr<update_client::ProtocolSerializer> json_;
};

class ArxComponentProtocolHandlerFactory final
    : public update_client::ProtocolHandlerFactory {
 public:
  std::unique_ptr<update_client::ProtocolParser> CreateParser() const override {
    return update_client::ProtocolHandlerFactoryJSON().CreateParser();
  }

  std::unique_ptr<update_client::ProtocolSerializer> CreateSerializer()
      const override {
    return std::make_unique<ArxComponentRequestSerializer>();
  }
};

class ChromeConfigurator : public update_client::Configurator {
'''


def patches():
    # Register only Arx's components. This replaces Helium's allowlist, which
    # allowed the CRLSet and Widevine and nothing else.
    yield INSTALLER, '#include "base/containers/fixed_flat_set.h"\n', '#include "base/containers/fixed_flat_set.h"\n' + INCLUDE
    # Helium 0.22.6 (Chromium 158.0.8127.107) replaced CRLSet with its own
    # opencrlset ID alongside PKI Metadata, SSL Error Assistant and Widevine;
    # Arx's own allowlist still replaces the set.
    yield INSTALLER, '''  static constexpr auto kAllowedComponents =
      base::MakeFixedFlatSet<std::string_view>({
          "djdljekfdkmgooegnajndfmbnjnalnlj",  // opencrlset
          "efniojlnjndmcbiieegkicadnoecjjef",  // PKI Metadata
          "giekcmmlnklenlaomppkphknjmnnpneh",  // SSL Error Assistant
          "oimompecagnajdejgnnjijobebaeigek",  // WidevineCdm
      });
''', "  // Arx registers only the components it keeps updated (DEV-874).\n"
    yield INSTALLER, "  if (!kAllowedComponents.contains(registration_info->crx_id)) {\n", \
        "  if (!arx::IsNetworkUpdatedComponent(registration_info->crx_id)) {\n"

    # Helium 0.22.6 switched CRLSet to Helium's own opencrlset signing key;
    # Arx updates from Google's component updater and restores Chromium's key.
    yield CRLSET, '#include "components/helium_services/component_keys.h"\n', \
        "// Arx (DEV-874): CRLSet comes from Google's component updater, not Helium's opencrlset.\n"
    yield CRLSET, '''void CRLSetPolicy::GetHash(std::vector<uint8_t>* hash) const {
  hash->assign_range(helium::kOpenCRLSetPublicKeySHA256);
}
''', '''// Arx (DEV-874): restore Chromium's CRLSet key (hfnkpimlhhgieaddgfemjhofmfblmnib)
// instead of Helium's opencrlset key.
constexpr uint8_t kCrlSetPublicKeySHA256[32] = {
    0x75, 0xda, 0xf8, 0xcb, 0x77, 0x68, 0x40, 0x33, 0x65, 0x4c, 0x97,
    0xe5, 0xc5, 0x1b, 0xcd, 0x81, 0x7b, 0x1e, 0xeb, 0x11, 0x2c, 0xe1,
    0xa4, 0x33, 0x8c, 0xf5, 0x72, 0x5e, 0xed, 0xb8, 0x43, 0x97,
};

void CRLSetPolicy::GetHash(std::vector<uint8_t>* hash) const {
  hash->assign_range(kCrlSetPublicKeySHA256);
}
'''

    # However a component was registered, an update check never names one
    # outside the allowlist, and every download keeps Google publisher proof.
    yield SERVICE, '#include "base/check.h"\n', '#include "base/check.h"\n' + INCLUDE
    yield SERVICE, '#include "components/helium_services/component_keys.h"\n', \
        "// Arx (DEV-874): every component carries Google's publisher proof.\n"
    yield SERVICE, '''  // Helium signs its own components, which carry no Google publisher proof.
  crx.crx_format_requirement =
      helium::IsSignedByHelium(component.public_key_hash)
          ? crx_file::VerifierFormat::CRX3
          : crx_file::VerifierFormat::CRX3_WITH_PUBLISHER_PROOF;
''', '''  // Arx (DEV-874): every component comes from Google and requires publisher proof.
  crx.crx_format_requirement =
      crx_file::VerifierFormat::CRX3_WITH_PUBLISHER_PROOF;
'''
    yield SERVICE, '''    crxs.push_back(item ? std::optional<CrxComponent>{ToCrxComponent(*item)}
                        : std::nullopt);
''', '''    // Arx (DEV-874): only the components it keeps updated are ever requested.
    crxs.push_back(item && arx::IsNetworkUpdatedComponent(item->app_id)
                       ? std::optional<CrxComponent>{ToCrxComponent(*item)}
                       : std::nullopt);
'''

    yield CONFIGURATOR, '#include "components/component_updater/configurator_impl.h"\n', (
        '#include "components/component_updater/configurator_impl.h"\n'
        '#include "base/json/json_reader.h"\n'
        '#include "base/json/json_writer.h"\n'
        '#include "base/values.h"\n'
        '#include "components/update_client/protocol_parser.h"\n'
        '#include "components/update_client/protocol_serializer.h"\n' + INCLUDE)
    yield CONFIGURATOR, '#include "components/helium_services/component_keys.h"\n', \
        "// Arx (DEV-874): Google's CUP key is used, not Helium's component server key.\n"
    # Helium's consent lookup is no longer called.
    yield CONFIGURATOR, "PrefService* GetProfilePrefs() {\n", "[[maybe_unused]] PrefService* GetProfilePrefs() {\n"
    yield CONFIGURATOR, "class ChromeConfigurator : public update_client::Configurator {\n", SERIALIZER
    yield CONFIGURATOR, '''  return {helium::GetComponentUpdateURL(GetProfilePrefs())};
}

std::vector<GURL> ChromeConfigurator::PingUrl() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  return {helium::GetComponentUpdateURL(GetProfilePrefs())};
}
''', '''  // Arx (DEV-874): Google's service, without Helium's services consent.
  return {GURL(arx::kComponentUpdateURL)};
}

std::vector<GURL> ChromeConfigurator::PingUrl() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  // Arx sends no install or update pings.
  return {};
}
'''
    yield CONFIGURATOR, "  return configurator_impl_.EnabledBackgroundDownloader();\n", \
        "  // Arx downloads in process, through the same checked network path.\n  return false;\n"
    yield CONFIGURATOR, '''bool ChromeConfigurator::EnabledCupSigning() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  // Only Helium's component server signs, see GetCupKey().
  return false;
}

std::optional<update_client::CupKey> ChromeConfigurator::GetCupKey(
    const GURL& url) const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  // Other servers can't sign with Helium's key.
  if (!helium::IsHeliumComponentServerURL(url)) {
    return std::nullopt;
  }
  return update_client::CupKey{helium::kCupKeyVersion, helium::kCupPublicKey};
}
''', '''bool ChromeConfigurator::EnabledCupSigning() const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  // Arx checks the signature on every update response.
  return true;
}

std::optional<update_client::CupKey> ChromeConfigurator::GetCupKey(
    const GURL& url) const {
  DCHECK_CALLED_ON_VALID_SEQUENCE(sequence_checker_);
  // Arx uses Chromium's Google CUP key via EnabledCupSigning(), never Helium's.
  return std::nullopt;
}
'''
    yield CONFIGURATOR, "  return configurator_impl_.GetProtocolHandlerFactory();\n", \
        "  return std::make_unique<ArxComponentProtocolHandlerFactory>();\n"

    # Helium's components page blamed every update error on services consent,
    # which no longer gates component updates.
    yield COMPONENTS_PAGE, '''
  if (state == update_client::ComponentState::kUpdateError) {
    Profile* profile = Profile::FromBrowserContext(
        web_ui()->GetWebContents()->GetBrowserContext());

    if (profile) {
      PrefService* prefs = profile->GetPrefs();
      if (prefs && !helium::ShouldAccessComponentUpdateService(*prefs)) {
        return l10n_util::GetStringUTF16(
          IDS_COMPONENTS_SVC_STATUS_ERROR_HELIUM_SERVICES);
      }
    }
  }

''', "  // Arx: component updates don't depend on Helium's services (DEV-874).\n"


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
