# yourglobal_purchases

Sell subscriptions and other in-app purchases in your Flutter app.

You design the paywall, the screen that offers your plans, in the
[yourglobal.store](https://yourglobal.store/app-backend) dashboard. This package draws it in your
app. You can change it later without an app update.

![The same paywall in light and in dark: a title, three benefits, a monthly plan of €2.99, a yearly plan of €29.99 with "Save 16%", and the button Continue.](doc/paywall.webp)

- **It draws the paywall you designed**, in light and dark, on phones and tablets, in the languages
  you wrote. The prices come from the app store, in the user's own currency.
- **It sells subscriptions, passes and packs.** A pass gives a plan for a number of days. A pack is
  used up, like ten scans. The user can buy both again.
- **It knows what each user has paid for.** Your backend checks every purchase with the app store and
  signs the answer. The app keeps that answer, so it works offline too, for 30 days at most.
- **It keeps a paid purchase on the phone** until your backend has confirmed it, also when the app
  stops halfway.
- **It has the screens around it**: a failed payment, the end of a trial, restore, cancel.
- **You can test it without an app store.** A simulated store and backend are included.

## Try it

```sh
git clone https://github.com/yourglobal-store/yg-flutter-sdk
cd yg-flutter-sdk/packages/yourglobal_purchases/example
flutter run -d chrome
```

In this small app three plants are free, and the fourth needs a plan. The store and the backend are
simulated, so you need no account.

## Add it to your app

### 1. Set up what you sell

In the yourglobal.store dashboard, make an app with the template **Subscription app**. Then:

- In App Store Connect and the Google Play Console, make your subscriptions. Put the keys of the app
  stores in the dashboard, so that your backend can check purchases, renewals and refunds.
- Under **Paywalls**, choose a design, make it yours and publish it. The addresses of your terms and
  your privacy policy are part of it.
- In your backend's file, `backend.yaml`, say what you sell and where. A *placement* is a place in your
  app that opens a paywall. Your app asks for it by name, and the file says which paywall and which
  plans it gets:

```yaml
settings:
  sign_in: { anonymous: true } # your users need no account to buy
  plan: plus
  subscriptions: # your product ids in the app stores
    plus_month: { apple: plus.month, google: plus_month, period: P1M }
    plus_year: { apple: plus.year, google: plus_year, period: P1Y }
placements:
  add_plant:
    offering: standard
offerings:
  standard:
    paywall: windowsill_plus
    packages:
      - id: month
        purchase: plus_month
      - id: year
        purchase: plus_year
```

### 2. Add the packages

Put both packages in your `pubspec.yaml`:

```yaml
dependencies:
  yourglobal_app:
    git:
      url: https://github.com/yourglobal-store/yg-flutter-sdk
      path: packages/yourglobal_app
  yourglobal_purchases:
    git:
      url: https://github.com/yourglobal-store/yg-flutter-sdk
      path: packages/yourglobal_purchases
```

Then add the package that keeps the sign-in on the phone. This fetches all three:

```sh
flutter pub add flutter_secure_storage
```

For iPhone and Mac, also add the capability **In-App Purchase** to your app in Xcode.

### 3. Write your app's public keys into your code

With these the app checks the signature of every answer. They are public, so they may be in your code,
and the app never fetches them. Our command line tool writes them. [Install it](https://yourglobal.store/cli),
and then:

```sh
yg login --apps
yg export --store <store-id> blueprint
yg app client blueprint --app windowsill --handle <handle> --lang dart --out lib
```

The dashboard shows the first two commands with your store's id in them. For the last one, open your app
in the dashboard and press **Connect**: the address there ends in `/v1/apps/<handle>/windowsill`.

This makes `lib/windowsill_client.dart`, with `kAppHandle`, `kAppSku` and `kEntitlementKeys`. After a
change in the dashboard, run the last two commands again.

### 4. Make the session

<!-- check: file -->
```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

import 'windowsill_client.dart';

/// Keeps the user's sign-in, and the purchases that are not confirmed yet. So do not clear it when a
/// user signs out.
class SecureStorage implements AppStorage {
  const SecureStorage();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => _storage.write(key: key, value: value);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const storage = SecureStorage();
  final backend = AppBackend(
    handle: kAppHandle,
    app: kAppSku,
    storage: storage,
    entitlementKeys: kEntitlementKeys,
  );
  final session = PurchaseSession(
    backend: backend,
    gateway: gatewayForThisPlatform(), // the App Store or Google Play
    storage: storage,
    appName: 'Windowsill',
    planName: 'Plus',
    // Called when a user wants to buy and is not signed in. An app with accounts opens its sign-in
    // here, and answers whether the user signed in.
    onSignInRequested: () async {
      await backend.signInAnonymously();
      return true;
    },
  );

  // What the phone kept, without the network, so the first screen knows the user's plan.
  await session.load();
  runApp(MyApp(session: session));

  // Asks the app store and your backend, now and each time the user comes back to the app. Do this at
  // every start: Google Play hands over unfinished purchases then. It does not throw.
  session.start();
}
```

### 5. Open the paywall

Open it when the user asks for something the plan gives. When the user has the plan already, it opens
nothing and `unlocked` is true.

```dart
final outcome = await presentPaywallIfNeeded(
  context,
  session: session,
  placement: 'add_plant',
  plan: 'plus',
);
if (outcome.unlocked) {
  // The user has Plus: add the plant.
}
```

`outcome` says how it ended: `PaywallBought`, `PaywallRestored`, `PaywallWaiting` (paid, and not
confirmed yet), `PaywallClosed` or `PaywallNotShown`, with the reason.

### 6. Unlock it

`session.view` says what the user may use now, and tells your widgets when that changes.

```dart
ValueListenableBuilder<EntitlementView>(
  valueListenable: session.view,
  builder: (context, view, _) => Text(view.isActive('plus') ? 'Plus is on' : '3 plants are free'),
);
```

What your own server delivers, such as files or data, must be checked on your server: a user can
change an app.

## More for your paywall

`presentPaywall` and `presentPaywallIfNeeded` take these too:

| Parameter | What it does |
|---|---|
| `values: {'plants': 14}` | Fills `{{values.plants}}` in the words of your paywall: "Keep all 14 plants". The values stay on the phone. |
| `appParts: {'garden': (context) => MyGarden()}` | Draws a widget of your own inside the paywall. In the dashboard, add **Part of your app** and give it the same name. |
| `askedFor: false` | For a paywall that your app opens by itself, for example after a launch. The limit you set on the placement counts then, and nothing opens within a day of a paywall that the user closed. |
| `style: PaywallStyle.sheet` | Opens it as a sheet over your screen. A phone gets a full screen without it, a tablet a dialog. |
| `videoPlayer: (context, url) => MyPlayer(url)` | Plays the paywall's film inside the paywall, with the player your app has. Without it the film opens in the browser. |

- **A paywall in a page.** `PaywallSlot(session: session, placement: 'settings', plan: 'plus', child: ...)` is a
  widget: it draws the paywall in your page, and `child` once the user has the plan.
- **A second offer.** In the dashboard a placement can name one offering for a user who closes the first.
  It opens once on each phone.
- **Is there something to show?** `session.wouldShow('add_plant', plan: 'plus')` answers without opening
  anything, for a lock or a badge.
- **Rules about your app's version.** Give the session `appVersion: '2.4.0'`, and a rule in the dashboard can
  ask for it.
- **Your own analytics.** Give the session `onEvent`:

```dart
void track(PaywallEvent event) {
  // event.name is 'paywall_shown', 'purchase_started', 'purchased' and so on. event.properties has the
  // placement, the package, the price and the currency. It never has a proof of purchase, and
  // nothing about who the user is.
  debugPrint('${event.name} ${event.properties}');
}
```

## Who is buying

| Your app | What to call | In `backend.yaml`, under `settings.sign_in` |
|---|---|---|
| has no accounts | `backend.signInAnonymously()` | `anonymous: true` |
| signs in with us | `startEmailSignIn` and `verifyEmailCode`, `signInWithGoogle`, `signInWithApple` | `email: true`, `google_client_ids`, `apple_client_ids` |
| has its own accounts | `signInWithSignedId`, or `signInWithOidc` for an OpenID provider such as Firebase | `signed_ids: true`, or `oidc` |

When a user signs in anywhere else than in `onSignInRequested`, call `session.onSignedIn()`. What an
anonymous user saved and bought moves to the account they sign in to.

Do you have subscribers already? Put the product ids they have in `backend.yaml`. The first time they
open the new version of your app, call `session.restore()`. It asks the app store what they have, and
your backend checks it.

## The screens around it

| Widget or call | What it does |
|---|---|
| `PlanBanner(session)` | Says that a payment failed, a trial or a pass ends, the price goes up or a plan has ended, with the button that helps. Otherwise it draws nothing. |
| `AccountCenter(session: session)` | The user's plans, with cancel, update payment, restore and change of plan. With `showRedeemCode: true` also a button for the app store's codes, with `showBalances: true` the user's coins, and with `actions` your own buttons. |
| `session.restore()` | Asks the app store what this user bought before. Apple requires a button for it; the paywall and `AccountCenter` have one. |
| `session.changePlan('year')` | Moves a running subscription to another package. |
| `session.redeemCode()` | Opens the app store's own place to redeem a code. |
| `confirmDeleteAccount(context, session)` | Before an account is deleted: says that the app store keeps charging until the user cancels there. |

You write the words of your paywall, in every language you like. The words of these widgets are ours,
and so are a few lines in the paywall, such as "€29.99 a year. Renews every year until you cancel." They
come in Chinese (simplified), Czech, Danish, Dutch, English, Finnish, French, German, Italian, Japanese,
Korean, Norwegian, Polish, Portuguese, Spanish, Swedish and Turkish. In any other language they are in English.
`PaywallLanguages.add` adds a language, or changes our words.

To build your own screens, read `session.status`. It is a sealed class, so `switch` covers every case:
idle, buying, waiting for the payment, checking, done, refused, failed.

## Test

`package:yourglobal_purchases/testing.dart` has a simulated store and backend. It signs its answers as
your real backend does, so the real checks run in your tests.

<!-- check: test -->
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/testing.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

void main() {
  test('a purchase unlocks Plus', () async {
    final server = FakeBackendServer()
      ..setPlacement(
        'add_plant',
        packages: [FakeBackendServer.package('month', 'plus_month', apple: 'plus.month', plan: 'plus')],
      );
    final store = FakeStoreGateway(
      kind: StoreKind.appStore,
      products: [FakeStoreGateway.product('plus.month', price: '€2.99')],
    )..onBuy = (product, user) => [FakeStoreGateway.purchase(product.id, accountId: user)];
    final storage = MemoryStorage();
    final session = PurchaseSession(
      backend: await server.backend(storage),
      gateway: store,
      storage: storage,
      appName: 'Windowsill',
      planName: 'Plus',
      clock: server.now,
    );

    await session.start();
    await session.buy();
    await pumpEventQueue();

    expect(session.view.value.isActive('plus'), isTrue);
    expect(store.finished, hasLength(1)); // the store is told only after the backend said yes
  });
}
```

In a real build, on a real phone, you can buy without an app store and without money. Name yourself as a
tester in the dashboard, and give the session a gateway that sells to testers in our test store:

```dart
var isTester = false;
final gateway = TesterAwareGateway(real: gatewayForThisPlatform(), isTester: () => isTester);

// After you signed in:
isTester = (await backend.me())['tester'] == true;
await session.retry(); // reads the products again
```

## What you need

You need Flutter 3.44 or later.

| Your app runs on | It sells |
|---|---|
| iPhone, iPad | from iOS 15, through the App Store |
| Mac | from macOS 12, through the Mac App Store |
| Android | on every version your Flutter supports, through Google Play |
| Web, Windows, Linux | nothing: there is no app store. The simulated store and the test store do work there. |

Flutter 3.50 and later make new apps with `package:material_ui`. Older apps use
`package:flutter/material.dart`. It works in both.

## Good to know

This is version 0.x, so a new version can change the API.

The package is free. What the backend costs is on
[yourglobal.store/app-backend](https://yourglobal.store/app-backend).

Something wrong? Open an [issue](https://github.com/yourglobal-store/yg-flutter-sdk/issues). A question about
your store or your account? [Write to us](https://yourglobal.store/contact).
