# Roomies Production publisher diagnostics

There are two Build 25 tracks. Direct iOS uses `com.joseledea.roomies` and
`iCloud.com.joseledea.roomies`; the separately uploaded TestFlight track uses
`local.limitbar.companion` and `iCloud.local.limitbar`. Read the signed app and
helper identities before evaluating sync. A Development helper or differently
named container cannot prove Production freshness.

The existing helper prints only a CloudKit code when publishing fails.
CloudKit code 12 means invalid information was sent; it does not identify an
undeployed schema. The checkout also previously assigned that conclusion
automatically even for reads. This change records fixed publish stage names and
numeric CloudKit codes (including bounded nested codes) without item identifiers,
localized messages or server data, and presents code 12 neutrally. It also
requires the exact requested zone and record result before reporting success.

No CloudKit mutation is needed for the tests:

```sh
swift test --filter CloudPublishFailureTests
```

For a live check, choose the intended signed Mac/iOS pair, use the read-only
signed pair preflight, then collect a single output receipt from the existing
publisher. A valid live result needs a fresh, non-fixture record visible on the
paired iPhone after cold relaunch. Do not deploy a schema solely based on code
12; verify the exact container and failure first.
