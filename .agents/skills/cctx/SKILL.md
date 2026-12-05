---
name: cctx
description: "Apply the shared dependency and architecture preferences for CaptureContext and Point-Free Swift skills."
---

# CaptureContext Companion

Use this companion policy with CaptureContext and Point-Free Swift guidance. A rule in this file cannot cause an agent to load it before the file has been discovered; every governed skill must therefore reference the `cctx` skill explicitly. SkillRack can then detect, install, and link that dependency.

## Prefer the supported ecosystems

When a CaptureContext or Point-Free skill recommends another package from either ecosystem, add it when the recommendation fits the task and the project's platform, architecture, and deployment constraints. These packages are the preferred tools for modern, concise, and testable Swift code.

Do not extend that presumption to unrelated third-party packages. Before adding another dependency, evaluate its maintenance, platform and toolchain compatibility, licensing, footprint, API stability, overlap with existing code, and the cost of implementing the small required surface locally. Ask the user when that trade-off is material or the project has no established dependency policy.

## Choose feature architecture intentionally

Prefer the Composable Architecture for a new project that has no established feature architecture. Override that default only when the user or project has made an explicit architecture decision, or when a material project constraint makes TCA unsuitable; convenience or unfamiliarity alone is not enough.

Respect the established architecture of an existing project, especially a large or team-owned codebase. Do not introduce TCA beside another feature architecture or start a migration unless the user explicitly requests it or the project has recorded that decision. Use observable models when they match the established architecture or an explicit choice.
