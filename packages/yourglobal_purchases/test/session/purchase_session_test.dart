// The purchase session against a store that moves no money and a server that needs no network. One
// test for each state a buyer can be in, named `buyer: <state>`.

import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter_test/flutter_test.dart';

import 'rig.dart';

List<StorePurchase> Function(StoreProduct, String?) paid(Rig r) =>
    (p, acc) => [FakeStoreGateway.purchase(p.id, accountId: acc, store: r.store.kind)];

String proofOf(Rig r) =>
    ((jsonDecode(r.storage.values['ygp.queue.v1']!) as List).single as Map)['proof'] as String;

void main() {
  group('buyer: the purchase', () {
    test('buyer: Buys (one state across screens and restarts, no buy while open)', () async {
      final r = await Rig.make();
      r.store.onBuy = (p, acc) => [
        FakeStoreGateway.purchase(
          p.id,
          status: StorePurchaseStatus.pending,
          accountId: acc,
          store: r.store.kind,
        ),
      ];
      await r.session.buy();
      await until(() => r.session.status is PurchasePending, what: 'pending');
      expect(r.store.buyCalls.single.accountId, 'user-1');
      // A second tap, from any screen: nothing happens while a purchase is open.
      await r.session.buy();
      expect(r.store.buyCalls, hasLength(1));
      // A new process reads the same state and shows no buy button either.
      final r2 = await r.restart();
      expect(r2.session.status, isA<PurchasePending>());
      expect(r2.session.status.isOpen, isTrue);
      await r2.session.buy();
      expect(r2.store.buyCalls, isEmpty);
      // The store then takes the money: the backend decides, and only then is the store told.
      r2.store.emit(FakeStoreGateway.purchase('app.plus.month', accountId: 'user-1'));
      await until(() => r2.session.status is PurchaseEntitled, what: 'entitled');
      expect((r2.session.status as PurchaseEntitled).plan, 'plus');
      expect((r2.session.status as PurchaseEntitled).provisional, isFalse);
      expect(r2.store.finished, hasLength(1));
      expect(r2.session.view.value.isActive('plus'), isTrue);
      expect(r2.storage.values.containsKey('ygp.queue.v1'), isFalse);
    });

    test(
      'buyer: Paid, the backend unreachable (retried with backoff in the session, restart continues)',
      () async {
        late Rig r;
        final slept = <Duration>[];
        r = await Rig.make(
          sleep: (d) async {
            slept.add(d);
            if (slept.length == 3) r.server.online = true;
          },
        );
        final seen = <Type>[];
        r.session.addListener(() => seen.add(r.session.status.runtimeType));
        var calls = 0;
        r.server.purchaseScript
          ..add((_) {
            calls++;
            expect(r.store.finished, isEmpty, reason: 'nothing is finished before a 200');
            return FakeBackendServer.failure(503, 'app_purchase_unconfirmed');
          })
          ..add((_) {
            calls++;
            expect(r.store.finished, isEmpty);
            r.server.online = false; // the next ask finds no connection at all
            return FakeBackendServer.failure(502, 'bad_gateway');
          });
        r.store.onBuy = paid(r);
        await r.session.buy();
        await until(() => r.session.status is PurchaseEntitled, what: 'entitled after the retries');
        expect(calls, 2);
        expect(
          r.server.purchaseBodies,
          hasLength(3),
        ); // 503, 502, then one that landed; the dropped connection reached nothing
        expect(seen, contains(PurchaseDeferred));
        expect(slept, [
          const Duration(seconds: 5),
          const Duration(seconds: 10),
          const Duration(seconds: 20),
        ]);
        expect(r.store.finished, hasLength(1));
      },
    );

    test('buyer: Paid, the backend unreachable (restart continues)', () async {
      final r = await Rig.make(sleep: (d) => Completer<void>().future);
      r.server.down = 503;
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseDeferred, what: 'deferred');
      expect(r.store.finished, isEmpty);
      expect(r.session.queued, hasLength(1));
      final next = (r.session.status as PurchaseDeferred).nextTry!;
      expect(next.isAfter(r.clock.now), isTrue);
      // The process dies. The proof is on disk; the new process goes on with it.
      r.server.down = null;
      final r2 = await r.restart();
      await until(() => r2.session.status is PurchaseEntitled, what: 'entitled after the restart');
      expect(r2.store.finished, hasLength(1));
      expect(r2.storage.values.containsKey('ygp.queue.v1'), isFalse);
    });

    test(
      'buyer: Paid, a process that died while verifying restarts as deferred and retries',
      () async {
        final r = await Rig.make(sleep: (d) => Completer<void>().future);
        final gate = Completer<void>();
        r.server.hang = gate;
        r.store.onBuy = paid(r);
        await r.session.buy();
        await until(() => r.session.status is PurchaseVerifying, what: 'verifying');
        final r2 = await r.restart(start: false);
        // Before it asks anything the new process reads the queue and calls it what it is.
        final first = Completer<PurchaseStatus>();
        r2.session.addListener(() {
          if (!first.isCompleted) first.complete(r2.session.status);
        });
        r2.server.hang = null;
        await r2.session.start();
        expect(await first.future, anyOf(isA<PurchaseDeferred>(), isA<PurchaseVerifying>()));
        await until(() => r2.session.status is PurchaseEntitled, what: 'entitled');
        gate.complete();
      },
    );

    test('buyer: Paid, Google cannot be asked (provisional access)', () async {
      final r = await Rig.make(kind: StoreKind.play);
      r.server.grantExtras = {'temporary': true};
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
      expect((r.session.status as PurchaseEntitled).provisional, isTrue);
      expect(r.server.purchaseBodies.single['platform'], 'android');
      expect(r.server.purchaseBodies.single['purchase'], 'plus_month');
      expect(r.store.finished, hasLength(1));
    });

    test('buyer: Refused (kept, retry works, support reference, no proof anywhere)', () async {
      final r = await Rig.make();
      r.server.purchaseScript.add((_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'));
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseRefused, what: 'refused');
      final status = r.session.status as PurchaseRefused;
      expect(status.code, 'app_purchase_not_paid');
      expect(status.belongsToAnotherAccount, isFalse);
      expect(r.session.supportReference, matches(RegExp(r'^YG-[A-Z0-9]{6}$')));
      expect(status.attemptId, r.session.supportReference);
      expect(r.store.finished, isEmpty);
      // The proof is kept on disk, marked, and not asked about again by itself.
      final proof = proofOf(r);
      expect(r.session.queued.single.refused, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(r.server.purchaseBodies, hasLength(1));
      expect(r.sleeps, isEmpty);
      // It is in no string the session shows or keeps anywhere else.
      for (final s in exposedStrings(r.session, r.storage)) {
        expect(s.contains(proof), isFalse, reason: s);
      }
      expect(r.session.queued.single.toString().contains(proof), isFalse);
      // The user asks again; this time the server grants.
      await r.session.retryRefused();
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled after retry');
      expect(r.store.finished, hasLength(1));
      expect(r.session.supportReference, isNull);
    });

    test(
      'buyer: Refused (the server\'s attempt id is the support reference when it gave one)',
      () async {
        final r = await Rig.make();
        r.server.purchaseScript.add(
          (_) => FakeBackendServer.failure(403, 'app_purchase_not_paid', 'no', 'att-0042'),
        );
        r.store.onBuy = paid(r);
        await r.session.buy();
        await until(() => r.session.status is PurchaseRefused, what: 'refused');
        expect(r.session.supportReference, 'att-0042');
        expect((r.session.status as PurchaseRefused).attemptId, 'att-0042');
        final r2 = await r.restart();
        expect(r2.session.supportReference, 'att-0042', reason: 'kept with the purchase');
      },
    );

    test(
      'a purchase made from a paywall view carries its id to the server, also on a retry after a restart',
      () async {
        final r = await Rig.make(sleep: (d) => Completer<void>().future);
        r.server.down = 503;
        r.store.onBuy = paid(r);
        r.session.paywallView = 'view-aaaa';
        await r.session.buy();
        await until(() => r.session.status is PurchaseDeferred, what: 'deferred');
        r.session.paywallView = null;
        r.server.down = null;
        final r2 = await r.restart();
        await until(
          () => r2.session.status is PurchaseEntitled,
          what: 'entitled after the restart',
        );
        expect(r2.server.purchaseBodies.last['view_id'], 'view-aaaa');
      },
    );

    test(
      'purchases an earlier build kept are adopted into the queue and sent, and the store is told after the 200',
      () async {
        final r = await Rig.make(sleep: (d) => Completer<void>().future);
        r.server.down = 503;
        final legacy = FakeStoreGateway.purchase(
          'app.plus.month',
          accountId: 'acc-1',
          store: r.store.kind,
        );
        await r.session.adopt([legacy, legacy]);
        expect(r.session.queued, hasLength(1), reason: 'the same proof twice is one entry');
        await until(() => r.session.status is PurchaseDeferred, what: 'deferred');
        expect(r.store.finished, isEmpty);
        // The process dies; the entry is on disk in the new queue, and the next one sends it.
        r.server.down = null;
        final r2 = await r.restart();
        await until(
          () => r2.session.status is PurchaseEntitled,
          what: 'entitled after the restart',
        );
        expect(r2.store.finished, hasLength(1));
        expect(r2.server.purchaseBodies.last['verification'], legacy.proof);
      },
    );

    test('a purchase made with no paywall open has no view id', () async {
      final r = await Rig.make();
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
      expect(r.server.purchaseBodies.single.containsKey('view_id'), isFalse);
    });

    test('buyer: Not signed in (the sign-in comes first; declining leaves nothing open)', () async {
      var asked = 0;
      var answer = false;
      late Rig r;
      r = await Rig.make(
        signedIn: false,
        onSignInRequested: () async {
          asked++;
          if (!answer) return false;
          await r.backend.verifyEmailCode('a@b.c', '123456');
          return true;
        },
      );
      r.store.onBuy = paid(r);
      await r.session.buy();
      expect(asked, 1);
      expect(r.store.buyCalls, isEmpty);
      expect(r.session.status, isA<PurchaseIdle>());
      answer = true;
      await r.session.buy();
      expect(r.store.buyCalls.single.accountId, 'user-1');
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
    });

    test(
      'buyer: Not signed in (a paid purchase waits for the sign-in and is verified after it)',
      () async {
        late Rig r;
        r = await Rig.make(signedIn: false);
        r.store.emit(FakeStoreGateway.purchase('app.plus.month'));
        await until(() => r.session.status is PurchaseDeferred, what: 'waiting');
        expect(r.server.purchaseBodies, isEmpty);
        expect(r.store.finished, isEmpty);
        await r.backend.verifyEmailCode('a@b.c', '123456');
        await r.session.onSignedIn();
        await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
        expect(r.store.finished, hasLength(1));
      },
    );

    test(
      'buyer: Buys, Play names the subscription only (month and year on one subscription)',
      () async {
        // Play's update says `plus`, not which base plan. While buying, the session knows which
        // package it was.
        final r = await Rig.make(kind: StoreKind.play);
        r.session.select('year');
        r.store.onBuy = (p, acc) => [
          FakeStoreGateway.purchase('plus', accountId: acc, store: StoreKind.play),
        ];
        await r.session.buy();
        await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
        expect(r.server.purchaseBodies.map((b) => b['purchase']), ['plus_year']);

        // An update the session was not buying: each candidate in turn, a refusal moves on, the
        // server accepts the second.
        final o = await Rig.make(kind: StoreKind.play);
        o.server.purchaseScript.add((_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'));
        o.store.emit(FakeStoreGateway.purchase('plus', store: StoreKind.play));
        await until(() => o.session.status is PurchaseEntitled, what: 'entitled');
        expect(o.server.purchaseBodies.map((b) => b['purchase']), ['plus_month', 'plus_year']);
        expect(o.store.finished, hasLength(1));

        // Only when every candidate is refused is it refused.
        final n = await Rig.make(kind: StoreKind.play);
        n.server.purchaseScript
          ..add((_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'))
          ..add((_) => FakeBackendServer.failure(403, 'app_purchase_not_paid'));
        n.store.emit(FakeStoreGateway.purchase('plus', store: StoreKind.play));
        await until(() => n.session.status is PurchaseRefused, what: 'refused');
        expect(n.session.queued.single.refused, isTrue);
        expect(n.store.finished, isEmpty);
      },
    );

    test('buyer: Restore (on every platform; found, nothing, another account)', () async {
      for (final kind in StoreKind.values) {
        final r = await Rig.make(kind: kind);
        final id = kind.vendor == 'google' ? 'plus:monthly' : 'app.plus.month';
        r.store.restoreResults = [
          FakeStoreGateway.purchase(
            id,
            status: StorePurchaseStatus.restored,
            accountId: 'user-1',
            store: kind,
          ),
        ];
        await r.session.restore();
        expect(r.store.restoreCalls, 1, reason: kind.name);
        expect(r.session.lastRestore, RestoreOutcome.found, reason: kind.name);
        expect(r.session.status, isA<PurchaseIdle>(), reason: kind.name);
        expect(r.server.purchaseBodies.single['platform'], kind.platform);
        expect(r.store.finished, hasLength(1));
        expect(r.session.view.value.isActive('plus'), isTrue);
      }
      final none = await Rig.make();
      await none.session.restore();
      expect(none.session.lastRestore, RestoreOutcome.nothing);
      expect(none.session.status, isA<PurchaseIdle>());

      // Another account holds it: said so, the proof kept, nothing finished, and the user signs in
      // to that one.
      final other = await Rig.make();
      other.server.purchaseScript.add((_) => FakeBackendServer.failure(409, 'app_purchase_used'));
      other.store.restoreResults = [
        FakeStoreGateway.purchase('app.plus.month', status: StorePurchaseStatus.restored),
      ];
      await other.session.restore();
      expect(other.session.lastRestore, RestoreOutcome.anotherAccount);
      expect(other.session.status, isA<PurchaseIdle>());
      expect(other.session.hasRefused, isTrue);
      expect(other.session.queued.single.anotherAccount, isTrue);
      expect(other.store.finished, isEmpty);
    });

    test('buyer: Bought outside the app (an update with no buy)', () async {
      final r = await Rig.make();
      r.store.emit(FakeStoreGateway.purchase('app.plus.year', accountId: 'user-1'));
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
      expect(r.server.purchaseBodies.single['purchase'], 'plus_year');
      // The store's account id on it is echoed to the finish, and the server places it.
      expect(r.store.finished.single.accountId, 'user-1');
      expect(r.store.buyCalls, isEmpty);

      // Play replays what was pending to whoever listens first: the session listens before it loads
      // anything.
      final store = FakeStoreGateway(kind: StoreKind.test)
        ..addProduct(FakeStoreGateway.product('app.plus.month'))
        ..replayOnListen = [FakeStoreGateway.purchase('app.plus.month', accountId: 'user-1')];
      final replay = await Rig.make(store: store);
      await until(
        () => replay.session.status is PurchaseEntitled,
        what: 'replayed purchase verified',
      );
      expect(replay.store.finished, hasLength(1));
      expect(replay.store.listeners, 1);
    });

    test(
      'buyer: A tester buys in the test store, which sends no proof, and the purchase still reaches the backend',
      () async {
        final r = await Rig.make();
        r.store.onBuy = (p, acc) => [
          FakeStoreGateway.purchase(p.id, accountId: acc, proof: '', store: StoreKind.test),
        ];
        await r.session.buy();
        await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
        expect(r.server.purchaseBodies.single['platform'], 'test');
        expect(r.server.purchaseBodies.single.containsKey('verification'), isFalse);
      },
    );

    test('buyer: Changes plan (the store applies it later; the account says when)', () async {
      final r = await Rig.make();
      r.server.grantFor = const Duration(days: 46);
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
      final first = r.store.finished.single;
      // Month to year: the store has it start at the end of what is paid.
      r.store.onBuy = (p, acc) => const [];
      await r.session.changePlan('year');
      final call = r.store.buyCalls.last;
      expect(call.product.id, 'app.plus.year');
      expect(call.replacing!.proof, first.proof);
      final change = r.session.pendingChange!;
      expect(change.packageId, 'year');
      expect(change.period, 'P1Y');
      expect(change.date, DateTime.utc(2027, 2, 3, 12));
      expect(
        AccountStrings.en.changesTo(AccountStrings.en.periodWord(change.period), '3 February'),
        'Changes to yearly on 3 February.',
      );
      // It survives a restart, and goes when its date has passed.
      final r2 = await r.restart();
      expect(r2.session.pendingChange?.packageId, 'year');
      r2.clock.now = DateTime.utc(2027, 2, 4);
      expect(r2.session.pendingChange, isNull);
    });

    test('buyer: Plan ends, refund (one plain message, once)', () async {
      final r = await Rig.make();
      r.server.setPlan('plus', until: DateTime.utc(2027, 1, 20, 12), store: 'google');
      await r.session.refreshEntitlements();
      expect(r.session.view.value.isActive('plus'), isTrue);
      expect(r.session.pendingNotice, isNull);

      // Offline answers never say a plan ended.
      r.server.clearPlan('plus');
      r.server.online = false;
      await r.session.refreshEntitlements();
      expect(r.session.pendingNotice, isNull);
      r.server.online = true;

      // The server says the plan is not running: refund.
      r.server.setPlan(
        'plus',
        active: false,
        state: 'none',
        until: DateTime.utc(2027, 1, 20, 12),
        store: 'google',
      );
      await r.session.refreshEntitlements();
      final n = r.session.pendingNotice!;
      expect(n.plan, 'plus');
      expect(n.reason, PlanEndReason.stopped);
      // Asked again: still one message, not two.
      await r.session.refreshEntitlements();
      expect(r.session.pendingNotice!.plan, 'plus');
      // It is there after a restart until the user has read it, and then never again.
      final r2 = await r.restart();
      expect(r2.session.pendingNotice?.plan, 'plus');
      await r2.session.acknowledgeNotice();
      await r2.session.refreshEntitlements();
      expect(r2.session.pendingNotice, isNull);
      final r3 = await r2.restart();
      expect(r3.session.pendingNotice, isNull);
    });

    test('buyer: Bought on another phone, in the other store (cancel opens that store)', () async {
      const google = 'https://play.google.com/store/account/subscriptions';
      const apple = 'https://apps.apple.com/account/subscriptions';
      for (final (kind, boughtIn, page) in [
        (StoreKind.appStore, 'google', google),
        (StoreKind.macAppStore, 'google', google),
        (StoreKind.play, 'apple', apple),
      ]) {
        final r = await Rig.make(kind: kind);
        r.server.setPlan('plus', until: DateTime.utc(2027, 1, 20, 12), store: boughtIn);
        await r.session.refreshEntitlements();
        expect(await r.session.openManage('plus'), isTrue, reason: '$kind');
        expect(r.launched.map((u) => '$u'), [page], reason: '$kind');
        expect(r.store.manageCalls, isEmpty, reason: '$kind shows no plan of the other store');
      }
      // A plan of this phone's own store is that store's to show.
      for (final (kind, boughtIn) in [(StoreKind.appStore, 'apple'), (StoreKind.play, 'google')]) {
        final r = await Rig.make(kind: kind);
        r.server.setPlan('plus', until: DateTime.utc(2027, 1, 20, 12), store: boughtIn);
        await r.session.refreshEntitlements();
        expect(await r.session.openManage('plus'), isTrue, reason: '$kind');
        expect(r.launched, isEmpty, reason: '$kind');
        expect(r.store.manageCalls, hasLength(1), reason: '$kind');
      }
    });

    test('buyer: Bought on the web (the claim link, then sign in)', () async {
      late Rig r;
      var signIns = 0;
      r = await Rig.make(
        signedIn: false,
        onSignInRequested: () async {
          signIns++;
          await r.backend.verifyEmailCode('a@b.c', '123456');
          return true;
        },
      );
      r.server.onClaim = () => r.server.setPlan(
        'plus',
        until: DateTime.utc(2027, 1, 20, 12),
        store: 'web',
        renews: false,
      );
      final ok = await r.session.handleClaimLink(
        Uri.parse('https://shop.example/claim?token=tok-123'),
      );
      expect(ok, isTrue);
      expect(r.server.to('POST', 'claims').single.body['token'], 'tok-123');
      expect(signIns, 1);
      expect(r.session.signedIn, isTrue);
      expect(r.session.view.value.isActive('plus'), isTrue);

      final bad = await Rig.make();
      bad.server.claimStatus = 410;
      expect(
        await bad.session.handleClaimLink(Uri.parse('https://shop.example/claim/tok')),
        isFalse,
      );
    });

    test(
      'buyer: Bought on the web (a link for a plan signs in as the order\'s address, nobody is asked to sign in)',
      () async {
        var signIns = 0;
        final r = await Rig.make(
          signedIn: false,
          onSignInRequested: () async {
            signIns++;
            return false;
          },
        );
        r.server.claimIsPass = true;
        r.server.onClaim = () => r.server.setPlan(
          'plus',
          until: DateTime.utc(2027, 1, 20, 12),
          store: 'web',
          renews: false,
        );
        final ok = await r.session.handleClaimLink(
          Uri.parse('https://acme.example/a/claim/acme/tok-9'),
        );
        expect(ok, isTrue);
        expect(r.server.to('POST', 'claims').single.body['token'], 'tok-9');
        expect(r.server.to('POST', 'claims/sign-in').single.body['token'], 'tok-9');
        expect(signIns, 0, reason: 'the link itself signed in');
        expect(r.session.signedInByClaim, isTrue);
        expect(r.session.signedIn, isTrue);
        expect(r.session.view.value.isActive('plus'), isTrue);

        final used = await Rig.make(signedIn: false);
        used.server.claimIsPass = true;
        used.server.claimStatus = 409;
        expect(
          await used.session.handleClaimLink(Uri.parse('https://acme.example/a/claim/acme/tok-9')),
          isFalse,
        );
        expect(used.session.signedInByClaim, isFalse);
      },
    );
  });

  group('the app starts', () {
    Future<Rig> again() async {
      final r = await Rig.make();
      r.server.setPlan('plus', until: DateTime.utc(2027, 1, 20, 12));
      await r.session.refreshEntitlements();
      return r.restart(start: false, store: _SilentStore());
    }

    test('what the user has is known before the network is asked', () async {
      final r = await again();
      final asked = r.server.calls.length;
      await r.session.load();
      expect(r.session.view.value.isActive('plus'), isTrue);
      expect(r.server.calls, hasLength(asked));
    });

    test('a store that does not answer does not hide the plan', () async {
      final r = await again();
      unawaited(r.session.start());
      await until(() => r.session.view.value.isActive('plus'), what: 'the kept plan');
      expect(r.session.productsLoaded, isFalse, reason: 'the store has said nothing yet');
    });

    test(
      'storage that cannot be read yet: the app starts, and reads it on the next look',
      () async {
        // Paid, and the backend has not seen it yet.
        final r = await Rig.make(sleep: (d) => Completer<void>().future);
        r.server.down = 503;
        r.store.onBuy = paid(r);
        await r.session.buy();
        await until(() => r.session.status is PurchaseDeferred, what: 'deferred');
        final sent = r.server.purchaseBodies.length;
        r.server.down = null;
        r.session.dispose();

        final phone = LockedStorage()..values.addAll(r.storage.values);
        final next = await Rig.make(storage: phone, server: r.server, start: false);
        phone.locked = true;
        await next.session.load();
        await next.session.start();
        expect(next.server.purchaseBodies, hasLength(sent));
        expect(phone.values, contains('ygp.queue.v1'), reason: 'nothing is written over it');

        phone.locked = false;
        await next.session.flush();
        await until(() => next.session.status is PurchaseEntitled, what: 'entitled');
        expect(next.server.purchaseBodies, hasLength(sent + 1));
        expect(next.session.productsLoaded, isTrue);
        expect(next.store.listeners, 1, reason: 'the store is listened to once');
      },
    );

    test('a flush before the start starts the session, and ends', () async {
      final r = await Rig.make(start: false);
      await r.session.flush().timeout(const Duration(seconds: 5));
      expect(r.session.productsLoaded, isTrue);
    });
  });

  group('an app that needs no account', () {
    test(
      'an anonymous user buys with their session but is not signed in, so "Already bought? Sign in" stays',
      () async {
        final r = await Rig.make(signedIn: false);
        expect(r.session.signedIn, isFalse);
        await r.backend.signInAnonymously();
        expect(r.backend.session!.anonymous, isTrue);
        expect(r.session.signedIn, isFalse, reason: 'a session, but no account');
        r.store.onBuy = paid(r);
        await r.session.buy();
        await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
        expect(r.store.buyCalls.single.accountId, 'user-1', reason: 'bought with no sign-in asked');
        await r.backend.verifyEmailCode('a@b.c', '123456');
        expect(r.session.signedIn, isTrue);
      },
    );
  });

  group('the queue and the schedule', () {
    test('the queue survives a restart, and the proof is in no toString', () async {
      final storage = FakeStorage();
      final q = PurchaseQueue(storage);
      await q.load();
      final p = FakeStoreGateway.purchase(
        'app.plus.month',
        proof: 'SECRET-PROOF-1',
        accountId: 'u1',
      );
      final first = await q.add(p, now: DateTime.utc(2026, 12, 19));
      final again = await q.add(p, now: DateTime.utc(2026, 12, 19));
      expect(again.reference, first.reference);
      expect(q.items, hasLength(1));
      final q2 = PurchaseQueue(storage);
      await q2.load();
      expect(q2.items.single.proof, 'SECRET-PROOF-1');
      expect(q2.items.single.accountId, 'u1');
      for (final s in [q.toString(), q2.toString(), q2.items.single.toString(), first.toString()]) {
        expect(s.contains('SECRET-PROOF-1'), isFalse);
      }
      await q2.update(q2.items.single.copyWith(refused: true, refusalCode: 'x'));
      final q3 = PurchaseQueue(storage);
      await q3.load();
      expect(q3.items.single.refused, isTrue);
      await q3.remove('SECRET-PROOF-1');
      expect(storage.values.containsKey('ygp.queue.v1'), isFalse);
      // A blob that does not read costs the retry, not the app.
      storage.values['ygp.queue.v1'] = '{not json';
      final q4 = PurchaseQueue(storage);
      await q4.load();
      expect(q4.items, isEmpty);
    });

    test('a queue that could not be read is read again', () async {
      final phone = LockedStorage();
      final q = PurchaseQueue(phone);
      await q.load();
      await q.add(
        FakeStoreGateway.purchase('app.plus.month', proof: 'PROOF-1'),
        now: DateTime.utc(2026, 12, 19),
      );
      final next = PurchaseQueue(phone);
      phone.locked = true;
      await expectLater(next.load(), throwsException);
      phone.locked = false;
      await next.load();
      expect(next.items.single.proof, 'PROOF-1');
    });

    test('a sign-out does not clear the queue', () async {
      final r = await Rig.make(sleep: (d) => Completer<void>().future);
      r.server.down = 503;
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseDeferred, what: 'deferred');
      await r.backend.signOut();
      expect(r.storage.values.containsKey('ygp.queue.v1'), isTrue);
    });

    test('the backoff doubles from 5 seconds to 10 minutes, each with 20 percent of jitter', () {
      final low = _Draw(0), high = _Draw(0.999999);
      Duration lo(int n) => PurchaseSession.backoff(n, low);
      Duration hi(int n) => PurchaseSession.backoff(n, high);
      expect(lo(1), const Duration(seconds: 4));
      expect(hi(1).inMilliseconds, inInclusiveRange(5990, 6000));
      expect(lo(2), const Duration(seconds: 8));
      expect(lo(3), const Duration(seconds: 16));
      expect(lo(7), const Duration(seconds: 256));
      // Past the cap nothing grows, and nothing exceeds ten minutes.
      for (final n in [8, 9, 12, 40]) {
        expect(lo(n), const Duration(seconds: 480), reason: '$n');
        expect(hi(n), const Duration(minutes: 10), reason: '$n');
      }
      final r = Random(7);
      for (var n = 1; n < 15; n++) {
        for (var i = 0; i < 50; i++) {
          final d = PurchaseSession.backoff(n, r);
          expect(d >= lo(n) && d <= hi(n), isTrue, reason: '$n $d');
        }
      }
    });

    test('finish is never called before a 200', () async {
      final r = await Rig.make(sleep: (d) async {});
      final order = <String>[];
      r.server.purchaseScript
        ..add((_) {
          order.add('503 finished=${r.store.finished.length}');
          return FakeBackendServer.failure(503, 'app_purchase_unconfirmed');
        })
        ..add((_) {
          order.add('403pending finished=${r.store.finished.length}');
          return FakeBackendServer.failure(403, 'app_purchase_pending');
        })
        ..add((_) {
          order.add('429 finished=${r.store.finished.length}');
          return FakeBackendServer.failure(429, 'rate');
        });
      r.store.onBuy = paid(r);
      await r.session.buy();
      await until(() => r.session.status is PurchaseEntitled, what: 'entitled');
      expect(order, ['503 finished=0', '403pending finished=0', '429 finished=0']);
      expect(r.server.purchaseBodies, hasLength(4));
      expect(r.store.finished, hasLength(1));
    });

    test('a store that cannot be reached says so, and the paywall stops waiting', () async {
      final store = FakeStoreGateway(kind: StoreKind.play, available: false);
      final r = await Rig.make(kind: StoreKind.play, store: store);
      expect(r.session.status, isA<PurchaseNoStore>());
      expect(r.session.productsLoaded, isTrue);
      expect(r.session.packages.every((p) => p.product == null), isTrue);
    });

    test('a failed store query still ends the wait, and retry loads the products', () async {
      final r = await Rig.make(start: false);
      r.store.queryError = Exception('store down');
      await r.session.start();
      expect(r.session.productsLoaded, isTrue);
      expect(r.session.packages.every((p) => p.product == null), isTrue);
      r.store.queryError = null;
      await r.session.retry();
      expect(r.session.packages.map((p) => p.product?.price), ['€4,99', '€49,99']);
      expect(r.session.selectedId, 'month');
    });

    test('offerings kept are used when the server cannot be reached', () async {
      final r = await Rig.make();
      expect(r.session.offline, isFalse);
      r.server.online = false;
      final r2 = await r.restart();
      expect(r2.session.offline, isTrue);
      expect(r2.session.packages, hasLength(2));
    });

    test('the paywall document: the placement\'s, else the last good one, else none', () async {
      final server = FakeBackendServer(clock: () => DateTime.utc(2026, 12, 19, 12));
      server.setPlacement(
        'settings',
        paywall: 'hash-one-aaaa',
        packages: [
          FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month', plan: 'plus'),
        ],
      );
      server.paywalls['hash-one-aaaa'] = {'version': 1, 'name': 'one'};
      final r = await Rig.make(server: server);
      expect((await r.session.paywallDocument('settings'))!['name'], 'one');
      expect(await r.session.paywallDocument('other'), isNull);
      // A newer publication that cannot be fetched: the last good one.
      server.setPlacement(
        'settings',
        paywall: 'hash-two-bbbb',
        packages: [
          FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month', plan: 'plus'),
        ],
      );
      final r2 = await r.restart();
      expect((await r2.session.paywallDocument('settings'))!['name'], 'one');
      // The app's own: the placement names none.
      server.setPlacement(
        'settings',
        packages: [
          FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month', plan: 'plus'),
        ],
      );
      final r3 = await r2.restart();
      expect(await r3.session.paywallDocument('settings'), isNull);
    });

    test(
      'the web checkout gate is the iPhone App Store on the United States storefront, and the button is never drawn until the server says a package can be bought that way',
      () async {
        Future<bool> allowed(StoreKind k, String country) async =>
            (await Rig.make(kind: k, country: country)).session.storefrontAllowsWebCheckout;
        expect(
          (await Rig.make(kind: StoreKind.appStore, country: 'US')).session.webCheckoutAllowed,
          isFalse,
          reason: 'no field says a package can be bought on the web',
        );
        expect(await allowed(StoreKind.appStore, 'US'), isTrue);
        expect(await allowed(StoreKind.appStore, 'NL'), isFalse);
        expect(await allowed(StoreKind.play, 'US'), isFalse);
        expect(await allowed(StoreKind.macAppStore, 'US'), isFalse);
        expect(await allowed(StoreKind.test, 'US'), isFalse);

        final us = await Rig.make(kind: StoreKind.appStore, country: 'US');
        await us.session.webCheckout();
        expect(us.server.to('POST', 'checkouts').single.body['purchase'], 'plus_month');
        expect(us.launched.single.toString(), 'https://shop.example/checkout/abc');
        final nl = await Rig.make(kind: StoreKind.appStore, country: 'NL');
        await nl.session.webCheckout();
        expect(nl.server.to('POST', 'checkouts'), isEmpty);
        expect(nl.launched, isEmpty);
      },
    );

    test('the facts a paywall rule reads', () async {
      final r = await Rig.make(
        kind: StoreKind.appStore,
        country: 'NL',
        locale: const Locale('nl', 'NL'),
      );
      expect(r.session.facts, containsPair('country', 'NL'));
      expect(r.session.facts, containsPair('platform', 'ios'));
      expect(r.session.facts, containsPair('signed_in', true));
      expect(r.session.facts, containsPair('locale', 'nl-NL'));
      expect(r.session.facts.containsKey('trial_used'), isFalse);
      r.server.setPlan(
        'plus',
        state: 'on_hold',
        active: false,
        until: DateTime.utc(2027, 1, 1),
        store: 'apple',
      );
      await r.session.refreshEntitlements();
      expect(r.session.facts, containsPair('plan', 'plus'));
      expect(r.session.facts, containsPair('plan_state', 'on_hold'));
      // `now` is never before a server time seen.
      r.clock.now = DateTime.utc(2020);
      expect(r.session.now().isBefore(DateTime.utc(2026)), isFalse);
    });
  });
}

class _Draw implements Random {
  _Draw(this.v);
  final double v;
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => v;
  @override
  int nextInt(int max) => 0;
}

/// A store that never says whether it is there.
class _SilentStore extends FakeStoreGateway {
  @override
  Future<bool> isAvailable() => Completer<bool>().future;
}
