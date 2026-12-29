// The purchase session: the one place in the app that knows where a purchase is.
//
// What it keeps true:
//  * ONE purchase state ([status]) for every screen and every restart. A screen that opens later
//    reads it; a new process starts from what the queue on disk says. [buy] does nothing while the
//    status is open.
//  * A paid purchase is written to the durable queue BEFORE anything else is done with it, and the
//    store is told it was honoured ([StoreGateway.finish]) only after the backend answered 200.
//    Anything else (a dropped connection, a 5xx, no sign-in yet) leaves it unacknowledged and
//    queued, and the session asks again with growing waits.
//  * A refusal keeps the proof. The user can ask again ([retryRefused]) and support gets a number
//    ([supportReference]) that is not the proof.
//  * The proof is a bearer credential: it is in the gateway, the queue and the call to the backend,
//    and in no status, no message, no `toString`, no log line.
//
// The package depends on no state-management library: the session is a ChangeNotifier.

import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, min, pow;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, Locale;
import 'package:url_launcher/url_launcher.dart' as launcher;
import 'package:yourglobal_app/yourglobal_app.dart';

import '../gateway.dart';
import '../model.dart';
import 'purchase_queue.dart';

/// What a restore found.
enum RestoreOutcome {
  /// The store had purchases, and they went to the backend.
  found,

  /// The store had none for this account.
  nothing,

  /// The store has purchases that the backend holds under another account: the user signs in to
  /// that one.
  anotherAccount,
}

/// Why a plan that was running no longer is.
enum PlanEndReason {
  /// It ran to its end (it was not renewed, or it was cancelled and the end came).
  ended,

  /// It was stopped before its end: a refund, or the store took it back.
  stopped,
}

/// The one message that says a plan which was running is not any more. Shown once:
/// [PurchaseSession.acknowledgeNotice] ends it.
@immutable
class PlanEndedNotice {
  const PlanEndedNotice({required this.plan, required this.reason, this.at});

  /// The plan's name in the manifest.
  final String plan;
  final PlanEndReason reason;

  /// When it ended, when the server says.
  final DateTime? at;

  Map<String, Object?> toJson() => {
    'plan': plan,
    'reason': reason.name,
    if (at != null) 'at': at!.toUtc().toIso8601String(),
  };

  static PlanEndedNotice? fromJson(Object? v) {
    if (v is! Map || v['plan'] is! String) return null;
    return PlanEndedNotice(
      plan: v['plan'] as String,
      reason:
          PlanEndReason.values.where((r) => r.name == v['reason']).firstOrNull ??
          PlanEndReason.ended,
      at: DateTime.tryParse('${v['at'] ?? ''}'),
    );
  }

  @override
  String toString() => 'PlanEndedNotice($plan, ${reason.name})';
}

/// A change of plan the store applies later: "Changes to yearly on 3 February".
@immutable
class PendingChange {
  const PendingChange({
    required this.packageId,
    required this.productId,
    required this.date,
    this.period,
  });

  /// The package it moves to.
  final String packageId;
  final String productId;

  /// ISO 8601 length of the new plan's period (`P1Y`), as its store product says.
  final String? period;

  /// When the change takes effect: the end of what is paid now.
  final DateTime date;

  Map<String, Object?> toJson() => {
    'package': packageId,
    'product': productId,
    'date': date.toUtc().toIso8601String(),
    if (period != null) 'period': period,
  };

  static PendingChange? fromJson(Object? v) {
    if (v is! Map) return null;
    final date = DateTime.tryParse('${v['date']}');
    if (v['package'] is! String || v['product'] is! String || date == null) return null;
    return PendingChange(
      packageId: v['package'] as String,
      productId: v['product'] as String,
      date: date,
      period: v['period'] as String?,
    );
  }
}

class PurchaseSession extends ChangeNotifier implements PaywallHost {
  PurchaseSession({
    required this.backend,
    required this.gateway,
    required AppStorage storage,
    required this.appName,
    required this.planName,
    this.planNames = const {},
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    Random? random,
    this.locale,
    this.onSignInRequested,
    this.onClose,
    Future<bool> Function(Uri url)? launch,
    this.requestTimeout = const Duration(seconds: 30),
    this.restoreSettle = const Duration(milliseconds: 1500),
  }) : _storage = storage,
       _clock = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed,
       _random = random ?? Random(),
       _launch = launch ?? _launchUrl,
       _queue = PurchaseQueue(storage, random: random),
       _view = ValueNotifier<EntitlementView>(
         EntitlementView(now: (clock ?? DateTime.now)().toUtc()),
       );

  final AppBackend backend;
  final StoreGateway gateway;

  @override
  final String appName;
  @override
  final String planName;

  /// The words for each plan by its manifest name, when the app has more than one (`{'plus':
  /// 'Plus', 'pro': 'Pro'}`).
  final Map<String, String> planNames;

  final Locale? locale;

  /// The app shows its sign-in and answers whether the user signed in. Called before a purchase is
  /// bought with nobody signed in.
  final Future<bool> Function()? onSignInRequested;

  /// What the paywall's close button does.
  final VoidCallback? onClose;

  /// How long a call to the backend may take before it counts as unanswered.
  final Duration requestTimeout;

  /// How long after the store's restore returns the session still waits for restored purchases to
  /// arrive on the stream.
  final Duration restoreSettle;

  final AppStorage _storage;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;
  final Random _random;
  final Future<bool> Function(Uri) _launch;
  final PurchaseQueue _queue;
  final ValueNotifier<EntitlementView> _view;

  // Keys of the package's own: AppBackend.signOut clears `yg.` keys, and nothing here may go with a
  // sign-out.
  static const String _kPending = 'ygp.pending.v1';
  static const String _kChange = 'ygp.change.v1';
  static const String _kNotice = 'ygp.notice.v1';
  static const String _kPlans = 'ygp.plans.v1';
  static const String _kTrial = 'ygp.trial_used.v1';
  static const String _kPaywallHash = 'ygp.paywall_hash.';

  StreamSubscription<StorePurchase>? _sub;
  AppLifecycleListener? _life;
  DateTime? _refreshed;
  Future<void>? _starting;
  Future<void>? _loading;
  // Whether what the last run kept has been read.
  bool _read = false;
  bool _disposed = false;
  final Completer<void> _queueReady = Completer<void>();
  final Completer<void> _storeReady = Completer<void>();
  final Completer<void> _stop = Completer<void>();
  Future<void> _events = Future<void>.value();

