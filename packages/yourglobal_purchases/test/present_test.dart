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
    PaywallOutcome? shown;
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
    expect(shown, isA<PaywallBought>().having((o) => o.package.id, 'package', 'month'));
    expect(shown!.unlocked, isTrue);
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
    PaywallOutcome? shown;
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
    expect(
      shown,
      isA<PaywallNotShown>().having(
        (o) => o.reason,
        'reason',
        PaywallNotShownReason.alreadyHasPlan,
      ),
    );
    expect(shown!.unlocked, isTrue, reason: 'what they asked for is theirs');
    expect(find.byType(PaywallView), findsNothing);
  });

  testWidgets('presentPaywallIfNeeded shows it to a user who does not', (tester) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    PaywallOutcome? shown;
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

  group('a second offer', () {
    Map<String, Object?> half() => FakeBackendServer.secondOffer(
      offering: 'half_price',
      packages: [
        FakeBackendServer.package('year', 'plus_year', apple: 'app.plus.year', plan: 'plus'),
      ],
      selected: 'year',
    );

    Future<Rig> rigWith(WidgetTester tester, {List<PaywallEvent>? events}) async {
      final server = FakeBackendServer()
        ..setPlacement(
          'settings',
          selected: 'month',
          packages: [
            FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month', plan: 'plus'),
          ],
          onClose: half(),
        );
      return await tester.runAsync(() => Rig.make(server: server, onEvent: events?.add)) as Rig;
    }

    Future<PaywallOutcome? Function()> open(WidgetTester tester, Rig rig) async {
      PaywallOutcome? ended;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                ended = null;
                ended = await presentPaywallIfNeeded(
                  c,
                  session: rig.session,
                  placement: 'settings',
                  plan: 'plus',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      return () => ended;
    }

    testWidgets('comes once after a no, and never again on this phone', (tester) async {
      final events = <PaywallEvent>[];
      final rig = await rigWith(tester, events: events);
      final ended = await open(tester, rig);
      expect(find.textContaining('€4,99'), findsWidgets);
      await tester.tap(find.text('Not now'));
      await pumpUntil(tester, () => find.textContaining('€49,99').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(PaywallView), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await pumpUntil(tester, () => ended() != null);
      await tester.pumpAndSettle();
      expect(ended(), isA<PaywallClosed>());
      expect(find.byType(PaywallView), findsNothing, reason: 'never a third');
      expect(events.map((e) => (e.name, e.offering, e.secondOffer)), [
        ('paywall_shown', 'default', false),
        ('paywall_closed', 'default', false),
        ('paywall_shown', 'half_price', true),
        ('paywall_closed', 'half_price', true),
      ]);
      expect(events.map((e) => e.viewId).toSet(), hasLength(2), reason: 'two views, two ids');

      await tester.tap(find.text('open'));
      await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await pumpUntil(tester, () => ended() != null);
      await tester.pumpAndSettle();
      expect(find.byType(PaywallView), findsNothing);
      await finishCalls(tester);
    });

    testWidgets('does not come after a purchase', (tester) async {
      final rig = await rigWith(tester);
      rig.store.onBuy = (p, a) => [FakeStoreGateway.purchase(p.id, accountId: a)];
      final ended = await open(tester, rig);
      await tester.tap(find.text('Continue'));
      await pumpUntil(tester, () => ended() != null);
      expect(ended(), isA<PaywallBought>());
      await tester.pumpAndSettle();
      expect(find.byType(PaywallView), findsNothing);
      await finishCalls(tester);
    });

    testWidgets('does not come to somebody who closed the store\'s sheet', (tester) async {
      final rig = await rigWith(tester);
      rig.store.onBuy = (p, a) => [
        FakeStoreGateway.purchase(p.id, status: StorePurchaseStatus.canceled),
      ];
      final ended = await open(tester, rig);
      await tester.tap(find.text('Continue'));
      await pumpUntil(tester, () => rig.session.status is PurchaseFailed);
      await tester.tap(find.text('Not now'));
      await pumpUntil(tester, () => ended() != null);
      expect(ended(), isA<PaywallClosed>());
      await tester.pumpAndSettle();
      expect(find.byType(PaywallView), findsNothing);
      await finishCalls(tester);
    });
  });

  testWidgets('a paywall the app opens by itself waits a day after a no; one asked for does not', (
    tester,
  ) async {
    final rig = await tester.runAsync(() => Rig.make()) as Rig;
    PaywallOutcome? ended;
    var askedFor = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async {
              ended = null;
              ended = await presentPaywall(
                c,
                session: rig.session,
                placement: 'settings',
                askedFor: askedFor,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> openAndClose() async {
      await tester.tap(find.text('open'));
      await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await pumpUntil(tester, () => ended != null);
      await tester.pumpAndSettle();
    }

    await openAndClose();
    await tester.tap(find.text('open'));
    await pumpUntil(tester, () => ended != null);
    expect(
      ended,
      isA<PaywallNotShown>().having((o) => o.reason, 'reason', PaywallNotShownReason.limitReached),
    );
    askedFor = true;
    await openAndClose();
    expect(ended, isA<PaywallClosed>());
    await finishCalls(tester);
  });

  testWidgets('the values the app gives fill the words, and leave the phone nowhere', (
    tester,
  ) async {
    final server = FakeBackendServer()
      ..paywalls['hash-with-a-value-1'] = {
        'schema': 2,
        'default_locale': 'en',
        'words': {
          'en': {'t': 'Keep all {{values.plants}} plants', 'x': 'Close'},
        },
        'steps': [
          {
            'id': 'main',
            'body': [
              {'type': 'text', 'words': 't'},
              {'type': 'app_part', 'name': 'mine'},
              {'type': 'button', 'words': 'x', 'action': 'close'},
            ],
          },
        ],
      }
      ..setPlacement(
        'settings',
        paywall: 'hash-with-a-value-1',
        values: {'plants': 'your'},
        packages: [FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month')],
      );
    final events = <PaywallEvent>[];
    final rig = await tester.runAsync(() => Rig.make(server: server, onEvent: events.add)) as Rig;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => presentPaywall(
              c,
              session: rig.session,
              placement: 'settings',
              values: {'plants': 14114},
              appParts: {'mine': (_) => const Text('drawn by the app')},
              style: PaywallStyle.sheet,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Keep all 14114 plants'), findsOneWidget);
    expect(find.text('drawn by the app'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await finishCalls(tester);
    expect('${[for (final c in rig.server.calls) c.body]} $events', isNot(contains('14114')));
  });

  testWidgets(
    'PaywallSlot draws a paywall in a page, and what is behind it once the plan is there',
    (tester) async {
      final events = <PaywallEvent>[];
      final outcomes = <PaywallOutcome>[];
      final rig = await tester.runAsync(() => Rig.make(onEvent: events.add)) as Rig;
      rig.store.onBuy = (p, a) => [FakeStoreGateway.purchase(p.id, accountId: a)];
      Widget page({bool there = true}) => MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              const Text('My plants'),
              if (there)
                PaywallSlot(
                  session: rig.session,
                  placement: 'settings',
                  plan: 'plus',
                  onOutcome: outcomes.add,
                  child: const Text('All of them'),
                ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(page());
      await pumpUntil(tester, () => find.byType(PaywallView).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'a list gives no height');
      expect(find.text('All of them'), findsNothing);
      // Out of sight with its page is not a no: the app may still open one by itself.
      await tester.pumpWidget(page(there: false));
      expect(events.map((e) => e.name), ['paywall_shown', 'paywall_closed']);
      expect(rig.session.wouldShow('settings', askedFor: false), isTrue);

      await tester.pumpWidget(page());
      await pumpUntil(tester, () => find.text('Continue').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await pumpUntil(tester, () => outcomes.isNotEmpty);
      await tester.pumpAndSettle();
      expect(outcomes.single, isA<PaywallBought>());
      expect(find.text('All of them'), findsOneWidget);
      expect(find.byType(PaywallView), findsNothing);
      await finishCalls(tester);
    },
  );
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
