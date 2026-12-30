## 0.6.0

- `Placement` has `onClose` (a second offering, for a user who closes the first) and `limit`. `OfferingPackage` has
  `uses`, `consumable`, `appleOffer`, `belongsToUser` and `boughtAgain`.
- `offerings` takes `schema`, the newest version of a paywall that your app can draw.
- `verifyPurchase` takes `viewId`, the paywall a purchase came from, and takes a pack that a tester buys in our test
  store.

## 0.5.2

- The packages are now at `https://github.com/yourglobal-store/yg-flutter-sdk`. For this package alone, the old address
  still works. If you also use `yourglobal_purchases`, give both packages the new address in your `pubspec.yaml`.

## 0.5.1

- Storage that cannot be read at the start is read again at the next call. That happens when a push starts the app on
  an iPhone that is still locked.
- `YourGlobalApp` sends nothing until it has read whether the user switched it off.

## 0.5.0

First public release.

- `AppBackend`: sign-in, data for each user, jobs, push, purchases and what a user may use.
- `YourGlobalApp`: tells an online shop what a customer does in its app.
