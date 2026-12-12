# OnboardingFeatureTests

These suites exercise the guide with fixture data and dependency doubles. Use `@Suite(.dependencies)` for suites with a store, dependencies or `@Shared` so storage and references stay isolated across runs (DEV-970).

## Flow and consent

`OnboardingFeatureTests` covers the Essentials order, welcome, optional sync, import, appearance, search, the tour, default browser, optional membership and hand-off. The suite checks which steps are recorded, how an unfinished flow resumes, the imported space passed to AppFeature and the Back boundaries after committed changes. Settings can open an individual guide. The tests also check when plain Return can advance and when the command bar or import page must keep it.

`OnboardingICloudTests` uses a fake sync client and a test clock. Opening the prompt and editing categories keep the selection on the page. Back returns to the prompt with those choices intact. Unavailable categories stay out of the selection, and an empty selection permits Not Now without starting a join. The tests check the exact categories sent on confirmation and retry, progress, adoption, and the Back boundary once a join starts. A resumed join uses the saved settings. No test reaches iCloud or reads a live profile.

## Import

`OnboardingImportTests` drives a fixture migration service. Discovery prefers Arc, then the default browser, recent use and discovery order. The tests cover wrapped selection, independent browser settings, cached inspections, stale responses, reselecting a failed source, and Safari’s Full Disk Access check. The assistant receives the same choices and iCloud limits as the picker. Password setup explicitly opens the assistant. No real profile is read.

The execution tests cover throttled progress, cancellation, same-plan retries, changed sources, extension review and recording completion exactly once. The reducer stays on the completed report until it receives Continue. In the full guide the view sends Continue after a clean finish. A standalone import waits for the user.

`OnboardingImportEssentialsTests` checks bundled app artwork, both fixture profiles, every offered category with and without iCloud, and excluded profile counts. It verifies that the stream follows the browser selected in Configure. Reaching 100% progress alone cannot trigger the final checkmark or automatic advance. A partial result keeps the retry path.

## Practice tour

`OnboardingTourTests` covers opening and filtering the command bar, choosing a sample with Return, restoring the sidebar, reopening closed tabs, reordering and pinning, and using Peek before completing Split View. The Mail exercise covers Runway, pinning and recalling Little Arx, Page PiP and resetting the invitation. Events from an old lesson cannot complete a new one. `OnboardingFeatureTests` covers lesson order, progress dots, Back, Continue, Skip Tour and the standalone tour.

## System and Settings guides

- `OnboardingDefaultBrowserTests` uses a Launch Services double for accepted, declined, already-default and unavailable paths. It checks that an open request blocks closing and navigation.
- `OnboardingConnectAgentTests` supplies provider doubles whose `send` fails the test. The tests cover availability, sign-in checks, Connect, Later and standalone completion.
- `OnboardingOutsideAgentsTests` checks command installation, MCP state, configuration review, confirming or cancelling writes, failed writes and Copy. Installation and writes must block navigation.
- `IntegrationFeatureTests` covers presentation, persistence, hand-off and reopening through `OnboardingPresentationTests`. Its Onboarding Check suites exercise the isolated session and simulated import clients.
