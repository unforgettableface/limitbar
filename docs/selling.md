# Selling Roomies

How Roomies is sold, as of V31 (Dec 27, 2026; price picked by Jose that day):

- **Mac menu bar app:** free, no license check, no paywall. Downloaded from your own site or GitHub (see Part 3).
- **iPhone companion:** free download from the App Store. Free tracks up to `ProviderSelection.freeLimit`
  providers (3; your call between 2 and 3, one constant in `Sources/LimitBarKit/ProviderSelection.swift`).
  **Roomies Pro**, an auto-renewing subscription bought inside the app through Apple ($3.99/month or $24.99/year), removes the limit
  on the phone and in its widgets.
- **No web checkout and no external purchase link.** Everything goes through Apple's in-app purchase, so it
  works in every country with the same code.

Roomies is built on LimitBar by dancik under the MIT License. Selling it is allowed as long as the copyright
and license notice ship with every copy. Both apps show it under **Acknowledgements** (Mac: Providers page;
iPhone: Settings, About). Keep `Sources/LimitBarKit/Acknowledgements.swift` identical to `LICENSE`.

## Where things live in the code

| What | Where |
| --- | --- |
| Product ID(s), Terms and Privacy links | `Companion/iOS/ProStore.swift`, `enum ProConfig` |
| Purchase, restore, entitlement check | `Companion/iOS/ProStore.swift`, `ProStore` (StoreKit 2) |
| Paywall | `Companion/iOS/PaywallView.swift` (Apple's `SubscriptionStoreView`) |
| Pro / Manage subscription / Restore buttons | `Companion/iOS/SettingsView.swift`, "Roomies Pro" section |
| Free limit | `ProviderSelection.freeLimit` |
| Local test store (no App Store Connect needed) | `Companion/Roomies.storekit`, wired into the LimitBarCompanion scheme's Run action |
| Purchase tests | `Companion/Tests/ProStoreTests.swift` |

The product IDs are `roomies.pro.monthly` ($3.99/month) and `roomies.pro.yearly` ($24.99/year), in one
subscription group. They must match App Store Connect and `Roomies.storekit` exactly, and can never be
reused once created in App Store Connect, so change them in all three places first if you want others.
The prices in `Roomies.storekit` mirror the chosen App Store prices for local testing; the real prices are
whatever you set in App Store Connect. A 7-day free trial introductory offer is configured in App Store
Connect, not in code.

## Part 1: Test purchases locally (nothing to set up)

1. `cd Companion && xcodegen`, open `LimitBarCompanion.xcodeproj`.
2. Run the **LimitBarCompanion** scheme on a simulator or your iPhone. StoreKit uses `Roomies.storekit`.
3. Settings > Get More Roomies > Subscribe. Xcode's Debug > StoreKit > Manage Transactions lets you refund,
   expire or renew, and the app follows.
4. `xcodebuild test -scheme LimitBarCompanion -only-testing:LimitBarCompanionTests ...` runs the purchase tests.

## Part 2: App Store Connect (your steps, in order)

These need your Apple Developer account and your own agreement to Apple's terms, so only you can do them.

1. **Paid Apps Agreement.** App Store Connect > Business. Review and accept the Paid Apps Agreement as the
   Account Holder. In-app purchases don't work in TestFlight or the App Store until it shows Active.
2. **Tax forms.** Same page: complete the U.S. tax form (W-9 as a U.S. individual). Apple collects and remits
   sales tax and VAT on App Store sales for you.
3. **Banking.** Same page: add the bank account for payouts.
4. **Small Business Program (15% instead of 30%).** Enroll at developer.apple.com/app-store/small-business-program
   (eligible while your proceeds stay under $1 million a year). Enroll before your first sale: the lower rate
   starts after Apple approves you, not retroactively.
5. **Create the app record** (if not done): My Apps > + > New App, iOS, bundle ID
   `com.joseledea.roomies` (your `LB_BUNDLE_PREFIX`; the app uses the prefix itself as its bundle ID).
6. **Subscription group.** Your app > Monetization > Subscriptions > create a group named `Roomies Pro`, with a
   display name and description in at least one language.
7. **The subscription.** In that group, create a subscription:
   - Reference names: `Roomies Pro Monthly` and `Roomies Pro Yearly`
   - Product IDs: `roomies.pro.monthly` and `roomies.pro.yearly` (must match `ProConfig`)
   - Durations and prices: 1 month at $3.99, 1 year at $24.99 (Apple shows local prices in every storefront)
   - Introductory offer: 7-day free trial
   - Display name and description (shown on the paywall), and a review screenshot of the paywall
   - Optional: a free trial as an introductory offer; the paywall shows it automatically.
8. **Privacy policy.** App Review requires a working privacy policy link for subscriptions. It is published at
   github.com/unforgettableface/limitbar/blob/main/PRIVACY.md and wired into `ProConfig.privacyPolicy`;
   put the same URL in App Store Connect (App Privacy). Terms of Use point to Apple's standard EULA.
9. **Sandbox test.** Users and Access > Sandbox > add a tester. On the iPhone, Settings > Developer > Sandbox
   Apple Account, then buy in a TestFlight or Xcode build.
10. **Submit.** The first subscription must be submitted together with an app version: on the version page, add
    the subscription under In-App Purchases and Subscriptions, then submit for review.

Review notes worth knowing:
- Guideline 3.1.1: unlocking features inside an iOS app must use in-app purchase. That's what this does.
- Guideline 3.1.2(a): an auto-renewing subscription must give ongoing value. Ongoing sync of every provider
  qualifies; say so in the review notes if asked.
- A free tier that works (3 providers) plus a paid unlock is a standard freemium model Apple accepts.
- The paywall shows price, period, renewal terms, Restore, Terms and Privacy, which review checks for.

## Part 3: The free Mac app as a direct download (Developer ID + notarization)

The menu bar app is built by `scripts/build-app.sh`, which ad-hoc signs it. Ad-hoc signed apps downloaded from
the web are blocked by Gatekeeper, so before you post it:

1. **Bundle ID.** `scripts/build-app.sh` still uses dancik's `io.github.dancik.limitbar`. Change it to one under
   your own prefix (for example `<your prefix>.mac`) so updates and permissions are tied to you.
2. **Certificate.** Xcode > Settings > Accounts > your team > Manage Certificates > + > Developer ID Application.
3. **Sign with the hardened runtime:**
   `codesign --force --deep --options runtime --timestamp --sign "Developer ID Application: <Your Name> (<TEAMID>)" LimitBar.app`
4. **Notarize:** zip it (`ditto -c -k --keepParent LimitBar.app Roomies.zip`), store credentials once with
   `xcrun notarytool store-credentials roomies --apple-id <you> --team-id <TEAMID>` (uses an app-specific
   password), then `xcrun notarytool submit Roomies.zip --keychain-profile roomies --wait`.
5. **Staple:** `xcrun stapler staple LimitBar.app`, then zip or put it in a .dmg and upload it to your site or a
   GitHub release on your fork.
6. Keep `LICENSE` in the download (or rely on the in-app Acknowledgements screen).

## Outside the US

Nothing changes: in-app purchase works in every App Store storefront, so the same build sells worldwide.
No external purchase links are used anywhere.
