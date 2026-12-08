# _ApplePasswordsHelper

Exports the `ApplePasswordsHelper` module of [swift-keychain-tools](https://github.com/capturecontext/swift-keychain-tools) (`Forks/swift-keychain-tools`): the protocol spoken by Apple's `PasswordManagerBrowserExtensionHelper`, the native host behind the iCloud Passwords extension. Only `PasswordsHelperClient` in services imports it. `KeychainDB`, the package's other module, is never linked.

An experiment (DEV-1487): the target, and the `swift-keychain-tools` dependency it brings, are declared only when the build sets `ARX_APW_EXPERIMENT=1` (`make install ARGS="--apw-exp"`). Other builds, every release among them, neither resolve nor link it.
