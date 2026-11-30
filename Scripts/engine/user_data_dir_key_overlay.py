"""Keep cookies and passwords readable in Arx's own data folder (Chromium 158).

Chromium 158 enables `kKeychainKeyProviderUserDataDirProtection` by default. A browser whose
user data directory isn't Chromium's default gets a separate "v11" key (the Keychain item with
another salt), and the usual "v10" key is reported temporarily unavailable. Since Chrome 136 a
default folder refuses remote debugging, so this stops a copy of a profile, opened in another
folder with debugging on, from decrypting the original's cookies.

Arx runs Chromium in `<default>/Browser` (`BrowserApplication`), where the default is
`~/Library/Application Support/<CrProductDirName>`, so every Arx launch looked like that copy.
Every cookie written with "v10" (all of 0.1.0's) couldn't be decrypted and was deleted on the
profile's first load, saved passwords stopped decrypting, and new data was written with "v11".

* `chrome::IsUsingDefaultDataDirectory()` also counts `<default>/Browser`, Arx's own folder.
  Arx gets the "v10" key again, and a launch on any other folder (`ARX_ENGINE_PROFILE`,
  `--user-data-dir`) keeps Chromium's protection. Remote debugging is refused on Arx's folder,
  as on Chrome's; no Arx tool uses it.
* In the default folder the "v11" key is registered too, below "v10", so it's only ever used
  to decrypt: cookies and passwords Arx 0.2.0 (build 10) wrote with it stay readable, and
  nobody who updated to 0.2.0 is signed out a second time. New data is "v10".

If an anchor changes, the build stops.
"""
from .overlay import replace_once

PATHS = "chrome/common/chrome_paths.cc"
PROVIDERS = "chrome/browser/browser_process_impl.cc"

DEFAULT_DIRECTORY = """  return user_data_dir == default_user_data_dir;
}
"""

ARX_DEFAULT_DIRECTORY = """  // Arx: Chromium runs in <default>/Browser, Arx's own folder, which is its
  // default.
  return user_data_dir == default_user_data_dir ||
         user_data_dir ==
             default_user_data_dir.Append(FILE_PATH_LITERAL("Browser"));
}
"""

DEFAULT_PROVIDER = """      providers.emplace_back(
          /*precedence=*/10u,
          std::make_unique<os_crypt_async::KeychainKeyProvider>(
              base::BindOnce(&ShowKeychainStartupError)));
    } else {
"""

ARX_DEFAULT_PROVIDER = """      providers.emplace_back(
          /*precedence=*/10u,
          std::make_unique<os_crypt_async::KeychainKeyProvider>(
              base::BindOnce(&ShowKeychainStartupError)));
      // Arx: data Arx 0.2.0 wrote with the "v11" key, before its folder counted
      // as the default, stays readable. Below "v10", so it never encrypts.
      if (base::FeatureList::IsEnabled(
              features::kKeychainKeyProviderUserDataDirProtection)) {
        constexpr auto kArxCustomUserDataSalt =
            std::to_array<uint8_t>({'p', 'e', 'p', 'p', 'e', 'r'});
        providers.emplace_back(
            /*precedence=*/5u,
            std::make_unique<os_crypt_async::KeychainKeyProvider>(
                "v11", kArxCustomUserDataSalt,
                base::BindOnce(&ShowKeychainStartupError)));
      }
    } else {
"""


def patches():
    yield PATHS, DEFAULT_DIRECTORY, ARX_DEFAULT_DIRECTORY
    yield PROVIDERS, DEFAULT_PROVIDER, ARX_DEFAULT_PROVIDER


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
