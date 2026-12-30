// Shared setup of the session tests: a store, a server and a session on one storage, with a clock
// the test moves.

import 'dart:math' show Random;
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';
import 'package:yourglobal_purchases/src/model.dart';
import 'package:yourglobal_purchases/session.dart';
import 'package:yourglobal_purchases/testing.dart';

export 'dart:ui' show Locale;
export 'package:yourglobal_purchases/src/model.dart';
export 'package:yourglobal_purchases/session.dart';
export 'package:yourglobal_purchases/testing.dart';

class Rig {
  Rig._(
    this.server,
    this.store,
    this.storage,
    this.backend,
    this.session,
    this.clock,
    this.launched,
    this.sleeps,
  );

  final FakeBackendServer server;
  final FakeStoreGateway store;
  final FakeStorage storage;
  final AppBackend backend;
  final PurchaseSession session;
  final TestClock clock;
  final List<Uri> launched;
  final List<Duration> sleeps;

  /// A rig for [kind]. Month and year of one plan, sold under each store's own ids. [storage]
  /// shared with another rig makes a restart.
  static Future<Rig> make({
    StoreKind kind = StoreKind.test,
    bool signedIn = true,
    FakeStorage? storage,
    FakeBackendServer? server,
    FakeStoreGateway? store,
    Future<void> Function(Duration)? sleep,
    Future<bool> Function()? onSignInRequested,
    String? country,
    Locale? locale,
    bool start = true,
    bool play = false,
    String? appVersion,
    void Function(PaywallEvent event)? onEvent,
  }) async {
    final clock = TestClock(DateTime.utc(2026, 12, 19, 12));
    final srv = server ?? FakeBackendServer(clock: () => clock.now);
    if (server == null) {
      srv.setPlacement(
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
          FakeBackendServer.package(
            'year',
            'plus_year',
            google: 'plus:yearly',
            apple: 'app.plus.year',
            plan: 'plus',
          ),
        ],
      );
    }
    final fake =
        store ??
        (FakeStoreGateway(kind: kind, country: country)
          ..addProduct(
            FakeStoreGateway.product(
              kind.vendor == 'google' ? 'plus:monthly' : 'app.plus.month',
              price: '€4,99',
              period: 'P1M',
            ),
          )
          ..addProduct(
            FakeStoreGateway.product(
              kind.vendor == 'google' ? 'plus:yearly' : 'app.plus.year',
              price: '€49,99',
              rawPrice: 49.99,
              period: 'P1Y',
            ),
          ));
    final st = storage ?? FakeStorage();
    final backend = await srv.backend(
      st,
      signedIn: signedIn,
      clock: () => clock.now,
      platform: kind.platform,
    );
    final launched = <Uri>[];
    final sleeps = <Duration>[];
    final session = PurchaseSession(
      backend: backend,
      gateway: fake,
      storage: st,
      appName: 'Acme',
      planName: 'Plus',
      clock: () => clock.now,
      sleep: sleep ?? (d) async => sleeps.add(d),
      random: _Fixed(),
      locale: locale,
      onSignInRequested: onSignInRequested,
      appVersion: appVersion,
      onEvent: onEvent,
      prefetchPictures: false,
      launch: (u) async {
        launched.add(u);
        return true;
      },
      requestTimeout: const Duration(seconds: 2),
      restoreSettle: Duration.zero,
    );
    addTearDown(session.dispose);
    final rig = Rig._(srv, fake, st, backend, session, clock, launched, sleeps);
    if (start) await session.start();
    return rig;
  }

  /// A second process on the same storage and server: what a restart is.
  Future<Rig> restart({
    FakeStoreGateway? store,
    bool start = true,
    Future<void> Function(Duration)? sleep,
  }) async {
    session.dispose();
    return make(
      kind: this.store.kind,
      storage: storage,
      server: server,
      store: store ?? _sameStore(),
      sleep: sleep,
      start: start,
    );
  }

  FakeStoreGateway _sameStore() {
    final s = FakeStoreGateway(kind: store.kind, country: store.country);
    store.products.values.forEach(s.addProduct);
    return s;
  }
}

/// Storage that cannot be read for a while. A push can start an app on an iPhone that is still
/// locked, and the keychain refuses every read then.
class LockedStorage extends FakeStorage {
  bool locked = false;

  @override
  Future<String?> read(String key) => locked ? throw Exception('locked') : super.read(key);
}

class TestClock {
  TestClock(this.now);
  DateTime now;
}

/// A random whose draws are the middle of the range, so jitter is neutral and a test can say the
/// wait exactly.
class _Fixed implements Random {
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => 0.5;
  @override
  int nextInt(int max) => max ~/ 2;
}

/// Waits until [test] holds, or fails.
Future<void> until(
  bool Function() test, {
  String what = 'the condition',
  Duration limit = const Duration(seconds: 10),
}) async {
  final end = DateTime.now().add(limit);
  while (!test()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Every string a session shows or writes anywhere but the queue: none may carry a proof.
List<String> exposedStrings(PurchaseSession s, FakeStorage storage) => [
  s.toString(),
  s.queued.map((q) => q.toString()).join(),
  s.supportReference ?? '',
  s.status.runtimeType.toString(),
  switch (s.status) {
    PurchaseRefused(:final code, :final attemptId) => '$code $attemptId',
    PurchaseFailed(:final message) => '$message',
    PurchaseEntitled(:final plan) => plan,
    _ => '',
  },
  s.facts.values.join(),
  s.values.toString(),
  for (final e in storage.values.entries)
    if (e.key != 'ygp.queue.v1' && e.key != 'ygp.current.v1') '${e.key}=${e.value}',
];
