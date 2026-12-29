// presentPaywall and presentPaywallIfNeeded over a session with the fake store and the fake
// backend.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/yourglobal_purchases.dart';

import 'session/rig.dart';

/// Waits for [done], for at most three seconds. What the session awaits runs on the real clock, what
/// the view draws on the test's, so each round gives both a turn.
Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

/// Lets the last calls to the backend finish, so that no timeout of theirs outlives the test.
Future<void> finishCalls(WidgetTester tester) async {
  var rounds = 0;
  await pumpUntil(tester, () => rounds++ == 5);
}

void main() {
  paywallChoice();
  testWidgets(
    'presentPaywall draws the built-in paywall when the placement names none, with the store\'s own price, and tells one view',
    (tester) async {
      final rig = await tester.runAsync(() => Rig.make()) as Rig;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => presentPaywall(c, session: rig.session, placement: 'settings'),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(PaywallView), findsOneWidget);
      expect(find.textContaining('€4,99'), findsWidgets);
      final views = rig.server.calls.where((c) => c.path == 'paywall-views').toList();
      expect(views.map((c) => c.body['event']), [
        'shown',
      ], reason: 'a view is told once it is shown');
      expect(
        views.single.body['hash'],
        '',
        reason: 'the built-in paywall is a view too, with no paywall and no hash',
      );
      expect(views.single.body['view_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(views.single.body.containsKey('experiment'), isFalse);
      expect(views.single.body.containsKey('arm'), isFalse);
    },
  );

  testWidgets('a picture of the paywall is fetched from the store, or comes from the app', (
    tester,
  ) async {
    final server = FakeBackendServer()
      ..paywalls['hash-with-a-picture'] = {
        'schema': 1,
        'default_locale': 'en',
        'words': {
          'en': {'photo': 'Three plants'},
        },
        'steps': [
          {
            'id': 'main',
            'body': [
              {'type': 'image', 'asset': '/assets/ab12/800', 'alt': 'photo'},
            ],
          },
        ],
      }
      ..setPlacement(
        'settings',
        paywall: 'hash-with-a-picture',
        packages: [FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month')],
      );
    final rig = await tester.runAsync(() => Rig.make(server: server)) as Rig;
    ImageProvider Function(String, {required bool dark})? own;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () =>
                presentPaywall(c, session: rig.session, placement: 'settings', assetImage: own),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<ImageProvider> picture() async {
      await tester.tap(find.text('open'));
      await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image)).image;
      Navigator.of(tester.element(find.byType(PaywallView))).pop();
      await tester.pumpAndSettle();
      await finishCalls(tester);
      return image;
    }

    expect(await picture(), const NetworkImage('https://shop.yourglobal.store/assets/ab12/800'));
    own = (asset, {required dark}) => AssetImage('mine$asset');
    expect(await picture(), const AssetImage('mine/assets/ab12/800'));
  });

  testWidgets('buying from the paywall: it says the plan by its own name, then closes by itself', (
    tester,
  ) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    rig.store.onBuy = (product, accountId) => [
      FakeStoreGateway.purchase(product.id, accountId: accountId, store: rig.store.kind),
    ];
    bool? shown;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => shown = await presentPaywallIfNeeded(
              c,
              session: rig.session,
              placement: 'settings',
              plan: 'plus',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, () => rig.session.status is PurchaseEntitled);
    await tester.pump();
    // `plus` is the plan's name in the manifest, `Plus` the one the app gave the session.
    expect(find.text('You have Plus'), findsOneWidget);
    await pumpUntil(tester, () => shown != null);
    await tester.pumpAndSettle();
    expect(shown, isTrue);
    expect(find.byType(PaywallView), findsNothing);
    expect(rig.session.view.value.isActive('plus'), isTrue);
    await finishCalls(tester);
  });

  testWidgets('the session looks again when the user comes back to the app', (tester) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    int asked() => rig.server.to('GET', 'me/entitlements').length;
    Future<void> comeBack() async {
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await finishCalls(tester);
    }

    final before = asked();
    await comeBack();
    expect(asked(), before, reason: 'a moment ago is soon enough');
    rig.clock.now = rig.clock.now.add(const Duration(minutes: 2));
    await comeBack();
    expect(asked(), before + 1);
    rig.session.dispose();
    rig.clock.now = rig.clock.now.add(const Duration(minutes: 2));
    await comeBack();
    expect(asked(), before + 1, reason: 'a session that is done with does not look');
  });

  testWidgets('presentPaywallIfNeeded shows nothing to a user who already holds the plan', (
    tester,
  ) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    rig.server.setPlan('plus', until: DateTime.utc(2027, 1, 20));
    await tester.runAsync(() => rig.session.refreshEntitlements());
    bool? shown;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => shown = await presentPaywallIfNeeded(
              c,
              session: rig.session,
              placement: 'settings',
              plan: 'plus',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(shown, isFalse);
    expect(find.byType(PaywallView), findsNothing);
  });

  testWidgets('presentPaywallIfNeeded shows it to a user who does not, and returns true', (
    tester,
  ) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    bool? shown;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => shown = await presentPaywallIfNeeded(
              c,
              session: rig.session,
              placement: 'settings',
              plan: 'plus',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PaywallView), findsOneWidget);
    expect(shown, isNull, reason: 'completes when the paywall is closed');
  });
}

void paywallChoice() {
  const doc = {
    'schema': 1,
    'default_locale': 'en',
    'words': {
      'en': {'t': 'Hi'},
    },
    'theme': {},
    'steps': [],
  };

  test(
    'a paywall switched off is not drawn from a copy kept before; the copy is for when there is no answer at all',
    () async {
      final rig = await Rig.make();
      rig.server.paywalls['hash-one-hash-one'] = doc;
      rig.server.setPlacement(
        'settings',
        paywall: 'hash-one-hash-one',
        selected: 'month',
        packages: [
          FakeBackendServer.package(
            'month',
            'plus_month',
            google: 'plus:monthly',
            apple: 'app.plus.month',
            plan: 'plus',
          ),
        ],
      );
      await rig.session.onSignedIn();
      expect(
        await rig.session.paywallDocument('settings'),
        isNotNull,
        reason: 'a published paywall is fetched and kept',
      );

      // The merchant switches it off: the answer names none. The built-in paywall is drawn, not the
      // copy kept.
      rig.server.setPlacement(
        'settings',
        selected: 'month',
        packages: [
          FakeBackendServer.package(
            'month',
            'plus_month',
            google: 'plus:monthly',
            apple: 'app.plus.month',
            plan: 'plus',
          ),
        ],
      );
      await rig.session.onSignedIn();
      expect(await rig.session.paywallDocument('settings'), isNull);
    },
  );
}
