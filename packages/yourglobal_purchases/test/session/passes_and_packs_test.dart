// What is not a subscription: a day pass and a pack, bought more than once; an offer that only one
// package names; and what the app is told and may ask around a paywall.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/gateways.dart' show TesterAwareGateway;
import 'package:yourglobal_purchases/src/gateways/support.dart' show StoreQueryException;

import 'rig.dart';

/// A server with a subscription, a pass of 30 days, a pack of ten uses and something kept for ever.
FakeBackendServer _server(TestClock clock) =>
    FakeBackendServer(clock: () => clock.now)..setPlacement(
      'settings',
      selected: 'pass',
      packages: [
        FakeBackendServer.package('month', 'plus_month', google: 'plus:monthly', plan: 'plus'),
        FakeBackendServer.package(
          'pass',
          'pass_30',
          google: 'pass30',
          plan: 'plus',
          subscription: false,
          days: 30,
        ),
        FakeBackendServer.package('ten', 'scans', google: 'scans', subscription: false, uses: 10),
        FakeBackendServer.package('ever', 'frames', google: 'frames', subscription: false),
      ],
    );

FakeStoreGateway _store() => FakeStoreGateway(kind: StoreKind.play)
  ..addProduct(FakeStoreGateway.product('plus:monthly', price: '€4,99'))
  ..addProduct(FakeStoreGateway.product('pass30', price: '€5,99', rawPrice: 5.99, period: null))
  ..addProduct(FakeStoreGateway.product('scans', price: '€1,99', rawPrice: 1.99, period: null))
  ..addProduct(FakeStoreGateway.product('frames', price: '€9,99', rawPrice: 9.99, period: null))
  ..onBuy = (p, account) => [
    FakeStoreGateway.purchase(p.id.split(':').first, accountId: account, store: StoreKind.play),
  ];

/// A rig whose retries wait for ever, so a test says itself when the store is asked again.
Future<Rig> _rig({
  bool signedIn = true,
  Future<bool> Function()? onSignIn,
  void Function(PaywallEvent event)? onEvent,
}) => Rig.make(
  sleep: (_) => Completer<void>().future,
  kind: StoreKind.play,
  server: _server(TestClock(DateTime.utc(2026, 12, 19, 12))),
  store: _store(),
  signedIn: signedIn,
  onSignInRequested: onSignIn,
  onEvent: onEvent,
);

Future<void> _buy(Rig r, String package) async {
  await r.session.buyPackage(package);
  await until(() => !r.session.status.isOpen, what: '$package to be settled');
}

