# BoostsStoreTests

`BoostsStoreTests` (DEV-1555): Boosts are kept per profile and never seen by another, and they survive a new store on the same directory. A private profile keeps none and takes none. Only a site and a plain selector take an override, and a factor is clamped to 0…1. Taking the last override away drops the element and the site. A site's list holds its parent domains' overrides, then its own. Observers hear only the profile that changed, and only when something changed. `retain` forgets the files of profiles that are gone.
