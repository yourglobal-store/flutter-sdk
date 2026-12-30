// The account center and its banner, one test for each state a buyer can be in, named `buyer:
// <state>`.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../session/rig.dart';

final _feb3 = DateTime.utc(2027, 2, 3, 12);

Future<Rig> _rig(
  WidgetTester t, {
  StoreKind kind = StoreKind.play,
  void Function(FakeBackendServer server)? plan,
  bool signedIn = true,
  Future<bool> Function()? onSignIn,
  Locale? locale,
  void Function(Rig r)? before,
}) async {
  final r = (await t.runAsync(() async {
    final r = await Rig.make(
      kind: kind,
      signedIn: signedIn,
      onSignInRequested: onSign(onSign: onSignIn),
      locale: locale,
    );
    plan?.call(r.server);
    before?.call(r);
    await r.session.refreshEntitlements();
    return r;
  }))!;
  return r;
}

Future<bool> Function()? onSign({Future<bool> Function()? onSign}) => onSign;

Future<void> _show(
  WidgetTester t,
  Widget child, {
  double scale = 1,
  Size size = const Size(400, 900),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child: Scaffold(body: child),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String label) async {
  if (find.text(label).evaluate().isEmpty) {
    await t.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).first);
  }
  await t.ensureVisible(find.text(label));
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void _grace(FakeBackendServer s) => s.setPlan(
  'plus',
  state: 'grace',
  until: _feb3,
  store: 'google',
  fixUrl: 'https://play.google.com/store/account/fix?sku=plus',
);

