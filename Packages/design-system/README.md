# arx-design-system
Reusable native macOS presentation components and resources. Requires macOS 27 or later and Swift 6.4.
## Boundaries

May depend on core, dependencies, and extensions. Must not depend on services or features.
## Targets
- [AppUI](Sources/AppUI/README.md) includes the onboarding window, setup pages, interactive tour, Metal effects and bundled interface sounds.
- [AppUITests](Tests/AppUITests/README.md) covers layout, accessibility, bundled resources and lesson snapshots.

New targets must have their own README and remain within the package role. Browser-owned code is new for Arx.
