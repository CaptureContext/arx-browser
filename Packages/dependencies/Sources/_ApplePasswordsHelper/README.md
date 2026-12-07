# _ApplePasswordsHelper

Exports the `ApplePasswordsHelper` module of [swift-keychain-tools](https://github.com/capturecontext/swift-keychain-tools) (`Forks/swift-keychain-tools`): the protocol spoken by Apple's `PasswordManagerBrowserExtensionHelper`, the native host behind the iCloud Passwords extension. Only `PasswordsHelperClient` in services imports it. `KeychainDB`, the package's other module, is never linked.

An experiment (DEV-1487) on the `experiment/passwords-helper` branch. It isn't merged into `main`.
