# Releases

Decisions about how Arx releases are published, beyond the steps in `DEVELOPMENT.md` › Making a release.

## Betas ship on the Stable channel, with no Beta feed

Decided before 0.1.0 (23 November 2026), which is why `beta-feed` was never created; written down here on 30 November 2026. Arx as a whole is a public beta, and its 0.x version says so. There is no stable Arx yet that a beta could run ahead of, so every release, 0.1.0 and 0.2.0 included, is built for the Stable channel (`make dmg`, no `--channel`) and published as the repository's latest release with `appcast.xml`.

Since 0.2.0 (build 10), builds have no Beta feed either: `ARX_UPDATE_BETA_FEED_URL` is empty in `.xcodegen/macOS.yml`. Settings › General › Updates offers no channel choice, a Beta choice stored by an earlier version resolves to Stable, and `make appcast` writes and prints only `appcast.xml`. It refuses `--channel beta` for such a build.

0.1.0 still has the Beta feed URL and the channel choice. A 0.1.0 install set to Beta reads `https://github.com/capturecontext/arx-browser/releases/download/beta-feed/appcast-beta.xml`, which answers 404, so it doesn't find 0.2.0 until its owner switches back to Stable or downloads 0.2.0.

This still holds for 0.3.0 and 0.4.0 (Max, 6 December 2026: "we're not releasing beta channel for appcasts"). The website changelog's `channel: beta` frontmatter is only the badge on the changelog page, saying Arx is a public beta; it doesn't choose a feed. Every release is still `make dmg` with no `--channel`, `make appcast` writes only `appcast.xml`, and the release is created with `--latest`.

Revisit this once Arx has a stable release that prerelease builds should run ahead of: set `ARX_UPDATE_BETA_FEED_URL` to the URL above again, create `beta-feed` once with the command `make appcast` then prints, and upload `appcast-beta.xml` with every release of either channel.

## What's New links to the changelog

Since 0.2.0, the full release notes are the website's changelog, `https://arxbrowser.net/changelog`: `make appcast`'s default `sparkle:fullReleaseNotesLink`, and What's New's link when the feed names none (`AppUpdaterClient.releaseNotesPage`). The manual's release notes page points there too.
