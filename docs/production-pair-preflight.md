# Roomies Production pair preflight

Run this local, read-only preflight before spending the device slot on a
TestFlight sync check. Use the actual exported iOS app (or its extracted
`Payload` bundle), the Mac publisher that is about to be used, and the
intended release identifiers from the release receipt. Do not substitute
a same-numbered development install or infer the Mac bundle identifier from
the iPhone bundle identifier.

```sh
python3 scripts/check-production-pair.py \
  --mac-app "/path/to/signed Mac publisher.app" \
  --ios-app "/path/to/exported iOS app.app" \
  --mac-bundle "<approved Mac publisher bundle ID>" \
  --ios-bundle "<release iOS bundle ID>" \
  --container "<approved shared CloudKit container ID>" \
  --ios-build "<release build number>"
```

It checks the code signatures, exact bundle and build identity, the runtime
CloudKit environment and container, and the signed CloudKit entitlements in
both apps. Exit 0 means that the signed artifacts' configurations align;
exit 1 means do not spend the phone slot interpreting sync results yet.
No app is launched and no CloudKit traffic occurs. A pass does not prove
App Store Connect processing, an accepted tester, an available iCloud
account, a deployed Production schema, push delivery, or real sync.

Run the six deterministic checks with:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p production_pair_test.py -v
```
