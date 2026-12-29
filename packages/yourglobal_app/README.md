# yourglobal_app

Connect your Dart or Flutter app to its [yourglobal.store](https://yourglobal.store/app-backend)
backend.

Your backend is one file, `backend.yaml`. It says how your users sign in, what your app stores for
each of them, which jobs run and what you sell. We run it. This package makes the calls, and keeps the
user signed in.

```dart
final backend = AppBackend(handle: 'your-store', app: 'reminders', storage: MemoryStorage());

await backend.startEmailSignIn('ada@example.com'); // sends a code of six digits
await backend.verifyEmailCode('ada@example.com', code);

final reminders = backend.state('reminders', StateOwner.user);
await reminders.put('milk', {'title': 'Buy milk', 'due': '2027-01-04T09:00:00Z'});
final page = await reminders.list();
```

Do you want to sell a subscription in your app? Use
[yourglobal_purchases](../yourglobal_purchases), which has the paywall and the
app stores, and builds on this package.

## Start

1. **Make a backend.** [The guide](https://yourglobal.store/app-backend-guide) takes you from an empty
   app to a scheduled job, step by step.
2. **Add the package** to your `pubspec.yaml`, and run `flutter pub get` or `dart pub get`:

   ```yaml
   dependencies:
     yourglobal_app:
       git:
         url: https://github.com/yourglobal-store/yg-flutter-sdk
         path: packages/yourglobal_app
   ```

3. **Fill in the two names.** In the dashboard, open your app and press **Connect**. The address there
   is `https://api.yourglobal.store/v1/apps/<handle>/<app>`.

The [example](example/main.dart) is a whole program that you can run against the backend that the guide
makes.

## Keep the user signed in

`MemoryStorage` forgets everything when your app stops. Before you ship, give the package a place that
lasts. With [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage):

```dart
class SecureStorage implements AppStorage {
  const SecureStorage();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) => _storage.write(key: key, value: value);
}
```

The package renews the user's tokens itself. When a sign-in has really ended, `backend.session` is null
and a call that needs the user throws an error with `status` 401. Then open your sign-in again.

## Sign in

| Your users | What to call |
|---|---|
| get a code by email | `startEmailSignIn`, then `verifyEmailCode` |
| have a Google or Apple account | `signInWithGoogle` or `signInWithApple`, with the ID token that your sign-in plugin gives |
| have an account with you | `signInWithSignedId`: your own server signs the user's id |
| sign in with another OpenID provider | `signInWithOidc` |
| need no account | `signInAnonymously`. When they sign in later, what they saved and bought moves to that account. Where both have a value for the same key, the account keeps its own. |

Your `backend.yaml` says which of these your app allows. `me`, `exportAccount` and `deleteAccount` read,
export and delete the user's account.

For an address outside gmail.com, the first `signInWithGoogle` can be refused with `email_code_needed`,
because Google does not know who has that address today. Mail a code to it with `startEmailSignIn`, and
call `signInWithGoogle(idToken, code: code)` with the same token. After that, the token alone is enough.

## Save data

A collection under `state` in `backend.yaml` is ready to use as soon as you publish. It belongs to the
user (`StateOwner.user`) or to this copy of the app (`StateOwner.install`), which needs no sign-in.

```dart
final notes = backend.state('notes', StateOwner.user);
await notes.put('1', {'text': 'Water the fern'});
final note = await notes.get('1'); // null when there is none
await notes.delete('1');
```

## Run a job

An endpoint in `backend.yaml` starts a job. It answers at once, and you can wait for the result.

```dart
final job = await backend.startJob('make', {'prompt': 'a cat'});
final done = await backend.waitForJob(job.id);
if (done.succeeded) {
  final url = done.outputs.first['url'];
}
```

## Send a push

Pushes go through Firebase, on an iPhone too. Upload the key of your Firebase project in the dashboard,
and give the backend the token that Firebase gives your app. The jobs in `backend.yaml` can then send to
the user. [The guide](https://yourglobal.store/app-backend-guide#phone) has the steps.

```dart
await backend.registerDevice('android', token); // or 'ios'
```

## Names from your own file

Our command line tool turns the collections, jobs and values of your `backend.yaml` into a Dart class.
[Install it](https://yourglobal.store/cli), and then:

```sh
yg login --apps
yg export --store <store-id> blueprint
yg app client blueprint --app reminders --handle <handle> --lang dart --out lib
```

You then write the names themselves, instead of texts such as `'reminders'`:

<!-- check: skip -->
```dart
final app = RemindersClient(handle: kAppHandle, storage: const SecureStorage());
await app.reminders.put('milk', {'title': 'Buy milk', 'due': '2027-01-04T09:00:00Z'});
```

After a change in the dashboard, run the last two commands again. Code that uses a name you removed then
no longer compiles.

## Errors

A refused call throws a `YourGlobalAppError`. Its `code`, such as `app_code_invalid`, says what
happened. `message` is for you, not for your users.

## An online shop in your app

yourglobal.store also runs online shops. If yours is one of them, `YourGlobalApp` tells the shop what a
customer looks at in your app and puts in the cart. The shop then uses that for its cart reminders,
suggestions and reports, as it does for visits to its website.

```dart
final shop = YourGlobalApp(handle: 'your-store', app: 'shop-app', storage: storage);
shop.enabled = customerAgreed; // off: no visitor is made, and nothing is sent
await shop.start();

shop.viewItem('TEE-1', valueMinor: 2500, currency: 'EUR');
shop.addToCart([CartLine('TEE-1', 1, unitMinor: 2500)]);
shop.openedLink(link); // a link from one of the shop's messages says who the customer is
```

It sends no email address or phone number. Events go in batches, and wait on the phone while there is no
network.

## Good to know

This is version 0.x, so a new version can change the API. It needs Dart 3.10 or later, and it runs on
phones, desktops and the web. The package is free. What the backend costs is on
[yourglobal.store/app-backend](https://yourglobal.store/app-backend).

Something wrong? Open an [issue](https://github.com/yourglobal-store/yg-flutter-sdk/issues). A question about
your store or your account? [Write to us](https://yourglobal.store/contact).