  PurchaseStatus _status = const PurchaseIdle();
  bool _pendingKept = false;

  Offerings? _offerings;
  final Map<String, StoreProduct> _products = {};
  bool _productsLoaded = false;
  bool _available = true;
  String? _country;
  String? _placement;
  String? _selected;
  bool _trialUsed = false;
  final Map<String, String> _attributes = {};

  PlanEndedNotice? _notice;
  PendingChange? _change;
  Map<String, Object?> _plansSeen = {};
  RestoreOutcome? _lastRestore;
  bool _restoring = false;
  final Set<String> _restoreProofs = {};
  bool _buyBusy = false;

  Future<void>? _flushRun;
  bool _flushAgain = false;
  bool _flushForce = false;
  bool _looping = false;
  PurchaseStatus? _outcome;

  // ---- Reading the session

  /// What the user may use now, signed by the backend and judged against the clock.
  ValueListenable<EntitlementView> get view => _view;

  /// Where the one purchase of this install is.
  @override
  PurchaseStatus get status => _status;

  /// Whether the user has an ACCOUNT: an anonymous user (one per install, for an app that needs no
  /// account) has a session and buys with it, but is not signed in, so the paywall still offers
  /// "Already bought? Sign in" and the account center its sign-in.
  @override
  bool get signedIn {
    final s = backend.session;
    return s != null && !s.anonymous;
  }

  /// The purchases the store took money for that the backend has not honoured, as the queue says
  /// (never with the proof).
  List<QueuedPurchase> get queued => _queue.items;

  /// What the last restore found.
  RestoreOutcome? get lastRestore => _lastRestore;

  /// Whether the offerings shown are the last answer kept, because the backend could not be
  /// reached.
  bool get offline => _offerings?.stale ?? false;

  /// Whether the store is there on this phone.
  bool get storeAvailable => _available;

  PlanEndedNotice? get pendingNotice => _notice;

  /// A change of plan the store has not applied yet, or null (also once its date has passed).
  PendingChange? get pendingChange {
    final c = _change;
    if (c == null) return null;
    return c.date.isAfter(now()) ? c : null;
  }

  /// The number a support conversation carries when a purchase was refused: the attempt's, never
  /// the proof.
  String? get supportReference => _queue.items.where((q) => q.refused).lastOrNull?.supportNumber;

  /// Whether a refused purchase is kept for a retry.
  bool get hasRefused => _queue.items.any((q) => q.refused);

  @override
  Map<String, Object?> get values => _currentPlacement?.values ?? const {};

  @override
  List<PaywallPackage> get packages {
    final p = _currentPlacement;
    if (p == null) return const [];
    return [
      for (final pkg in p.packages)
        PaywallPackage(
          id: pkg.id,
          purchase: pkg.purchase,
          plan: pkg.plan,
          product: _products[_productIdOf(pkg)],
        ),
    ];
  }

  @override
  bool get productsLoaded => _productsLoaded;

  @override
  String? get selectedId {
    final p = _currentPlacement;
    if (p == null) return null;
    if (_selected != null && p.packages.any((k) => k.id == _selected)) return _selected;
    if (p.selected.isNotEmpty && p.packages.any((k) => k.id == p.selected)) return p.selected;
    return p.packages.isEmpty ? null : p.packages.first.id;
  }

  @override
  void select(String packageId) {
    if (_selected == packageId) return;
    _selected = packageId;
    _notify();
  }

  /// Switches which placement's packages, selection and values the host shows.
  void use(String placement) {
    if (_placement == placement) return;
    _placement = placement;
    _selected = null;
    _notify();
  }

  Placement? get _currentPlacement {
    final o = _offerings;
    if (o == null) return null;
    final named = _placement;
    if (named != null) return o[named];
    return o.placements.values.where((p) => !p.isEmpty).firstOrNull;
  }

  String get _localeTag => locale?.toLanguageTag() ?? 'en';

  /// What is known of this user and this screen, for a paywall component's `when`. A fact nobody
  /// knows is not here.
  @override
  Map<String, Object?> get facts {
    final v = _view.value;
    final plan = currentPlan;
    final country = _country ?? locale?.countryCode;
    return {
      if (country != null && country.isNotEmpty) 'country': country.toUpperCase(),
      'locale': _localeTag,
      'platform': gateway.kind.platform,
      'signed_in': signedIn,
      'plan': ?plan,
      if (plan != null)
        'plan_state': v[plan]?.state ?? 'none'
      else if (v.answer != null)
        'plan_state': 'none',
      if (_trialUsed) 'trial_used': true,
      for (final a in _attributes.entries) 'attributes.${a.key}': a.value,
    };
  }

  /// The plan this user has or had running: an active one first, else one the store has stopped or
  /// paused.
  String? get currentPlan {
    final v = _view.value;
    final answer = v.answer;
    if (answer == null) return null;
    for (final n in answer.byName.keys) {
      if (v.isActive(n)) return n;
    }
    for (final e in answer.byName.values) {
      if (e.state != 'none' && e.state != 'expired') return e.name;
    }
    return null;
  }

  @override
  String planLabel(String plan) {
    final named = planNames[plan];
    if (named != null) return named;
    final known = <String>{
      ...?_offerings?.placements.values
          .expand((p) => p.packages.map((k) => k.plan))
          .where((s) => s.isNotEmpty),
      ...?_view.value.answer?.byName.keys,
    };
    if (known.length <= 1 || plan.toLowerCase() == planName.toLowerCase()) return planName;
    return plan.isEmpty ? planName : '${plan[0].toUpperCase()}${plan.substring(1)}';
  }

  /// Apple's rule on a button to a web checkout (guideline 3.1.1(a), as published in October 2026)
  /// lets the iPhone app show one on the United States storefront without an entitlement. Nowhere
  /// else: not on other storefronts, not on Play, not on the Mac, not in the test store.
  bool get storefrontAllowsWebCheckout => gateway.kind == StoreKind.appStore && _country == 'US';

