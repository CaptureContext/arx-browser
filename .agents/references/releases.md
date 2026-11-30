# Releases

Decisions about how Arx releases are published, beyond the steps in `DEVELOPMENT.md` › Making a release.

## Betas ship on the Stable channel, with no Beta feed

Decided before 0.1.0 (23 November 2026), which is why `beta-feed` was never created; written down here on 30 November 2026. Arx as a whole is a public beta, and its 0.x version says so. There is no stable Arx yet that a beta could run ahead of, so every release, 0.1.0 and 0.2.0 included, is built for the Stable channel (`make dmg`, no `--channel`) and published as the repository's latest release with `appcast.xml`.

So skip the two `beta-feed` commands `make appcast` prints, and leave `appcast-beta.xml` in `build/release/appcast` unpublished. The `beta-feed` release doesn't exist on `capturecontext/arx-browser`.

Known effect: Settings › General › Updates still offers Beta. A person who picks it makes Sparkle read `https://github.com/capturecontext/arx-browser/releases/download/beta-feed/appcast-beta.xml`, which answers 404, so their update checks fail until they switch back to Stable. Arx doesn't fall back to the Stable feed.

Revisit this once Arx has a stable release that prerelease builds should run ahead of: publish `beta-feed` then (create it once with the command `make appcast` prints, and upload `appcast-beta.xml` with every release of either channel), or hide the Beta option until it exists.
