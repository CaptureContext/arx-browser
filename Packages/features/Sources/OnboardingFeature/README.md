# OnboardingFeature

AppFeature presents the first-launch guide, persists completed steps and opens the browser at hand-off. `OnboardingSettings` serves both pointer and keyboard actions. In the browser, `StoreOnboardingSettings` forwards profile, appearance, routing and member-number choices to Settings.

[Onboarding Check](../../../../DEVELOPMENT.md#onboarding-check) supplies session-only preferences and simulated clients. The check can exercise iCloud, browser imports and the default-browser prompt without a real profile. The guide discards requests to open external links when `isOnboardingCheck` is set.

## Essentials

`OnboardingFlow.steps` orders Welcome, import, appearance, search, the three tour lessons, default browser, the optional member card and the final review. `steps(offersICloud:)` inserts iCloud after Welcome when AppFeature holds back the first Default profile for sync. `OnboardingFlow.page(for:…)` builds the child state for each step.

- `OnboardingWelcome` reveals the introduction and controls in sequence. Get Started records Welcome. Close hands off without recording it.
- `OnboardingICloud` checks account availability before offering sync. A brand-new workspace offers a draft of the categories available on this Mac. Back preserves the draft. Not now and Continue Without Sync make no changes. `joinWithSelection` persists the chosen set only on confirmation. A join already underway resumes through `joinFromOnboarding` with the saved settings. The page tracks actual category fetch events. After 20 seconds it offers Continue without waiting. A failed join presents the service error in a sheet with retry and continue actions that remain available on dismissal. Retry uses the same selection. `delegate(.iCloudResolved(_:))` tells AppFeature whether to adopt a workspace, keep the initial profile or wait in the background. A restored workspace offers Open Arx or Continue setup. With no workspace to adopt, setup continues to import. The import hint distinguishes a successful sync without a profiles request from an empty workspace. A committed sync closes the route back to this page.
- Appearance previews System, Light and Dark. Search changes the engine of the profile that will open after hand-off, using the imported space when available.
- `OnboardingDefaultBrowser` offers Runway, Little Arx and the current space as link destinations. `DefaultBrowserClient` checks the default when the page appears and when Arx becomes active. Make Default asks macOS and blocks leaving while the prompt is open. Acceptance or an already-default response records the step. Declining keeps the page open. If Arx was already the default when the page appeared, Continue moves on.
- The member card reuses the saved finish, number and sign-in actions from Settings. Continuing without a number leaves membership unrecorded.
- The last page offers a review of imported items, space names and setup choices. `OnboardingReceipt` retains only the browser name and per-category counts from a matching report. Done sends `delegate(.handOff(_:))` with the space AppFeature reported through `event(.importCreatedSpace)`.

## Import

`OnboardingImport.State.summary` feeds AppUI’s `OnboardingImportSummaryPage`. Discovery prefers Arc, then the default browser, the most recently used source and finally discovery order. The wheel includes only available sources. It orders Search, Yab, Safari, Arc, Chrome, Helium, Ardia, Cra and Dia first, followed by any other adapters. `OnboardingIcon` supplies the bundled artwork. Other browsers can use their installed icon through `NSWorkspace`. Unsupported browsers are listed separately.

Click a folder or dot, drag, scroll, use the arrows or press ⌘1 through ⌘9. Each source remembers its own choices. The first inspection includes every offered category. Every source profile is included by default. Keep its spaces maps organized sources to new profiles. Turning it off brings items into the current space. After adopting an iCloud workspace, the page offers only open tabs, history and extensions where available, plus separate credential setup. The current space receives the items (DEV-1215, DEV-1220).

A `Choice` keys the preview cache by source and layout. Changing a category updates the counts without another read. A new inspection cancels the last one in reducer order and ignores stale responses. Reselecting a browser retries a failed inspection (DEV-606). Safari checks `FullDiskAccessClient` before inspection. The access card explains the permission and offers System Settings. App activation checks the permission again, including while the full assistant is open (DEV-840).

The disclosure expands the selected counts in place. Clicking the browser and item total opens the category and layout controls. Configure opens `MigrationAssistantView` with the current choices, where users can review profiles, destinations and individual items. Passwords and sign-ins require a separate decision. Set Up opens Configure with that option enabled for review (DEV-842). Search and Arx files do not offer credentials. The assistant owns its controls while open. Settings’ `ui(.importData)` starts it from the beginning. Clear Arx data first is available only with `existingData`, and a successful clear replaces the destination and clears that flag (DEV-833).

Start fresh leaves the step unrecorded. Import from the selected browser starts the confirmed plan with the enabled, nonempty categories. The illustration loops independently of the service. Only runner events move the category list forward. `OnboardingImportProgressThrottle` admits up to ten updates per second and always delivers the report. Cancel stops at the next category boundary and the feature waits for the report. A changed source requires another inspection. Try Again reuses the same idempotent plan for retryable failures.

`ExtensionImportFeature` handles Chrome Web Store items after a run that was not cancelled (DEV-845). Review each installation, install the remaining items together or skip them. Closing stays disabled during installation. A run through Configure returns its extension results without repeating installation. Only completed imports record the step, after extension review.

`eligibleForCompletedStream` requires a matching, successful report without issues or extension follow-up. The full guide briefly keeps the completed list visible, then advances automatically. A standalone import waits for Continue. All other outcomes keep the result page so the user can see issues, retry or review extensions.

## Practice tour

`OnboardingTour` creates a fresh `TourPractice` for each lesson. Actions carry the page that produced them, so a late drag or focus change cannot complete the next page. All exercises use local samples.

1. Open the command bar with ⌘T. Filter the sample pages, choose one with the arrow keys and press Return. An empty result keeps the bar open. The selected sample opens inside the guide.
2. Hide and restore the sidebar with ⌘S, switch tabs and Shift-click or force click the sample link for Peek. The split button or ⌃⇧= opens Split View. Dragging one tab onto another can also create a split. Closed sample tabs can be reopened with ⇧⌘T.
3. Open an invitation from Mail, choose a profile in Runway or try Little Arx with ⌥⌘A. Unpin the window, switch to Mail, bring Little Arx forward and pin it again. ⌥⌘P toggles Page PiP. Copy and open actions affect only the exercise.

Continue moves between lessons even if an exercise is unfinished. Leaving the final lesson with Continue records the tour. Skip Tour leaves it unrecorded. Back from the next step returns to the last lesson.

## Navigation and Settings

`Mode.flow` resumes at the first unfinished step or starts again if all are complete. `Mode.step(_:)` opens one guide from Settings and closes it on completion. The tour retains its internal Back action and progress dots. Agent setup is available through `OnboardingFlow.settingsSteps` in Settings. It stays out of the first-launch guide.

- `OnboardingConnectAgent` checks provider accounts when the page opens, on Check Again and when Arx becomes active. A provider must be enabled and available to appear. Connect reports a signed-in provider to AppFeature. The guide never starts a sign-in or sends a turn (DEV-700).
- `OutsideAgents` uses the same command installer, MCP controls and configuration review as Settings. Adding Arx to an app records the step. Leaving is blocked during installation and configuration writes.

`ui`, `event`, `delegate` and `observation` separate actions by origin. Skip leaves a step unrecorded. The parent records each completed step once. Back respects committed sync and import boundaries. Closing cancels pending discovery and inspection. `canClose` guards active writes and system prompts.

Command-Return invokes the enabled primary action. Plain Return confirms ordinary choices or a completed exercise. An open command bar or profile picker receives Return first. Delete follows Back. Escape dismisses the active exercise before using an available skip action. Sheets, text editors and the migration assistant keep their own shortcuts.

AppUI owns the entrance, page surfaces, folder wheel, progress, practice views and final confetti. Reduce Motion skips the display wash and replaces movement with fades. The sound control is local to the guide.