void main() {
  test('a day pass is bought, used up in the store, and bought again', () async {
    final r = await _rig();
    await _buy(r, 'pass');
    expect(r.session.status, isA<PurchaseEntitled>());
    expect(r.store.finished.single.boughtAgain, isTrue);
    expect(r.server.purchaseBodies.single['purchase'], 'pass_30');
    r.session.acknowledgeOutcome();
    await _buy(r, 'pass');
    expect(r.store.buyCalls, hasLength(2));
    expect(r.store.finished, hasLength(2));
    expect(r.store.buyCalls.last.replacing, isNull, reason: 'a pass is never a change of plan');
  });

  test(
    'a store that cannot use the pass up is told after a restart, and the buyer has it',
    () async {
      final events = <PaywallEventType>[];
      final r = await _rig(onEvent: (e) => events.add(e.type));
      r.store.finishError = StoreQueryException('busy');
      await _buy(r, 'pass');
      expect((r.session.status as PurchaseEntitled).plan, 'plus');
      expect(events.where((t) => t == PaywallEventType.purchased), hasLength(1));
      expect(r.session.queued, isEmpty, reason: 'nothing the buyer has to hear about');
      expect(r.store.finished, isEmpty);

      final again = await r.restart();
      await until(() => again.store.finished.isNotEmpty, what: 'used up');
      expect(again.store.finished.single.boughtAgain, isTrue);
      expect(again.session.status, isA<PurchaseIdle>());
      expect(r.server.purchaseBodies, hasLength(1), reason: 'the backend answered before');
    },
  );

  test('a pass Play still holds is used up when it is asked for again', () async {
    final r = await _rig();
    r.store.finishError = StoreQueryException('busy');
    await _buy(r, 'pass');
    r.session.acknowledgeOutcome();
    r.store.finishError = null;
    await _buy(r, 'pass');
    expect(r.session.status, isA<PurchaseEntitled>());
    expect(r.store.finished, isNotEmpty);
  });

  test('a pack goes to purchases, needs nobody signed in, and names no account', () async {
    var asked = 0;
    final r = await _rig(
      signedIn: false,
      onSignIn: () async {
        asked++;
        return false;
      },
    );
    await _buy(r, 'ten');
    final done = r.session.status as PurchaseEntitled;
    expect(done.isPack, isTrue);
    expect(done.purchase, 'scans');
    expect(asked, 0);
    expect(r.store.buyCalls.single.accountId, isNull);
    expect(r.server.packBodies.single, containsPair('purchase', 'scans'));
    expect(r.server.purchaseBodies, isEmpty);
    expect(r.store.finished.single.boughtAgain, isTrue);
  });

  test(
    'a tester buys passes and packs with no store, and what is sold once has no period',
    () async {
      final clock = TestClock(DateTime.utc(2026, 12, 19, 12));
      final server = _server(clock)..tester = true;
      final storage = FakeStorage();
      final backend = await server.backend(storage, signedIn: true, clock: () => clock.now);
      final session = PurchaseSession(
        backend: backend,
        gateway: TesterAwareGateway(real: _store(), isTester: () => true),
        storage: storage,
        appName: 'Acme',
        planName: 'Plus',
        clock: () => clock.now,
        sleep: (_) => Completer<void>().future,
        prefetchPictures: false,
        launch: (_) async => true,
      );
      addTearDown(session.dispose);
      await session.start();
      // This server sells under Google's ids alone, and the test store still sells every one.
      final periods = {for (final p in session.packages) p.id: p.product?.period};
      expect(periods, {'month': 'P1M', 'pass': null, 'ten': null, 'ever': null});
      expect(session.packages.every((p) => p.product != null), isTrue);

      Future<void> buy(String package) async {
        session.acknowledgeOutcome();
        await session.buyPackage(package);
        await until(() => session.status is PurchaseEntitled, what: '$package to be settled');
      }

      await buy('pass');
      await buy('pass');
      final names = [for (final b in server.purchaseBodies) b['verification']];
      expect(names.toSet(), hasLength(2), reason: 'two passes, two names');
      expect(server.purchaseBodies.first['platform'], 'test');
      await buy('ten');
      expect(server.packBodies.single, containsPair('platform', 'test'));
      expect(server.packBodies.single['access_token'], isNotEmpty);
      expect(session.queued, isEmpty);
    },
  );

  test('what is bought once and kept is not used up', () async {
    final r = await _rig();
    await _buy(r, 'ever');
    expect(r.server.packBodies.single['purchase'], 'frames');
    expect(r.store.finished.single.boughtAgain, isFalse);
  });

  test('somebody who signs in on the way and has the plan is not charged a second time', () async {
    late Rig r;
    r = await _rig(
      signedIn: false,
      onSignIn: () async {
        r.server.setPlan('plus', until: DateTime.utc(2027, 5), store: 'google');
        await r.backend.verifyEmailCode('ada@example.com', '123456');
        await r.session.onSignedIn();
        return true;
      },
    );
    await r.session.buyPackage('month');
    expect(r.store.buyCalls, isEmpty);
    expect((r.session.status as PurchaseEntitled).plan, 'plus');
  });

  group('an offer a package names', () {
    test('is on that package alone, and gone for who may not have it', () async {
      final server = FakeBackendServer()
        ..setPlacement(
          'settings',
          packages: [
            FakeBackendServer.package('month', 'plus_month', google: 'plus:monthly', plan: 'plus'),
            FakeBackendServer.package(
              'back',
              'plus_month',
              google: 'plus:monthly',
              plan: 'plus',
              googleOffer: 'welcome-back',
            ),
          ],
        );
      final cheap = StoreProduct(
        id: 'plus:monthly',
        title: 'Plus',
        price: '€4,99',
        rawPrice: 4.99,
        currencyCode: 'EUR',
        period: 'P1M',
        intro: const IntroOffer(kind: IntroKind.payUpFront, price: '€0,99', period: 'P1M'),
      );
      final store = _store()..offers['plus:monthly/welcome-back'] = cheap;
      final r = await Rig.make(kind: StoreKind.play, server: server, store: store);
      expect(r.session.packages.map((p) => p.product?.intro?.price), [null, '€0,99']);

      final not = await Rig.make(kind: StoreKind.play, server: server, store: _store());
      expect(not.session.packages.map((p) => p.product?.price), ['€4,99', '€4,99']);
      expect(not.session.packages.map((p) => p.product?.intro), [null, null]);
    });
  });

  group('a pass that ends', () {
    Future<Rig> holding(int days) async {
      final r = await _rig();
      r.server.setPlan(
        'plus',
        until: r.clock.now.add(Duration(days: days)),
        store: 'google',
        renews: false,
      );
      await r.session.refreshEntitlements();
      return r;
    }

    test('is said a tenth of its days ahead, with the pass to buy again', () async {
      expect((await holding(10)).session.passEnding('plus'), isNull);
      final near = await holding(2);
      expect(near.session.passEnding('plus'), isNotNull);
      expect(near.session.passAgain('plus')!.id, 'pass');
      await near.session.buyPassAgain('plus');
      expect(near.store.buyCalls.single.product.id, 'pass30');
    });

    test('is not said of a subscription, a trial or a gift', () async {
      final r = await _rig();
      final until = r.clock.now.add(const Duration(days: 1));
      for (final put in <void Function()>[
        () => r.server.setPlan('plus', until: until, store: 'google'),
        () => r.server.setPlan('plus', until: until, store: 'grant', renews: false),
        () => r.server.setPlan(
          'plus',
          until: until,
          store: 'google',
          renews: false,
          state: 'canceled',
        ),
      ]) {
        put();
        await r.session.refreshEntitlements();
        expect(r.session.passEnding('plus'), isNull);
      }
    });
  });

  group('whether a paywall opens', () {
    test('wouldShow says it without opening anything', () async {
      final r = await _rig();
      expect(r.session.wouldShow('settings', plan: 'plus'), isTrue);
      expect(r.session.whyNotShown('nowhere'), PaywallNotShownReason.nothingOffered);
      r.server.setPlan('plus', until: DateTime.utc(2027, 5), store: 'google');
      await r.session.refreshEntitlements();
      expect(r.session.whyNotShown('settings', plan: 'plus'), PaywallNotShownReason.alreadyHasPlan);
      expect(r.session.wouldShow('settings'), isTrue, reason: 'no plan named: a shop page');
    });

    test('before the start nobody knows', () async {
      final r = await Rig.make(start: false);
      expect(r.session.whyNotShown('settings'), PaywallNotShownReason.notLoaded);
    });

    test('a limit counts what the app opened by itself, over restarts, and never a tap', () async {
      final r = await _rig();
      r.server.placements['settings']!['limit'] = {'times': 1, 'days': 7};
      await r.session.onSignedIn();
      expect(r.session.wouldShow('settings', askedFor: false), isTrue);
      await r.session.noteShown('settings');
      expect(
        r.session.whyNotShown('settings', askedFor: false),
        PaywallNotShownReason.limitReached,
      );
      expect(r.session.wouldShow('settings'), isTrue, reason: 'the user asked for it');
      final again = await r.restart();
      expect(again.session.wouldShow('settings', askedFor: false), isFalse);
      again.clock.now = r.clock.now.add(const Duration(days: 8));
      expect(again.session.wouldShow('settings', askedFor: false), isTrue);
    });
  });

  test('events: names and figures, no proof and nothing about the user', () async {
    final events = <PaywallEvent>[];
    final r = await Rig.make(
      kind: StoreKind.play,
      server: _server(TestClock(DateTime.utc(2026, 12, 19, 12))),
      store: _store(),
      onEvent: events.add,
    );
    await _buy(r, 'pass');
    await until(() => events.any((e) => e.type == PaywallEventType.purchased));
    expect(events.map((e) => e.name), ['purchase_started', 'purchased']);
    expect(events.last.properties, {
      'store': 'android',
      'package': 'pass',
      'purchase': 'pass_30',
      'plan': 'plus',
      'price': 5.99,
      'currency': 'EUR',
    });
    final all = '$events';
    expect(all, isNot(contains('PROOF')));
    expect(all, isNot(contains('user-1')));

    events.clear();
    r.store.onBuy = (p, a) => [
      FakeStoreGateway.purchase(p.id, status: StorePurchaseStatus.canceled, store: StoreKind.play),
    ];
    r.session.acknowledgeOutcome();
    await _buy(r, 'ten');
    expect(events.map((e) => e.name), ['purchase_started', 'purchase_cancelled']);
  });

  test('an app whose own handler throws still sells', () async {
    final r = await Rig.make(
      kind: StoreKind.play,
      server: _server(TestClock(DateTime.utc(2026, 12, 19, 12))),
      store: _store(),
      onEvent: (_) => throw StateError('the app\'s own fault'),
    );
    await _buy(r, 'pass');
    expect(r.session.status, isA<PurchaseEntitled>());
  });

  test('the version of the app goes with the question what is offered', () async {
    final r = await Rig.make(appVersion: '2.3.1');
    expect(r.server.to('GET', 'offerings').last.query, containsPair('app_version', '2.3.1'));
    expect(r.server.to('GET', 'offerings').last.query, containsPair('paywall_schema', '2'));
  });
}
