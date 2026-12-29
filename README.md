# yourglobal.store for Flutter

Two packages that connect your Flutter app to its [yourglobal.store](https://yourglobal.store/app-backend)
backend.

| Package | What it does |
|---|---|
| [yourglobal_app](packages/yourglobal_app) | Signs your users in, stores their data, runs jobs and sends pushes. Pure Dart. |
| [yourglobal_purchases](packages/yourglobal_purchases) | Sells subscriptions, with a paywall that you design in the dashboard and change without an app update. |

![The same paywall in light and in dark, drawn by yourglobal_purchases.](packages/yourglobal_purchases/doc/paywall.webp)

## Start

- **Sell a subscription:** follow the steps in [yourglobal_purchases](packages/yourglobal_purchases#add-it-to-your-app).
- **Use your backend:** follow the steps in [yourglobal_app](packages/yourglobal_app#start).
- **See it run first:** this small app sells a plan with a simulated store, so you need no account.

```sh
git clone https://github.com/yourglobal-store/yg-flutter-sdk
cd yg-flutter-sdk/packages/yourglobal_purchases/example
flutter run -d chrome
```

You do not have a backend yet? [Make one](https://yourglobal.store/app-backend). You describe it in one file:
how users sign in, what is stored, what runs on a schedule, what you sell. There is no server code to write.

## Work on the packages

```sh
flutter pub get                                       # in this folder, once for all of it
(cd packages/yourglobal_app && dart test)
(cd packages/yourglobal_purchases && flutter test)
```

Something wrong, or something missing? Open an [issue](https://github.com/yourglobal-store/yg-flutter-sdk/issues).
Did you find a security problem? [Write to us](https://yourglobal.store/contact) instead.

The license is [BSD 3-Clause](LICENSE), the same as Flutter's.
