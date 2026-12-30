## 0.3.0

**Change your code:** `presentPaywall` and `presentPaywallIfNeeded` now answer how the paywall ended. The second one
answered `true` when it had opened.

```dart
// before
final opened = await presentPaywallIfNeeded(context, session: session, placement: 'export', plan: 'plus');

// now
final outcome = await presentPaywallIfNeeded(context, session: session, placement: 'export', plan: 'plus');
if (outcome.unlocked) export();   // the user has the plan
if (outcome.shown) { /* what `opened` was */ }
```

Fixed:

- A pass or a pack can be bought again on Android. Google Play refused the second one.
- A one-time purchase that your backend confirmed after a restart of the app is now confirmed to Google Play too. Google
  gives the money back for a purchase that is not confirmed in three days.
- A pack bought on a paywall is delivered, and it needs no sign-in.
- A user who signs in on the paywall and turns out to have the plan is not asked to pay again.
- Offers in the Play Console with the tag `yg-by-name` are only shown on a package that names them. Google Play lists
  offers that are meant for some users to everybody.
- Rules about the app's version work, when you give the session `appVersion`.
- A tester can buy passes and packs in our test store, also in an app that is on Google Play alone.

New:

- The line under the button of a free trial says until which day the user can cancel, and where.
- The fixed words come in 17 languages, and `PaywallLanguages.add` adds one or changes our words.
- `values`, `appParts`, `askedFor`, `style` and `videoPlayer` for the two functions above, and `PaywallSlot` for a paywall
  in a page.
- `onEvent` on the session, for your own analytics.
- `session.wouldShow` says whether a paywall would open.
- One second offer for a user who closes the paywall, and a limit for paywalls that your app opens by itself. You set both
  in the dashboard. If your app uses them, `yg app client` needs `yg` 0.4.0 or newer.
- `PlanBanner` says that a pass is about to end, with a button to buy it again.
- `AccountCenter` can have a button for the app store's codes, the user's coins, and your own buttons.
- On an iPhone, a price for users who come back, for a package that names it.
- The first paywall opens without waiting for its document and pictures. They are fetched when the session starts.

## 0.2.4

- The packages are now at `https://github.com/yourglobal-store/yg-flutter-sdk`. When you update, change the address of
  both packages in your `pubspec.yaml`. With the old address, the update ends with "version solving failed".

## 0.2.3

- `AccountCenter` no longer says "You have no plan" to a signed-in user while the backend has not answered. It says that
  it is checking, and offers "Try again" when the backend cannot be reached. `PurchaseSession.checkingPlan` tells your
  own screens the same.

## 0.2.2

- Cancel and Update payment open the store where the plan was bought. A plan from Google Play opened Apple's list on an
  iPhone, where it is not.

## 0.2.1

- When the storage cannot be read at the start, your app opens as usual, and the session reads it when the user comes to
  the app. Purchases that your backend has not confirmed yet are kept.
- `flush()` before `start()` starts the session.

## 0.2.0

First public release.

- The paywall you design in the dashboard, drawn in your app.
- Purchases in the App Store and Google Play, and a test store without money.
- Widgets for a failed payment, the end of a trial, restore, cancel and deleting an account.
- A simulated store and backend for your tests.
