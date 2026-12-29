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