  /// Whether the button is drawn: the storefront allows it AND the server says a package can be
  /// bought that way. The server does not say so for any package yet, and a button that ends in a
  /// refusal is worse than none, so it is never drawn.
  @override
  bool get webCheckoutAllowed => storefrontAllowsWebCheckout && _serverSellsOnTheWeb;

  bool get _serverSellsOnTheWeb => false;

  /// Whether a link to Apple's own problem page may be shown. Play has none: the merchant refunds
  /// from the dashboard.
  bool get canRequestRefund =>
      gateway.kind == StoreKind.appStore || gateway.kind == StoreKind.macAppStore;

  static final Uri refundUri = Uri.parse('https://reportaproblem.apple.com/');

  /// The phone's clock, never before the latest server time seen.
  @override
  DateTime now() {
    final seen = _view.value.now.toUtc();
    final device = _clock().toUtc();
    return device.isBefore(seen) ? seen : device;
  }

  // ---- Starting

  /// Subscribes to the store's purchases FIRST (Play replays pending purchases at start and drops
  /// them if nobody listens), reads what the last run kept, then asks the store and the backend
  /// what is on offer. Safe to call twice. Never throws for a network failure. When the storage
  /// cannot be read yet ([load]) it stops there, and starts again when the user comes to the app.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    _sub ??= gateway.purchases.listen(
      _onPurchase,
      onError: (Object e) =>
          debugPrint('PurchaseSession: the store stream failed (${e.runtimeType})'),
    );
    _watchReturn();
    await load();
    if (!_read) {
      _starting = null;
      return;
    }
    await _loadStore();
    if (!_storeReady.isCompleted) _storeReady.complete();
    await refreshEntitlements();
    await flush(force: false);
  }

  /// While the app is in the background a purchase can be approved and a plan can end, so the
  /// session looks again when the user comes back: at most once a minute, but always at once for a
  /// purchase that waits.
  void _watchReturn() {
    if (_life != null) return;
    try {
      _life = AppLifecycleListener(
        onResume: () {
          unawaited(flush());
          final last = _refreshed;
          if (last != null && _clock().difference(last).abs() < const Duration(minutes: 1)) return;
          unawaited(refreshEntitlements());
        },
      );
    } on Object {
      // A plain Dart test has no app that can come back.
    }
  }

  /// Reads what the last run kept: what the user may use ([view]) and a purchase that is still open
  /// ([status]). It does not touch the network, so an app can await it before it draws its first
  /// screen, which then knows the plan. [start] does it too.
  ///
  /// It does not throw when the storage cannot be read yet, as when a push starts the app on an
  /// iPhone that is still locked. The plan is unknown then, and the next call reads again.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      await _queue.load();
      await _loadKept();
      // At a second try a purchase can be open already.
      if (_status is PurchaseIdle) _reconcile();
      if (!_queueReady.isCompleted) _queueReady.complete();
      await backend.load();
      _read = true;
    } on Exception catch (e) {
      debugPrint('PurchaseSession: the storage cannot be read now (${e.runtimeType})');
      _loading = null;
      return;
    }
    try {
      _applyView(await backend.entitlements(refresh: false));
    } on Exception {
      // Nothing was kept that can be used: the answer comes with [start].
    }
  }

  Future<void> _loadKept() async {
    _pendingKept = await _storage.read(_kPending) == '1';
    _trialUsed = await _storage.read(_kTrial) == '1';
    _change = PendingChange.fromJson(_decode(await _storage.read(_kChange)));
    _notice = PlanEndedNotice.fromJson(_decode(await _storage.read(_kNotice)));
    final plans = _decode(await _storage.read(_kPlans));
    _plansSeen = plans is Map ? plans.cast<String, Object?>() : {};
  }

  static Object? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  /// Sets the status a restart starts from, out of what the queue holds. A process that died while
  /// verifying restarts deferred; a store sheet that was open is gone, and the store replays it if
  /// it was paid.
  void _reconcile() {
    final waiting = _queue.items.where((q) => !q.refused).toList();
    final refused = _queue.items.where((q) => q.refused).toList();
    if (waiting.isNotEmpty) {
      _status = _waitingStatus(waiting);
    } else if (refused.isNotEmpty) {
      _status = _refusedStatus(refused.last);
    } else if (_pendingKept) {
      _status = const PurchasePending();
    } else {
      _status = const PurchaseIdle();
    }
  }

  PurchaseStatus _waitingStatus(List<QueuedPurchase> waiting) {
    if (waiting.every((q) => q.refusalCode == _codePending)) return const PurchasePending();
    DateTime? next;
    var attempts = 0;
    for (final q in waiting) {
      if (q.nextTry != null && (next == null || q.nextTry!.isBefore(next))) next = q.nextTry;
      if (q.attempts > attempts) attempts = q.attempts;
    }
    return PurchaseDeferred(nextTry: next, attempts: attempts);
  }

  PurchaseStatus _refusedStatus(QueuedPurchase q) => PurchaseRefused(
    code: q.refusalCode,
    attemptId: q.supportNumber,
    belongsToAnotherAccount: q.anotherAccount,
  );

  // The server's code for a payment the store has not taken yet. The purchase is kept and asked
  // about again; nothing is granted.
  static const String _codePending = 'app_purchase_pending';

  /// Asks the store and the backend what is for sale. Never throws.
  Future<void> _loadStore() async {
    try {
      _available = await gateway.isAvailable();
    } on Exception {
      _available = false;
    }
    if (_available) {
      try {
        _country = await gateway.storefrontCountry();
      } on Exception {
        _country = null;
      }
    }
    try {
      _offerings = await backend.offerings(country: _country, locale: _localeTag);
    } on Exception {
      // Nothing kept and no network: the packages stay empty and the products unloaded, so the
      // paywall says so and offers Retry.
    }
    if (!_available) {
      _productsLoaded = true;
      if (_status is PurchaseIdle) _status = const PurchaseNoStore();
    } else if (_status is PurchaseNoStore) {
      _status = const PurchaseIdle();
    }
    final offerings = _offerings;
    if (_available && offerings != null) {
      final ids = <String>{
        for (final p in offerings.placements.values)
          for (final k in p.packages)
            if (_productIdOf(k).isNotEmpty) _productIdOf(k),
      };
      if (gateway case final NamesOffers named) {
        named.offerIds = {
          for (final p in offerings.placements.values)
            for (final k in p.packages)
              if (k.googleOffer.isNotEmpty) k.google: k.googleOffer,
        };
      }
      try {
        final found = ids.isEmpty ? const <StoreProduct>[] : await gateway.queryProducts(ids);
        _products
          ..clear()
          ..addEntries(found.map((p) => MapEntry(p.id, p)));
      } on Exception {
        _products.clear();
      }
      // The store answered, or said it cannot: either way the paywall is no longer waiting.
      _productsLoaded = true;
    }
    _notify();
  }

  StoreProduct? _productOf(String productId) =>
      _products[productId] ??
      _products.values.where((p) => _sameProduct(p.id, productId)).firstOrNull;

  String _productIdOf(OfferingPackage k) => gateway.kind.vendor == 'google' ? k.google : k.apple;

  static bool _sameProduct(String packageProduct, String productId) =>
      packageProduct.isNotEmpty &&
      (packageProduct == productId ||
          packageProduct.startsWith('$productId:') ||
          packageProduct.split(':').first == productId.split(':').first);

  /// The manifest purchases a store product id can be. A Play update carries the subscription id
  /// (`plus`), not the base plan (`plus:monthly`), because Play does not say which was bought: so
  /// more than one package may match, and the exact id comes first.
  List<String> _purchaseIdsFor(String productId, StoreKind store) {
    final o = _offerings;
    if (o == null) return const [];
    String idOf(OfferingPackage k) => store.vendor == 'google' ? k.google : k.apple;
    final all = [for (final p in o.placements.values) ...p.packages];
    final exact = [
      for (final k in all)
        if (idOf(k) == productId && productId.isNotEmpty) k.purchase,
    ];
    if (exact.isNotEmpty) return exact.toSet().toList();
    return {
      for (final k in all)
        if (_sameProduct(idOf(k), productId)) k.purchase,
    }.toList();
  }

  /// The purchase an update is, when it is certain: the package the session was buying, or the only
  /// package that matches.
  String? _purchaseHint(StorePurchase p) {
    final st = _status;
    final o = _offerings;
    if (st is PurchaseBuying && o != null) {
      String idOf(OfferingPackage k) => p.store.vendor == 'google' ? k.google : k.apple;
      for (final pl in o.placements.values) {
        for (final k in pl.packages) {
          if (k.id == st.packageId && _sameProduct(idOf(k), p.productId)) return k.purchase;
        }
      }
    }
    final ids = _purchaseIdsFor(p.productId, p.store);
    return ids.length == 1 ? ids.single : null;
  }

  OfferingPackage? _packageOfPurchase(String purchase) {
    final o = _offerings;
    if (o == null) return null;
    for (final p in o.placements.values) {
      for (final k in p.packages) {
        if (k.purchase == purchase) return k;
      }
    }
    return null;
  }

  /// Reloads the products and the entitlements after a failure.
  @override
  Future<void> retry() async {
    await _loadStore();
    await refreshEntitlements();
    await flush(force: false);
  }

  // ---- Status

  void _setStatus(PurchaseStatus s) {
    _status = s;
    final pending = s is PurchasePending;
    if (pending != _pendingKept) {
      _pendingKept = pending;
      unawaited(_storage.write(_kPending, pending ? '1' : null));
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Sets a status that ends an attempt, unless a paid purchase is still being worked on: that one
  /// stays the truth.
  void _setEnding(PurchaseStatus s) {
    final waiting = _queue.items.where((q) => !q.refused).toList();
    _setStatus(waiting.isEmpty ? s : _waitingStatus(waiting));
  }

  /// Puts an outcome the user was told about away: a screen that showed "done" calls it, so the
  /// next one starts clean.
  void acknowledgeOutcome() {
    if (_status is PurchaseEntitled || _status is PurchaseFailed) _setStatus(const PurchaseIdle());
  }

  // ---- The stream

  void _onPurchase(StorePurchase p) {
    _events = _events.then((_) => _handle(p)).catchError((Object e) {
      debugPrint('PurchaseSession: a purchase update failed (${e.runtimeType})');
    });
  }

  Future<void> _handle(StorePurchase p) async {
    await _queueReady.future;
    if (_disposed) return;
    switch (p.status) {
      case StorePurchaseStatus.pending:
        if (!_queue.items.any((q) => !q.refused)) _setStatus(const PurchasePending());
      case StorePurchaseStatus.canceled:
        if (_status is PurchasePending || _status is PurchaseBuying || _status is PurchaseIdle) {
          _setEnding(const PurchaseFailed(cancelled: true));
        }
      case StorePurchaseStatus.error:
        _setEnding(PurchaseFailed(message: p.errorMessage));
      case StorePurchaseStatus.purchased:
      case StorePurchaseStatus.restored:
        // The test store sends no proof (the backend takes the purchase for who is signed in);
        // every other store's proof is never empty.
        if (p.proof.isEmpty && p.store != StoreKind.test) return;
        // Written before anything else is done with it: the process may die in the next call, and
        // the store will not say it again.
        await _queue.add(
          p,
          now: _clock(),
          purchase: _purchaseHint(p),
          viewId: _status is PurchaseBuying ? _buyingView : null,
        );
        if (_restoring) _restoreProofs.add(p.proof);
        if (_productOf(p.productId)?.intro != null && !_trialUsed) {
          _trialUsed = true;
          await _storage.write(_kTrial, '1');
        }
        if (!_restoring) unawaited(flush(force: false));
    }
  }

  // ---- Buying

  /// The paywall view the user is looking at now, set by `presentPaywall` while one is open and
  /// null otherwise.
  String? _paywallView;
  String? _buyingView;

  /// Names the paywall view a purchase made now comes from: the UUID of the opening
  /// (`AppBackend.newViewId`). A purchase bought while it is set carries it to `me/purchases`, also
  /// after a restart. `presentPaywall` sets and clears it.
  set paywallView(String? viewId) => _paywallView = viewId;

  /// Buys the selected package.
  @override
  Future<void> buy() async {
    final id = selectedId;
    if (id != null) await buyPackage(id);
  }

  /// Buys [packageId] of the placement shown. Does nothing while a purchase is open.
  Future<void> buyPackage(String packageId) async {
    if (_status.isOpen || _buyBusy) return;
    final product = packages.where((k) => k.id == packageId).firstOrNull?.product;
    if (product == null) return;
    _buyBusy = true;
    _buyingView = _paywallView;
    try {
      final account = await _accountForBuying();
      if (account == null) return;
      _setStatus(PurchaseBuying(packageId));
      try {
        final accepted = await gateway.buy(product, accountId: account);
        // The store would not open its sheet: nothing the user did wrong, and nothing to say.
        if (!accepted && _status is PurchaseBuying) _setStatus(const PurchaseIdle());
      } on Exception catch (e) {
        _setStatus(PurchaseFailed(message: '${e.runtimeType}'));
      }
    } finally {
      _buyBusy = false;
    }
  }

  /// The signed-in user's id; if nobody is signed in the app's sign-in is shown first. Null when
  /// the user declines.
  Future<String?> _accountForBuying() async {
    await backend.load();
    var id = backend.session?.id;
    if (id != null) return id;
    final ask = onSignInRequested;
    if (ask == null) return null;
    if (!await ask()) return null;
    id = backend.session?.id;
    if (id == null) return null;
    await onSignedIn();
    return id;
  }

  /// Moves a running subscription to [packageId] (month to year). The store applies it now or at
  /// the end of what is paid; the session records where it goes and when, so the account says
  /// "Changes to yearly on 3 February".
  Future<void> changePlan(String packageId) async {
    if (_status.isOpen || _buyBusy) return;
    final pkg = packages.where((k) => k.id == packageId).firstOrNull;
    final product = pkg?.product;
    if (pkg == null || product == null) return;
    _buyBusy = true;
    try {
      final account = await _accountForBuying();
      if (account == null) return;
      final plan = currentPlan;
      final until = plan == null ? null : _view.value[plan]?.untilTime;
      _setStatus(PurchaseBuying(packageId));
      try {
        final accepted = await gateway.buy(product, accountId: account, replacing: _queue.current);
        if (!accepted) {
          if (_status is PurchaseBuying) _setStatus(const PurchaseIdle());
          return;
        }
        if (until != null) {
          _change = PendingChange(
            packageId: packageId,
            productId: product.id,
            date: until,
            period: product.period,
          );
          await _storage.write(_kChange, jsonEncode(_change!.toJson()));
          _notify();
        }
      } on Exception catch (e) {
        _setStatus(PurchaseFailed(message: '${e.runtimeType}'));
      }
    } finally {
      _buyBusy = false;
    }
  }

  Future<void> _clearChange() async {
    if (_change == null) return;
    _change = null;
    await _storage.write(_kChange, null);
  }

  // ---- Verifying

  /// Asks the backend about everything queued. The session does so itself when it starts, when the
  /// app comes back and after a sign-in; an app that knows it is online again can ask too. Forced:
  /// it does not wait for a backoff to end.
  Future<void> flush({bool force = true}) {
    _flushForce = _flushForce || force;
    final running = _flushRun;
    if (running != null) {
      _flushAgain = true;
      return running;
    }
    return _flushRun = _flushLoop().whenComplete(() => _flushRun = null);
  }

  Future<void> _flushLoop() async {
    // It ends with a flush itself, so only its parts are waited for.
    start().ignore();
    await load();
    if (!_read) return;
    await _storeReady.future;
    do {
      _flushAgain = false;
      final force = _flushForce;
      _flushForce = false;
      await _flushOnce(force: force);
    } while (_flushAgain && !_disposed);
  }

  Future<void> _flushOnce({required bool force, DateTime? asOf}) async {
    if (_disposed) return;
    await backend.load();
    var waiting = _queue.items.where((q) => !q.refused).toList();
    if (waiting.isEmpty) return;
    if (backend.session == null) {
      // Paid, and nobody is signed in to give it to: it waits, and `flush` after the sign-in goes
      // on.
      _setStatus(_waitingStatus(waiting));
      return;
    }
    _outcome = null;
    final at = asOf ?? _clock();
    for (final q in waiting) {
      final cur = _queue.items.where((e) => e.proof == q.proof).firstOrNull;
      if (cur == null || cur.refused) continue;
      if (!force && cur.nextTry != null && cur.nextTry!.isAfter(at)) continue;
      _setStatus(const PurchaseVerifying());
      await _verify(cur);
      if (_disposed) return;
    }
    waiting = _queue.items.where((q) => !q.refused).toList();
    if (waiting.isNotEmpty) {
      _setStatus(_waitingStatus(waiting));
    } else {
      final o = _outcome;
      if (o != null) {
        _setStatus(o);
      } else if (_status is PurchaseVerifying) {
        _setStatus(const PurchaseIdle());
      }
    }
    _scheduleRetry();
  }

  Future<void> _verify(QueuedPurchase q) async {
    // A purchase the session knows (it was buying it) goes under that one purchase. Otherwise each
    // package the product can be is tried in turn: a refusal for a mismatched product moves to the
    // next, and only when every one is refused is it refused.
    final candidates = q.purchase != null ? [q.purchase!] : _purchaseIdsFor(q.productId, q.store);
    if (candidates.isEmpty) {
      // The offerings are not known (no network, nothing kept): it is asked again when they are.
      await _defer(q);
      return;
    }
    Map<String, Object?>? body;
    String? accepted;
    final refusals = <YourGlobalAppError>[];
    for (final c in candidates) {
      try {
        body = await backend
            .redeemPass(c, q.store.platform, q.proof, viewId: q.viewId)
            .timeout(requestTimeout);
        accepted = c;
        break;
      } on YourGlobalAppError catch (e) {
        if (!_isRefusal(e)) {
          await _answered(q, e);
          return;
        }
        refusals.add(e);
      } on Exception {
        // No connection, a timeout, a dropped answer: the backend did not say anything, and the
        // purchase stays as it is.
        await _defer(q);
        return;
      }
    }
    if (body == null || accepted == null) {
      final another = refusals
          .where((e) => e.code == 'app_purchase_account' || e.code == 'app_purchase_used')
          .firstOrNull;
      await _answered(q, another ?? refusals.first);
      return;
    }
    // 200. Only now is the store told it was honoured.
    try {
      await gateway.finish(q.toStorePurchase());
    } on Exception {
      await _defer(q);
      return;
    }
    await _queue.remove(q.proof);
    await _queue.setCurrent(q.toStorePurchase());
    final pkg = _packageOfPurchase(accepted);
    final change = _change;
    if (change != null &&
        (change.productId == q.productId || (pkg != null && pkg.id == change.packageId))) {
      await _clearChange();
    }
    final plan = body['plan'] is String && (body['plan'] as String).isNotEmpty
        ? body['plan'] as String
        : (pkg?.plan ?? '');
    // The server says access is temporary (Google could not be asked) in whichever word it uses;
    // `held: false` is a purchase it recorded without access (on hold or paused), which is not an
    // entitlement.
    final provisional =
        body['temporary'] == true || body['provisional'] == true || body['access'] == 'temporary';
    _outcome = body['held'] == false
        ? const PurchaseIdle()
        : PurchaseEntitled(plan: plan, provisional: provisional);
    await refreshEntitlements();
  }

  /// Whether the backend said no to this proof (as opposed to: not now, not signed in, store not
  /// asked yet).
  static bool _isRefusal(YourGlobalAppError e) {
    final c = e.code;
    if (e.status >= 500 || e.status == 401 || e.status == 408 || e.status == 429) return false;
    return !const {
      'app_purchase_pending',
      'app_purchase_unconfirmed',
      'app_purchases_not_set_up',
      'app_not_signed_in',
      'app_session_invalid',
    }.contains(c);
  }

  Future<void> _answered(QueuedPurchase q, YourGlobalAppError e) async {
    final code = e.code;
    if (e.status == 401 || code == 'app_not_signed_in' || code == 'app_session_invalid') {
      // Nobody to give it to: waits for the sign-in. No backoff, no attempt counted.
      return;
    }
    if (code == _codePending) {
      // The store has not taken the payment. Nothing is granted and nothing is finished; asked
      // again later.
      await _defer(q, code: code);
      return;
    }
    if (e.status >= 500 ||
        e.status == 429 ||
        e.status == 408 ||
        code == 'app_purchase_unconfirmed' ||
        code == 'app_purchases_not_set_up') {
      await _defer(q);
      return;
    }
    // A refusal: the proof stays, marked, and is asked again only when the user says so.
    final another = code == 'app_purchase_account' || code == 'app_purchase_used';
    final kept = q.copyWith(
      refused: true,
      refusalCode: code.isEmpty ? 'refused' : code,
      anotherAccount: another,
      clearNextTry: true,
      attemptId: e.attemptId,
    );
    await _queue.update(kept);
    _outcome = _refusedStatus(kept);
  }

  Future<void> _defer(QueuedPurchase q, {String code = ''}) async {
    final attempts = q.attempts + 1;
    await _queue.update(
      q.copyWith(
        attempts: attempts,
        nextTry: _clock().add(backoff(attempts, _random)),
        refusalCode: code,
      ),
    );
  }

  /// How long to wait after the [attempts]-th failure: 5 seconds, doubling, at most 10 minutes,
  /// each with up to 20 percent of jitter either way (so a thousand phones that lost the server
  /// together do not come back together).
  static Duration backoff(int attempts, Random random) {
    const cap = 600.0;
    final base = min(cap, 5.0 * pow(2, (attempts < 1 ? 1 : attempts) - 1));
    final jittered = min(cap, base * (0.8 + 0.4 * random.nextDouble()));
    return Duration(milliseconds: (jittered * 1000).round());
  }

  void _scheduleRetry() {
    if (_disposed || _looping) return;
    if (_nextTry() == null) return;
    _looping = true;
    unawaited(_retryLoop());
  }

  DateTime? _nextTry() {
    DateTime? next;
    for (final q in _queue.items) {
      if (q.refused || q.nextTry == null) continue;
      if (next == null || q.nextTry!.isBefore(next)) next = q.nextTry;
    }
    return next;
  }

  Future<void> _retryLoop() async {
    try {
      while (!_disposed) {
        final next = _nextTry();
        if (next == null || backend.session == null) break;
        final wait = next.difference(_clock());
        if (wait > Duration.zero) {
          await Future.any<void>([_sleep(wait), _stop.future]);
        }
        if (_disposed) break;
        await _flushDue(next);
      }
    } finally {
      _looping = false;
    }
  }

  Future<void> _flushDue(DateTime asOf) {
    final running = _flushRun;
    if (running != null) return running;
    return _flushRun = (() async {
      await _flushOnce(force: false, asOf: asOf);
    })().whenComplete(() => _flushRun = null);
  }

  /// Asks again about the purchases the backend refused, when the user says so (the paywall and the
  /// account offer a button).
  Future<void> retryRefused() async {
    for (final q in _queue.items.where((q) => q.refused)) {
      await _queue.update(
        q.copyWith(refused: false, refusalCode: '', anotherAccount: false, clearNextTry: true),
      );
    }
    await flush();
  }

  // ---- Restoring

  /// Asks the store for what this account owns, on every platform. Each purchase it replays is
  /// verified like one bought.
  @override
  Future<void> restore() async {
    if (_restoring) return;
    await start();
    _restoring = true;
    _restoreProofs.clear();
    _lastRestore = null;
    try {
      try {
        await gateway.restore();
      } on Exception {
        // The store could not be asked: the outcome below says nothing was found.
      }
      if (restoreSettle > Duration.zero) await Future<void>.delayed(restoreSettle);
      await _events;
    } finally {
      _restoring = false;
    }
    if (_restoreProofs.isNotEmpty) {
      await flush();
      final held = _queue.items.where((q) => _restoreProofs.contains(q.proof)).toList();
      _lastRestore = held.any((q) => q.anotherAccount)
          ? RestoreOutcome.anotherAccount
          : RestoreOutcome.found;
    } else {
      _lastRestore = RestoreOutcome.nothing;
    }
    // Done: back to nothing in flight, unless a paid purchase is still being worked on.
    if (!_status.isOpen) _setStatus(const PurchaseIdle());
    _notify();
  }

  // ---- What the user has

  /// Whether nobody has said yet what this user has: they are signed in, [view] holds no answer and
  /// the asking has not ended. A screen must not say "no plan" then. When it is over and there is
  /// still no answer, the backend could not be reached.
  bool get checkingPlan => signedIn && _view.value.answer == null && !_planAsked;
  bool _planAsked = false;

  /// Asks the backend what the user may use, checks the signature and puts the answer in [view].
  /// Never throws.
  Future<EntitlementView> refreshEntitlements() async {
    _refreshed = _clock();
    if (_view.value.answer == null && _planAsked) {
      _planAsked = false;
      _notify();
    }
    try {
      _applyView(await backend.entitlements());
    } on Exception {
      // A 4xx the user must see is the app's to handle (their sign-in ended); the kept answer stays
      // in use.
    }
    if (!_planAsked) {
      _planAsked = true;
      _notify();
    }
    return _view.value;
  }

  void _applyView(EntitlementView v) {
    if (_disposed) return;
    final before = _view.value;
    _view.value = v;
    final answer = v.answer;
    // Judged only between answers the backend just gave and that verified: a phone that is offline,
    // a clock set back or nobody signed in never says a plan ended.
    if (answer != null && v.fresh && v.usable && v.refusal == null) {
      final seen = _plansSeen['user'] == answer.user
          ? (_plansSeen['plans'] as Map?)?.cast<String, Object?>() ?? {}
          : <String, Object?>{};
      final nowActive = <String, Object?>{for (final n in v.activePlans) n: v[n]!.until};
      for (final n in seen.keys) {
        if (nowActive.containsKey(n) || _notice != null) continue;
        final e = v[n];
        final expired = e != null && e.state == 'expired';
        _notice = PlanEndedNotice(
          plan: n,
          reason: expired ? PlanEndReason.ended : PlanEndReason.stopped,
          at: expired ? (e.untilTime ?? v.now) : v.now,
        );
        unawaited(_storage.write(_kNotice, jsonEncode(_notice!.toJson())));
      }
      _plansSeen = {'user': answer.user, 'plans': nowActive};
      unawaited(_storage.write(_kPlans, jsonEncode(_plansSeen)));
    }
    final c = _change;
    if (c != null && !c.date.isAfter(v.now)) unawaited(_clearChange());
    if (identical(before, v)) return;
    _notify();
  }

  /// Puts the notice away: it is shown once.
  Future<void> acknowledgeNotice() async {
    if (_notice == null) return;
    _notice = null;
    await _storage.write(_kNotice, null);
    _notify();
  }

  /// The user signed in (the app's sign-in finished): what was waiting for them is verified and
  /// what is offered is asked again.
  Future<void> onSignedIn() async {
    _planAsked = false; // of this user nobody has asked anything yet
    await start();
    await backend.load();
    try {
      _offerings = await backend.offerings(country: _country, locale: _localeTag);
    } on Exception {
      // The offerings kept stay.
    }
    _notify();
    await refreshEntitlements();
    await flush();
  }

  /// Sets what the app's own rules and audiences may read about the user. Never throws.
  Future<void> setAttributes(Map<String, String?> attributes) async {
    for (final e in attributes.entries) {
      if (e.value == null) {
        _attributes.remove(e.key);
      } else {
        _attributes[e.key] = e.value!;
      }
    }
    _notify();
    try {
      await backend.putAttributes(attributes);
    } on Exception {
      // The next call carries them again.
    }
  }

  // ---- Paywalls

  /// The document that draws [placement]'s paywall: the newest live one this build can draw whole
  /// (`paywall_hash`, kept by its hash), else null: the app's own built-in paywall draws it. When
  /// the server answered and names none, nothing is published or it was switched off, and the
  /// built-in one is drawn, never a copy kept before: switching a paywall off has to work. The copy
  /// kept is for when there is no answer at all (the offerings are the last kept, or the paywall
  /// itself cannot be fetched). Never throws for a network failure.
  Future<Map<String, Object?>?> paywallDocument(String placement) async {
    await start();
    final hash = _offerings?[placement]?.paywallHash ?? '';
    if (hash.isEmpty) {
      if (_offerings?.stale != true) return null;
      return _lastGoodPaywall(placement, '');
    }
    try {
      final doc = await backend.paywall(hash);
      await _storage.write('$_kPaywallHash$placement', hash);
      return doc;
    } on Exception {
      // Fall back to the last good one: the backend serves a copy it kept by its hash without a
      // call.
    }
    return _lastGoodPaywall(placement, hash);
  }

  Future<Map<String, Object?>?> _lastGoodPaywall(String placement, String not) async {
    final last = await _storage.read('$_kPaywallHash$placement');
    if (last == null || last.isEmpty || last == not) return null;
    try {
      return await backend.paywall(last);
    } on Exception {
      return null;
    }
  }

  /// Tells the backend what happened to one opening of the paywall of [placement] (a view, not a
  /// fetch, counts for an experiment): [event] is `shown`, `purchase_started` or `closed`, [viewId]
  /// the id [AppBackend.newViewId] gave when it opened. [drawn] is false for the paywall built into
  /// the app, which is a view too, with no paywall and no hash. No experiment or arm is sent: the
  /// server works them out.
  Future<void> recordPaywallView(
    String placement, {
    required String viewId,
    required String event,
    bool drawn = true,
  }) {
    final p = _offerings?[placement];
    return backend.recordPaywallView(
      viewId: viewId,
      event: event,
      placement: placement,
      offering: p?.offering,
      paywall: drawn ? (p?.paywall ?? '') : '',
      hash: drawn ? (p?.paywallHash ?? '') : '',
    );
  }

  // ---- Links and the account

  @override
  void close() => onClose?.call();

  @override
  Future<void> signIn() async {
    final ask = onSignInRequested;
    if (ask == null) return;
    if (await ask()) await onSignedIn();
  }

  @override
  Future<void> openLink(Uri url) async {
    try {
      await _launch(url);
    } on Exception {
      // A link that does not open is not an error the purchase state carries.
    }
  }

  /// The store's own page for this plan: Apple's manage sheet, Google's prompt for the product,
  /// else the address the backend gave. A plan bought in the other store (in Google Play, and this
  /// is an iPhone) can be cancelled only there, and the store of this phone does not show it: the
  /// other store's page opens in the browser. False when nothing opened.
  Future<bool> openManage(String plan) async {
    final page = manageFallback(plan);
    try {
      if (_boughtInOtherStore(plan)) return page != null && await _launch(page);
      return await gateway.openManage(productId: productIdOfPlan(plan), fallback: page);
    } on Exception {
      return false;
    }
  }

  bool _boughtInOtherStore(String plan) {
    const stores = {'google', 'apple'};
    final bought = _view.value[plan]?.store;
    final here = gateway.kind.vendor;
    return stores.contains(bought) && stores.contains(here) && bought != here;
  }

  /// The ISO 8601 period of the plan's store product here (`P1M`), or null when the products are
  /// not known.
  String? periodOfPlan(String plan) {
    final id = productIdOfPlan(plan);
    return id == null ? null : _productOf(id)?.period;
  }

  /// The store's own text of one period's price of the plan's store product here (`€4.99`), or null
  /// when the products are not known.
  String? priceOfPlan(String plan) {
    final id = productIdOfPlan(plan);
    final price = id == null ? null : _productOf(id)?.price;
    return price == null || price.isEmpty ? null : price;
  }

  /// The store product id the plan is sold as here.
  String? productIdOfPlan(String plan) {
    final o = _offerings;
    if (o == null) return null;
    for (final p in o.placements.values) {
      for (final k in p.packages) {
        if (k.plan == plan && _productIdOf(k).isNotEmpty) return _productIdOf(k);
      }
    }
    return null;
  }

  /// The address that puts the plan right or cancels it where the store's own page cannot be
  /// opened: the backend's `fix_url`, else the store's subscription page.
  Uri? manageFallback(String plan) {
    final e = _view.value[plan];
    final fix = e?.fixUrl ?? '';
    if (fix.isNotEmpty) return Uri.tryParse(fix);
    return switch (e?.store) {
      'google' => Uri.parse('https://play.google.com/store/account/subscriptions'),
      'apple' => Uri.parse('https://apps.apple.com/account/subscriptions'),
      _ => switch (gateway.kind) {
        StoreKind.play => Uri.parse('https://play.google.com/store/account/subscriptions'),
        StoreKind.appStore ||
        StoreKind.macAppStore => Uri.parse('https://apps.apple.com/account/subscriptions'),
        StoreKind.test => null,
      },
    };
  }

  /// Whether a store may still be charging this user: a plan billed by a store runs, is in grace,
  /// on hold or paused. True too when nothing is known (offline, signed out): the user is told
  /// rather than assured.
  bool get storeMayBeCharging {
    final v = _view.value;
    final answer = v.answer;
    if (answer == null || !v.usable) return true;
    return answer.byName.values.any(
      (e) =>
          const {'google', 'apple', 'test'}.contains(e.store) &&
          e.state != 'none' &&
          e.state != 'expired',
    );
  }

  /// Takes in purchases an earlier build of the app kept in its own queue (a paid purchase the
  /// backend has not seen yet), so what was saved before an update is still sent after it. Each
  /// goes into the durable queue first (the same proof twice is one entry), and the queue is
  /// flushed. Call it once the session started, with what the old queue held, and remove the old
  /// queue after it returns: by then every entry is on disk in this one.
  Future<void> adopt(Iterable<StorePurchase> purchases) async {
    // Only the queue has to be loaded, not the network asked: start goes on in the background.
    start().ignore();
    await _queueReady.future;
    var any = false;
    for (final p in purchases) {
      if (p.proof.isEmpty) continue;
      await _queue.add(p, now: _clock(), purchase: _purchaseHint(p));
      any = true;
    }
    if (any) unawaited(flush(force: true));
  }

  /// Gives a web order's claim link to this install, then asks what the user has (`token` is the
  /// link's own). The app's deep-link plumbing calls it with the address that opened the app. A
  /// link for a plan signs in as the address the order was bought with and gives the plan to that
  /// account (the server says so with `app_claim_needs_sign_in`): the app's own sign-in state must
  /// then be read again from the backend, which [signedInByClaim] says. If nobody is signed in
  /// after a link for this install, the app's sign-in is shown next. True when the claim was
  /// accepted.
  Future<bool> handleClaimLink(Uri link) async {
    final token =
        link.queryParameters['token'] ??
        link.queryParameters['claim'] ??
        (link.pathSegments.isEmpty ? '' : link.pathSegments.last);
    if (token.isEmpty) return false;
    signedInByClaim = false;
    try {
      await backend.claim(token);
    } on YourGlobalAppError catch (e) {
      if (e.code != 'app_claim_needs_sign_in') return false;
      try {
        await backend.signInWithClaim(token);
      } on Exception {
        return false;
      }
      signedInByClaim = true;
      await onSignedIn();
      return true;
    } on Exception {
      return false;
    }
    await backend.load();
    if (backend.session == null) {
      await signIn();
    } else {
      await refreshEntitlements();
    }
    return true;
  }

  /// True after [handleClaimLink] signed somebody in (a link for a plan does): the backend holds a
  /// new sign-in the app's own account state has not seen.
  bool signedInByClaim = false;

  /// Opens a checkout for the selected package on the store's own site. Reachable only where
  /// [webCheckoutAllowed].
  @override
  Future<void> webCheckout() async {
    if (!storefrontAllowsWebCheckout) return;
    final id = selectedId;
    final pkg = packages.where((k) => k.id == id).firstOrNull;
    if (pkg == null) return;
    try {
      final out = await backend.call(
        'POST',
        'checkouts',
        body: {
          'purchase': pkg.purchase,
          if (backend.session?.id != null) 'reference': backend.session!.id,
        },
      );
      final url = Uri.tryParse(out['url'] as String? ?? '');
      if (url == null || url.scheme != 'https') {
        _setEnding(const PurchaseFailed());
        return;
      }
      await openLink(url);
    } on Exception catch (e) {
      _setEnding(PurchaseFailed(message: e is YourGlobalAppError ? e.code : '${e.runtimeType}'));
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!_stop.isCompleted) _stop.complete();
    unawaited(_sub?.cancel());
    _life?.dispose();
    _view.dispose();
    super.dispose();
  }

  /// Says where it stands. Never a proof.
  @override
  String toString() =>
      'PurchaseSession(status: ${_status.runtimeType}, ${_queue.items.length} queued)';
}

Future<bool> _launchUrl(Uri url) =>
    launcher.launchUrl(url, mode: launcher.LaunchMode.externalApplication);
