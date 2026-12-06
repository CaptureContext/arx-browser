# Running it

Download or build the fork, then `format` to rewrite files and `lint` to list findings.

Web: https://utils.capturecontext.dev/styleguide/swift-format-running

The fork has swift-format's three commands. Get it as a prebuilt binary or build it from source.

## Download

Each [release](https://github.com/capturecontext/swift-format/releases) has binaries for macOS (`universal-apple-darwin`, `aarch64-apple-darwin`, `x86_64-apple-darwin`) and Linux (`x86_64-unknown-linux-gnu`, `aarch64-unknown-linux-gnu`), each with a `.sha256` file:

```bash
asset=swift-format-universal-apple-darwin
base=https://github.com/capturecontext/swift-format/releases/latest/download
curl -fsSLO "$base/$asset" -O "$base/$asset.sha256"
shasum -a 256 -c "$asset.sha256"
install -m 755 "$asset" /usr/local/bin/swift-format
```

To pin a version, replace `latest/download` with `download/0.2.0`. `swift-format --version` prints the version a binary was built from.

## Build

The fork builds with SwiftPM:

```bash
git clone https://github.com/capturecontext/swift-format
cd swift-format
swift build -c release
```

The binary is `.build/release/swift-format`.

## Format

```bash
swift-format format --in-place --recursive Sources Tests
```

Without `--in-place` the result goes to standard output, which is the way to see what a file would become. Formatting twice gives the same result as formatting once.

## Lint

```bash
swift-format lint --recursive Sources Tests
```

Each finding names its rule in brackets. The same ID is the rule's name in the configuration, in comments and on this guide's pages:

```text
Profile.swift:12:2: warning: [explicit-property-type] Give a local set from a literal its type: the literal doesn't say which type it becomes.
```

`lint` reports the fixable rules too, so it shows what `format` would change. It exits successfully when it only has warnings; add `--strict` to make them fail a build.

## Configuration in use

```bash
swift-format dump-configuration
```

prints every option and rule with its current value. Start a project's `.swift-format` file from that output: see [Configuration](swift-format-configuration.md).
