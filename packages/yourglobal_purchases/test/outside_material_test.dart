// What the package draws in an app that has no theme and no words of package:flutter/material.dart,
// as an app made with package:material_ui (the default since Flutter 3.50) has not. The app here is
// a WidgetsApp that hands down what such an app does: the icon colour, the cursor colour (the app's
// main colour) and a text style.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/testing.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

const _green = Color(0xFF2E5A3C);
final _now = DateTime.utc(2026, 12, 28, 12);

Future<PurchaseSession> _session({bool plus = false}) async {
  final server = FakeBackendServer(clock: () => _now)
    ..setPlacement(
      'add_plant',
      selected: 'month',
      packages: [
        FakeBackendServer.package('month', 'plus_month', google: 'plus:monthly', plan: 'plus'),
      ],
    );
  if (plus) {
    server.setPlan('plus', state: 'grace', until: DateTime.utc(2027, 1, 5), store: 'google');
  }
  final storage = FakeStorage();
  final session = PurchaseSession(
    backend: await server.backend(storage, clock: () => _now),
    gateway: FakeStoreGateway(
      kind: StoreKind.play,
      products: [FakeStoreGateway.product('plus:monthly', price: '€2.99', rawPrice: 2.99)],
    ),
    storage: storage,
    appName: 'Windowsill',
    planName: 'Plus',
    clock: () => _now,
  );
  await session.start();
  return session;
}

Future<void> _pump(
  WidgetTester tester, {
  required bool dark,
  required Size size,
  required Locale locale,
  required WidgetBuilder home,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final ink = dark ? const Color(0xFFFFFFFF) : const Color(0xDD000000);
  await tester.pumpWidget(
    WidgetsApp(
      color: _green,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('nl')],
      pageRouteBuilder: <T>(settings, builder) =>
          PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
      builder: (context, child) => IconTheme(
        data: IconThemeData(color: ink),
        child: DefaultSelectionStyle(cursorColor: _green, child: child!),
      ),
      home: Builder(
        builder: (context) => DefaultTextStyle(
          style: TextStyle(color: ink, fontFamily: 'Inter'),
          child: Builder(builder: home),
        ),
      ),
    ),
  );
}

/// The style [words] are drawn in.
TextStyle _style(WidgetTester tester, Finder words) => tester
    .widget<RichText>(find.descendant(of: words, matching: find.byType(RichText)).first)
    .text
    .style!;

void main() {
  for (final (screen, size) in [
    ('phone', const Size(390, 844)),
    ('tablet', const Size(820, 1180)),
  ]) {
    for (final dark in [false, true]) {
      for (final locale in const [Locale('en'), Locale('nl')]) {
        final tag = '$screen, ${dark ? 'dark' : 'light'}, ${locale.languageCode}';

        testWidgets('the paywall opens, in the brightness and the font of the app ($tag)', (
          tester,
        ) async {
          final session = (await tester.runAsync(_session))!;
          addTearDown(session.dispose);
          await _pump(
            tester,
            dark: dark,
            size: size,
            locale: locale,
            home: (context) {
              return GestureDetector(
                onTap: () => presentPaywall(context, session: session, placement: 'add_plant'),
                child: const Text('open'),
              );
            },
          );
          await tester.tap(find.text('open'));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final price = find.textContaining('€2.99').first;
          expect(price, findsOneWidget);
          expect(
            ThemeData.estimateBrightnessForColor(_style(tester, price).color!),
            dark ? Brightness.light : Brightness.dark,
          );
          expect(_style(tester, price).fontFamily, 'Inter');
        });

        testWidgets('the dialog before an account is deleted opens and answers ($tag)', (
          tester,
        ) async {
          final session = (await tester.runAsync(() => _session(plus: true)))!;
          addTearDown(session.dispose);
          bool? answer;
          await _pump(
            tester,
            dark: dark,
            size: size,
            locale: locale,
            home: (context) {
              return GestureDetector(
                onTap: () async => answer = await confirmDeleteAccount(context, session),
                child: const Text('open'),
              );
            },
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final go = find.byType(FilledButton);
          expect(
            Theme.of(tester.element(go)).colorScheme.primary,
            _green,
            reason: "the app's main colour",
          );
          await tester.tap(go);
          await tester.pumpAndSettle();
          expect(answer, isTrue);
        });
      }
    }
  }

  for (final dark in [false, true]) {
    testWidgets('the banner and the account center are readable (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      final session = (await tester.runAsync(() => _session(plus: true)))!;
      addTearDown(session.dispose);
      await _pump(
        tester,
        dark: dark,
        size: const Size(390, 844),
        locale: const Locale('en'),
        home: (context) {
          return Column(
            children: [
              PlanBanner(session),
              StoreKeepsChargingNotice(session: session),
              Expanded(child: AccountCenter(session: session)),
            ],
          );
        },
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = find
          .descendant(of: find.byType(AccountCenter), matching: find.byType(Text))
          .first;
      expect(
        ThemeData.estimateBrightnessForColor(_style(tester, title).color!),
        dark ? Brightness.light : Brightness.dark,
        reason: 'light words on a dark app',
      );
    });
  }

  testWidgets('an app made with package:flutter/material.dart keeps its own theme', (tester) async {
    final session = (await tester.runAsync(() => _session(plus: true)))!;
    addTearDown(session.dispose);
    final theme = ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange));
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: PlanBanner(session)),
      ),
    );
    expect(
      Theme.of(tester.element(find.byType(Card))).colorScheme.primary,
      theme.colorScheme.primary,
    );
  });
}