void main() {
  testWidgets('buyer: Nobody has said yet what they have (never "no plan" before the answer)', (
    t,
  ) async {
    const none = 'You have no plan.', checking = 'Checking your plan…';
    const failed = 'We could not check your plan.';
    final r = (await t.runAsync(() async {
      final r = await Rig.make(start: false);
      r.server.setPlan('plus', until: _feb3, store: 'google');
      await r.session.load();
      return r;
    }))!;
    await _show(t, AccountCenter(session: r.session));
    expect(find.text(checking), findsOneWidget);
    expect(find.text(none), findsNothing);
    expect(find.text('Try again'), findsNothing);

    // The backend cannot be reached: the screen says that, and asks again on a tap.
    r.server.online = false;
    await t.runAsync(r.session.refreshEntitlements);
    await t.pumpAndSettle();
    expect(find.text(failed), findsOneWidget);
    expect(find.text(none), findsNothing);
    r.server.online = true;
    await _tap(t, 'Try again');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    expect(find.text('Plus renews on 3 February.'), findsOneWidget);
    expect(find.text(failed), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('buyer: Has nothing (the backend said so)', (t) async {
    final r = await _rig(t);
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('You have no plan.'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('buyer: Payment fails (grace): a banner with Update payment that opens the store', (
    t,
  ) async {
    final r = await _rig(t, plan: _grace);
    await _show(t, AccountCenter(session: r.session));
    expect(
      find.text('Your payment did not go through. Update your payment method to keep Plus.'),
      findsOneWidget,
    );
    await _tap(t, 'Update payment');
    final call = r.store.manageCalls.single;
    expect(call.productId, 'plus:monthly');
    expect(call.fallback, Uri.parse('https://play.google.com/store/account/fix?sku=plus'));
    // The same banner an app can put on its own screens.
    await _show(t, PlanBanner(r.session));
    expect(
      find.text('Your payment did not go through. Update your payment method to keep Plus.'),
      findsOneWidget,
    );
    expect(find.text('Update payment'), findsOneWidget);
  });

  testWidgets(
    'buyer: On hold: it says the plan stopped, offers Update payment and never a buy button',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) =>
            s.setPlan('plus', active: false, state: 'on_hold', until: _feb3, store: 'google'),
      );
      await _show(t, AccountCenter(session: r.session));
      expect(find.text('Your payment failed, so Plus has stopped.'), findsOneWidget);
      expect(find.text('Update payment'), findsOneWidget);
      expect(
        find.textContaining(RegExp('buy|subscribe|upgrade', caseSensitive: false)),
        findsNothing,
      );
      await _tap(t, 'Update payment');
      expect(r.store.manageCalls, hasLength(1));
      expect(r.store.buyCalls, isEmpty);
      // The paywall's facts see it too, so no component says "buy" to somebody whose plan is on
      // hold.
      expect(r.session.facts['plan_state'], 'on_hold');
    },
  );

  testWidgets('buyer: Paused by the user (Play): it says until when and offers Resume', (t) async {
    final r = await _rig(
      t,
      plan: (s) => s.setPlan('plus', active: false, state: 'paused', until: _feb3, store: 'google'),
    );
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('You paused Plus until 3 February.'), findsOneWidget);
    await _tap(t, 'Resume');
    expect(r.store.manageCalls.single.productId, 'plus:monthly');
    expect(find.textContaining('Buy'), findsNothing);
  });

  testWidgets(
    'buyer: Cancels (one tap to the store, the end date, words and a fallback when it does not open)',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan(
          'plus',
          until: _feb3,
          store: 'google',
          fixUrl: 'https://play.google.com/store/account/subscriptions?sku=plus',
        ),
      );
      await _show(t, AccountCenter(session: r.session));
      expect(find.text('Plus renews on 3 February.'), findsOneWidget);
      r.store.manageResult = false;
      await _tap(t, 'Cancel Plus');
      expect(r.store.manageCalls, hasLength(1));
      expect(
        r.store.manageCalls.single.fallback,
        Uri.parse('https://play.google.com/store/account/subscriptions?sku=plus'),
      );
      // A failed launch says so, and offers the page in a browser.
      expect(
        find.text('We could not open the store\'s page. Open it in your browser instead.'),
        findsOneWidget,
      );
      await _tap(t, 'Open in browser');
      expect(
        r.launched.single,
        Uri.parse('https://play.google.com/store/account/subscriptions?sku=plus'),
      );

      // Cancelled but still running: the end date, and no renewal claim.
      r.server.setPlan('plus', state: 'canceled', renews: false, until: _feb3, store: 'google');
      await t.runAsync(r.session.refreshEntitlements);
      await t.pumpAndSettle();
      expect(find.text('Plus ends on 3 February.'), findsOneWidget);
      expect(find.textContaining('renews'), findsNothing);
      expect(find.text('Cancel Plus'), findsNothing);
    },
  );

  testWidgets(
    'buyer: Asks for money back (a link to Apple\'s page on the App Store and the Mac; none on Play)',
    (t) async {
      final ios = await _rig(
        t,
        kind: StoreKind.appStore,
        plan: (s) => s.setPlan('plus', until: _feb3, store: 'apple'),
      );
      await _show(t, AccountCenter(session: ios.session));
      await _tap(t, 'Request a refund');
      expect(ios.launched.single, Uri.parse('https://reportaproblem.apple.com/'));
      final mac = await _rig(t, kind: StoreKind.macAppStore);
      await _show(t, AccountCenter(session: mac.session));
      expect(find.text('Request a refund'), findsOneWidget);
      final play = await _rig(
        t,
        kind: StoreKind.play,
        plan: (s) => s.setPlan('plus', until: _feb3, store: 'google'),
      );
      await _show(t, AccountCenter(session: play.session));
      expect(find.text('Request a refund'), findsNothing);
      final test = await _rig(t, kind: StoreKind.test);
      await _show(t, AccountCenter(session: test.session));
      expect(find.text('Request a refund'), findsNothing);
    },
  );

  testWidgets('buyer: Changes plan (the account says "Changes to yearly on 3 February")', (
    t,
  ) async {
    final r = await _rig(
      t,
      plan: (s) => s.setPlan('plus', until: _feb3, store: 'google'),
      before: (r) => r.store.onBuy = (p, a) => const [],
    );
    await t.runAsync(() async {
      await r.session.refreshEntitlements();
      await r.session.changePlan('year');
    });
    expect(r.store.buyCalls.single.product.id, 'plus:yearly');
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('Changes to yearly on 3 February.'), findsOneWidget);
  });

  testWidgets('buyer: Plan ends, refund (one plain message; Got it puts it away)', (t) async {
    final r = await _rig(
      t,
      plan: (s) => s.setPlan('plus', until: _feb3, store: 'google'),
    );
    r.server.setPlan('plus', active: false, state: 'none', until: _feb3, store: 'google');
    await t.runAsync(r.session.refreshEntitlements);
    await _show(t, AccountCenter(session: r.session));
    expect(find.textContaining('Plus was stopped on '), findsOneWidget);
    expect(find.textContaining('You do not have Plus now.'), findsOneWidget);
    await _tap(t, 'Got it');
    expect(find.textContaining('Plus was stopped on '), findsNothing);
    expect(r.session.pendingNotice, isNull);
  });

  testWidgets(
    'buyer: Refused (Contact support carries the reference, never the proof; Try again asks again)',
    (t) async {
      final r = await _rig(
        t,
        before: (r) {
          r.server.purchaseScript.add(
            (_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'),
          );
          r.store.onBuy = (p, a) => [
            FakeStoreGateway.purchase(p.id, accountId: a, store: r.store.kind),
          ];
        },
      );
      await t.runAsync(() async {
        await r.session.buy();
        await until(() => r.session.status is PurchaseRefused);
      });
      String? given;
      await _show(t, AccountCenter(session: r.session, onContactSupport: (ref) => given = ref));
      expect(find.textContaining('did not accept it yet'), findsOneWidget);
      expect(find.textContaining('Reference: YG-'), findsOneWidget);
      await _tap(t, 'Contact support');
      expect(given, r.session.supportReference);
      final proof = r.session.queued.single.proof;
      expect(given!.contains(proof), isFalse);
      expect(find.textContaining(proof), findsNothing);
      await t.runAsync(() async {
        await t.tap(find.text('Try again'));
        await until(() => r.session.status is PurchaseEntitled);
      });
      await t.pumpAndSettle();
      expect(find.textContaining('Reference: YG-'), findsNothing);
    },
  );

  testWidgets('buyer: Restore (a button on every platform; another account has Sign in to it)', (
    t,
  ) async {
    var signIns = 0;
    for (final kind in StoreKind.values) {
      final r = await _rig(t, kind: kind);
      await _show(t, AccountCenter(session: r.session));
      await t.runAsync(() async {
        await t.tap(find.text('Restore purchases'));
        await until(() => r.session.lastRestore != null);
      });
      await t.pumpAndSettle();
      expect(
        find.text('The store has no purchases for this account.'),
        findsOneWidget,
        reason: kind.name,
      );
    }
    final r = await _rig(
      t,
      kind: StoreKind.appStore,
      onSignIn: () async {
        signIns++;
        return true;
      },
      before: (r) {
        r.server.purchaseScript.add((_) => FakeBackendServer.failure(409, 'app_purchase_used'));
        r.store.restoreResults = [
          FakeStoreGateway.purchase('app.plus.month', status: StorePurchaseStatus.restored),
        ];
      },
    );
    await _show(t, AccountCenter(session: r.session));
    await t.runAsync(() async {
      await t.tap(find.text('Restore purchases'));
      await until(() => r.session.lastRestore != null);
    });
    await t.pumpAndSettle();
    expect(find.text('This purchase belongs to another account.'), findsOneWidget);
    await _tap(t, 'Sign in to it');
    expect(signIns, 1);
  });

  testWidgets('buyer: Bought on the web (Already bought on the web? Sign in)', (t) async {
    var signIns = 0;
    final r = await _rig(
      t,
      signedIn: false,
      onSignIn: () async {
        signIns++;
        return false;
      },
    );
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('Already bought on the web?'), findsOneWidget);
    await _tap(t, 'Sign in');
    expect(signIns, 1);
    final signed = await _rig(t);
    await _show(t, AccountCenter(session: signed.session));
    expect(find.text('Already bought on the web?'), findsNothing);
  });

  testWidgets(
    'buyer: Deletes the account (says the store keeps charging, links to the cancel page, then Continue)',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan('plus', until: _feb3, store: 'google'),
      );
      bool? result;
      await _show(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await confirmDeleteAccount(context, r.session),
            child: const Text('Delete'),
          ),
        ),
      );
      await _tap(t, 'Delete');
      expect(find.textContaining('keeps charging you until you cancel them there'), findsOneWidget);
      await _tap(t, 'Open the cancel page');
      expect(r.store.manageCalls.single.productId, 'plus:monthly');
      await _tap(t, 'Back');
      expect(result, isFalse);
      await _tap(t, 'Delete');
      await _tap(t, 'Continue');
      expect(result, isTrue);
    },
  );

  testWidgets(
    'buyer: Deletes the account (an app with its own words and its own word that nothing is charged)',
    (t) async {
      // Nothing signed is known (no keys yet): the session would say "may be charging", and the app
      // knows better.
      final r = await _rig(t);
      bool? result;
      await _show(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await confirmDeleteAccount(
              context,
              r.session,
              charging: false,
              title: 'Remove it',
              body: 'Gone for good.',
              confirmLabel: 'Remove',
            ),
            child: const Text('Delete'),
          ),
        ),
      );
      await _tap(t, 'Delete');
      expect(find.text('Remove it'), findsOneWidget);
      expect(find.text('Gone for good.'), findsOneWidget);
      expect(find.textContaining('keeps charging'), findsNothing);
      expect(find.text('Open the cancel page'), findsNothing);
      await _tap(t, 'Remove');
      expect(result, isTrue);
      final charging = await _rig(t);
      await _show(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmDeleteAccount(
              context,
              charging.session,
              charging: true,
              body: 'Gone for good.',
              confirmLabel: 'Remove',
            ),
            child: const Text('Delete again'),
          ),
        ),
      );
      await _tap(t, 'Delete again');
      expect(find.text('Gone for good.'), findsOneWidget);
      expect(find.textContaining('keeps charging you until you cancel them there'), findsOneWidget);
      expect(find.text('Open the cancel page'), findsOneWidget);
    },
  );

  testWidgets(
    'buyer: Deletes the account (the delete screen says it before anything is pressed, only when a store charges)',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan('plus', until: _feb3, store: 'google'),
      );
      await _show(t, StoreKeepsChargingNotice(session: r.session));
      expect(find.textContaining('keeps charging you until you cancel them there'), findsOneWidget);
      await _tap(t, 'Open the cancel page');
      expect(r.store.manageCalls.single.productId, 'plus:monthly');
      await _show(t, StoreKeepsChargingNotice(session: r.session, charging: false));
      expect(find.textContaining('keeps charging'), findsNothing);
      expect(find.text('Open the cancel page'), findsNothing);
    },
  );

  Map<String, Object?> rise({bool consent = false, bool dated = true}) => {
    if (dated) 'at': '2027-03-03T12:00:00Z',
    'price_milli': 5990,
    'currency': 'EUR',
    'needs_consent': consent,
  };

  testWidgets(
    'buyer: The price goes up (From 3 March: €5.99 a month, the store\'s page behind it)',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan(
          'plus',
          until: DateTime.utc(2027, 3, 3, 12),
          store: 'google',
          priceChange: rise(),
        ),
      );
      await _show(t, AccountCenter(session: r.session));
      expect(find.text('From 3 March: €5.99 a month.'), findsOneWidget);
      expect(
        find.textContaining('do not agree'),
        findsNothing,
        reason: 'the store does not hold it to an answer',
      );
      await _tap(t, 'See it in the store');
      expect(r.store.manageCalls.single.productId, 'plus:monthly');
    },
  );

  testWidgets(
    'buyer: The price goes up (when the store holds the plan to an answer, without agreeing the plan ends then)',
    (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan(
          'plus',
          until: DateTime.utc(2027, 3, 3, 12),
          store: 'google',
          priceChange: rise(consent: true),
        ),
      );
      await _show(t, PlanBanner(r.session));
      expect(
        find.text(
          'From 3 March: €5.99 a month. If you do not agree in the store, Plus ends on 3 March.',
        ),
        findsOneWidget,
      );
      expect(find.text('See it in the store'), findsNothing);
      await _tap(t, 'Agree in the store');
      expect(r.store.manageCalls, hasLength(1));
    },
  );

  testWidgets(
    'buyer: The price goes up (no date yet, in Dutch, at 200 percent text, and a plan with no rise says nothing)',
    (t) async {
      final r = await _rig(
        t,
        locale: const Locale('nl'),
        plan: (s) {
          s.setPlan(
            'plus',
            until: DateTime.utc(2027, 3, 3, 12),
            store: 'google',
            priceChange: rise(consent: true, dated: false),
          );
          s.setPlan('pro', until: DateTime.utc(2027, 3, 3, 12), store: 'google');
        },
      );
      await _show(
        t,
        SingleChildScrollView(child: PlanBanner(r.session)),
        scale: 2,
        size: const Size(320, 640),
      );
      expect(find.textContaining('De prijs van Plus gaat omhoog naar'), findsOneWidget);
      expect(find.textContaining('per maand'), findsOneWidget);
      expect(
        find.textContaining(
          'Ga je niet akkoord in de winkel, dan eindigt Plus bij de volgende verlenging.',
        ),
        findsOneWidget,
      );
      expect(find.text('Ga akkoord in de winkel'), findsOneWidget);
      expect(find.textContaining('Pro'), findsNothing);
      expect(t.takeException(), isNull);
      final dated = await _rig(
        t,
        locale: const Locale('nl'),
        plan: (s) => s.setPlan(
          'plus',
          until: DateTime.utc(2027, 3, 3, 12),
          store: 'google',
          priceChange: rise(),
        ),
      );
      await _show(t, PlanBanner(dated.session));
      expect(find.textContaining('Vanaf 3 maart:'), findsOneWidget);
      expect(find.text('Bekijk het in de winkel'), findsOneWidget);
    },
  );

  testWidgets('words in Dutch, with the same facts', (t) async {
    final r = await _rig(
      t,
      locale: const Locale('nl'),
      plan: (s) =>
          s.setPlan('plus', active: false, state: 'on_hold', until: _feb3, store: 'google'),
    );
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('Je betaling is mislukt, dus Plus is gestopt.'), findsOneWidget);
    expect(find.text('Betaalmethode bijwerken'), findsOneWidget);
    expect(find.text('Aankopen herstellen'), findsOneWidget);
  });

  testWidgets(
    'every button is named and the text scales to 200 percent on a narrow screen without overflow',
    (t) async {
      final handle = t.ensureSemantics();
      final r = await _rig(
        t,
        kind: StoreKind.appStore,
        plan: (s) => s.setPlan('plus', state: 'grace', until: _feb3, store: 'apple'),
        before: (r) {
          r.server.purchaseScript.add(
            (_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'),
          );
          r.store.onBuy = (p, a) => [
            FakeStoreGateway.purchase(p.id, accountId: a, store: r.store.kind),
          ];
        },
      );
      await t.runAsync(() async {
        await r.session.buy();
        await until(() => r.session.status is PurchaseRefused);
      });
      await _show(
        t,
        AccountCenter(session: r.session, onContactSupport: (_) {}),
        scale: 2,
        size: const Size(320, 640),
      );
      expect(t.takeException(), isNull);
      for (final label in [
        'Update payment',
        'Restore purchases',
        'Request a refund',
        'Try again',
        'Contact support',
      ]) {
        await t.scrollUntilVisible(
          find.text(label),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
      }
      expect(t.takeException(), isNull);
      handle.dispose();
    },
  );

  // The rig's clock starts at 19 December 2026, 12:00 UTC.
  DateTime inHours(int h) => DateTime.utc(2026, 12, 19, 12).add(Duration(hours: h));

  group('buyer: A trial is about to end', () {
    testWidgets(
      'buyer: A trial is about to end (the platform\'s: Subscribe to keep Plus, and the button is the app\'s)',
      (t) async {
        final r = await _rig(
          t,
          plan: (s) => s.setPlan(
            'plus',
            until: inHours(24),
            store: 'grant',
            renews: false,
            trial: 'platform',
          ),
        );
        final asked = <String>[];
        await _show(t, PlanBanner(r.session, onSubscribe: asked.add));
        expect(
          find.text('Your trial ends on 20 December. Subscribe to keep Plus.'),
          findsOneWidget,
        );
        await _tap(t, 'Subscribe');
        expect(asked, ['plus']);
        await _show(t, AccountCenter(session: r.session, onSubscribe: asked.add));
        expect(
          find.text('Your trial ends on 20 December. Subscribe to keep Plus.'),
          findsOneWidget,
        );
        expect(find.text('Plus was given to you.'), findsNothing);
        await _tap(t, 'Subscribe');
        expect(asked, ['plus', 'plus']);
        // The phone asked for format 2: the trial is in the signed answer.
        expect(
          r.server.calls
              .where((c) => c.path == 'me/entitlements')
              .every((c) => c.query['format'] == '2'),
          isTrue,
        );
      },
    );

    testWidgets(
      'buyer: A trial is about to end (the platform\'s, with no button when the app gave no way to subscribe)',
      (t) async {
        final r = await _rig(
          t,
          plan: (s) => s.setPlan(
            'plus',
            until: inHours(24),
            store: 'grant',
            renews: false,
            trial: 'platform',
          ),
        );
        await _show(t, PlanBanner(r.session));
        expect(
          find.text('Your trial ends on 20 December. Subscribe to keep Plus.'),
          findsOneWidget,
        );
        expect(find.text('Subscribe'), findsNothing);
      },
    );

    testWidgets(
      'buyer: A trial is about to end (a store\'s: Plus starts on the date, with the store\'s price)',
      (t) async {
        final r = await _rig(
          t,
          plan: (s) => s.setPlan('plus', until: inHours(24), store: 'google', trial: 'store'),
        );
        await _show(t, PlanBanner(r.session, onSubscribe: (_) {}));
        expect(find.text('Plus starts on 20 December: €4,99 a month.'), findsOneWidget);
        expect(find.text('Subscribe'), findsNothing, reason: 'the user already has a card on file');
      },
    );

    testWidgets(
      'buyer: A trial is about to end (a store\'s, with no store price known: the date only)',
      (t) async {
        final r = await _rig(
          t,
          plan: (s) => s.setPlan('pro', until: inHours(24), store: 'google', trial: 'store'),
        );
        await _show(t, PlanBanner(r.session));
        expect(find.text('Pro starts on 20 December.'), findsOneWidget);
      },
    );

    testWidgets(
      'buyer: A trial is about to end (a store\'s that does not renew or was cancelled keeps the words of an end)',
      (t) async {
        final off = await _rig(
          t,
          plan: (s) =>
              s.setPlan('plus', until: inHours(24), store: 'google', renews: false, trial: 'store'),
        );
        await _show(t, AccountCenter(session: off.session));
        expect(find.text('Plus ends on 20 December.'), findsOneWidget);
        expect(find.textContaining('starts on'), findsNothing);
        await _show(t, PlanBanner(off.session));
        expect(find.byType(Card), findsNothing);
        final cancelled = await _rig(
          t,
          plan: (s) => s.setPlan(
            'plus',
            until: inHours(24),
            state: 'canceled',
            store: 'google',
            trial: 'store',
          ),
        );
        await _show(t, AccountCenter(session: cancelled.session));
        expect(find.text('Plus ends on 20 December.'), findsOneWidget);
      },
    );

    testWidgets(
      'buyer: A trial is about to end (the edge: two days is the last moment it is said, and a plan with no trial says nothing)',
      (t) async {
        final edge = await _rig(
          t,
          plan: (s) => s.setPlan(
            'plus',
            until: inHours(48),
            store: 'grant',
            renews: false,
            trial: 'platform',
          ),
        );
        await _show(t, PlanBanner(edge.session));
        expect(
          find.text('Your trial ends on 21 December. Subscribe to keep Plus.'),
          findsOneWidget,
        );
        final far = await _rig(
          t,
          plan: (s) => s.setPlan(
            'plus',
            until: inHours(49),
            store: 'grant',
            renews: false,
            trial: 'platform',
          ),
        );
        await _show(t, PlanBanner(far.session));
        expect(find.byType(Card), findsNothing);
        await _show(t, AccountCenter(session: far.session));
        expect(find.text('Plus was given to you.'), findsOneWidget);
        final plain = await _rig(
          t,
          plan: (s) => s.setPlan('plus', until: inHours(24), store: 'google'),
        );
        await _show(t, PlanBanner(plain.session));
        expect(find.byType(Card), findsNothing);
      },
    );

    testWidgets('buyer: A trial is about to end (nothing is said once it has ended)', (t) async {
      final r = await _rig(
        t,
        plan: (s) => s.setPlan(
          'plus',
          active: false,
          until: inHours(-1),
          state: 'expired',
          store: 'grant',
          renews: false,
          trial: 'platform',
        ),
      );
      await _show(t, PlanBanner(r.session, onSubscribe: (_) {}));
      expect(find.byType(Card), findsNothing);
      final lapsed = await _rig(
        t,
        plan: (s) =>
            s.setPlan('plus', until: inHours(-1), store: 'grant', renews: false, trial: 'platform'),
      );
      await _show(t, PlanBanner(lapsed.session, onSubscribe: (_) {}));
      expect(find.byType(Card), findsNothing);
    });

    testWidgets(
      'buyer: A trial is about to end (in Dutch, at 200 percent text on a narrow screen)',
      (t) async {
        final r = await _rig(
          t,
          locale: const Locale('nl'),
          plan: (s) {
            s.setPlan('plus', until: inHours(24), store: 'grant', renews: false, trial: 'platform');
            s.setPlan('pro', until: inHours(24), store: 'google', trial: 'store');
          },
        );
        await _show(
          t,
          SingleChildScrollView(child: PlanBanner(r.session, onSubscribe: (_) {})),
          scale: 2,
          size: const Size(320, 640),
        );
        expect(
          find.text('Je proefperiode eindigt op 20 december. Abonneer je om Plus te houden.'),
          findsOneWidget,
        );
        expect(find.text('Abonneren'), findsOneWidget);
        expect(find.text('Pro gaat in op 20 december.'), findsOneWidget);
        expect(t.takeException(), isNull);
        final store = await _rig(
          t,
          locale: const Locale('nl'),
          plan: (s) => s.setPlan('plus', until: inHours(24), store: 'google', trial: 'store'),
        );
        await _show(
          t,
          SingleChildScrollView(child: PlanBanner(store.session)),
          scale: 2,
          size: const Size(320, 640),
        );
        expect(find.text('Plus gaat in op 20 december: €4,99 per maand.'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  });

  testWidgets('buyer: A pass is about to end: the date, the same pass and its price', (t) async {
    void pass(FakeBackendServer s) => s
      ..setPlan('plus', until: DateTime.utc(2026, 12, 21, 12), store: 'google', renews: false)
      ..setPlacement(
        'settings',
        packages: [
          FakeBackendServer.package(
            'pass',
            'pass_30',
            google: 'pass30',
            plan: 'plus',
            subscription: false,
            days: 30,
          ),
        ],
      );
    final r = await _rig(t, plan: pass);
    r.store.addProduct(
      FakeStoreGateway.product('pass30', price: '€5,99', rawPrice: 5.99, period: null),
    );
    await t.runAsync(r.session.onSignedIn);
    await _show(t, PlanBanner(r.session));
    expect(find.text('Plus ends on 21 December. Add 30 days for €5,99.'), findsOneWidget);
    await _tap(t, 'Buy again');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(r.store.buyCalls.single.product.id, 'pass30');
  });

  testWidgets('codes, balances and the app\'s own buttons are there only when asked for', (
    t,
  ) async {
    final r = await _rig(
      t,
      before: (r) => r.server.currencies = [
        {'key': 'coins', 'name': 'Coins', 'balance': 1250},
      ],
    );
    await _show(t, AccountCenter(session: r.session));
    expect(find.text('Redeem a code'), findsNothing);
    expect(find.text('Your balance'), findsNothing);
    await _show(
      t,
      AccountCenter(
        key: UniqueKey(),
        session: r.session,
        showRedeemCode: true,
        showBalances: true,
        actions: [TextButton(onPressed: () {}, child: const Text('Invite a friend'))],
      ),
    );
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pumpAndSettle();
    expect(find.text('Coins: 1,250'), findsOneWidget);
    expect(find.text('Invite a friend'), findsOneWidget);
    await _tap(t, 'Redeem a code');
    expect(r.store.redeemCalls, 1);
    r.store.redeemResult = false;
    await _tap(t, 'Redeem a code');
    expect(find.text('We could not open the store\'s page for codes.'), findsOneWidget);
  });
}
