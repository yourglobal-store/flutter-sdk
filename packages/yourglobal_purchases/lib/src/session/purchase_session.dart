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
import 'package:flutter/widgets.dart'
    show
        AppLifecycleListener,
        ImageConfiguration,
        ImageStreamListener,
        Locale,
        NetworkImage,
        WidgetsBinding;
import 'package:url_launcher/url_launcher.dart' as launcher;
import 'package:yourglobal_app/yourglobal_app.dart';

import '../gateway.dart';
import '../model.dart';
import '../paywall/paywall_document.dart' show PaywallDocument, supportedSchema;
import '../paywall_event.dart';
import '../paywall_outcome.dart';
import 'purchase_queue.dart';

part 'open_paywall.dart';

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
    this.appVersion,
    this.onEvent,
    this.prefetchPictures = true,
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

  /// The version of the app (`2.4.0`), for a rule in the dashboard that asks for one. Without it such
  /// a rule never holds.
  final String? appVersion;

  /// Told what happens around a paywall, for the app's own analytics. It is never waited for, and an
  /// error in it never reaches a purchase.
  final void Function(PaywallEvent event)? onEvent;

  /// Whether the pictures of the paywalls are fetched when the session has started, so that the
  /// first paywall opens complete. An app that hands in its own pictures (`assetImage`) turns it
  /// off.
  final bool prefetchPictures;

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
  static const String _kShows = 'ygp.shows.v1';
  static const String _kSecond = 'ygp.second_offer.v1';
  static const String _kPasses = 'ygp.passes.v1';
  static const String _kDocuments = 'ygp.documents.v1';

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
  // The products with an offer that one package names, by `product/offer`.
  final Map<String, StoreProduct> _offered = {};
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
  bool _redeeming = false;

  // What the store's sheet is open for, and from where.
  ({PaywallPackage package, String? view, String? subject, OpenPaywall? from})? _buying;
  final Map<String, OpenPaywall> _openPaywalls = {};

  // When the app opened a paywall by itself, by placement; the offerings that were shown as a second
  // offer; the last time the user closed a paywall and bought nothing.
  Map<String, List<DateTime>> _shows = {};
  Set<String> _secondSeen = {};
  DateTime? _lastNo;

  // The purchase of the last pass this phone bought, by plan.
  Map<String, String> _passes = {};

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
  List<QueuedPurchase> get queued => [
    for (final q in _queue.items)
      if (!q.honoured) q,
  ];

  /// What the last restore found.
  @override
  RestoreOutcome? get lastRestore => _lastRestore;

  @override
  StoreKind get storeKind => gateway.kind;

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
  List<PaywallPackage> get packages => _packagesOf(_currentPlacement);

  List<PaywallPackage> _packagesOf(Placement? p, {String? subject}) => [
    for (final pkg in p?.packages ?? const <OfferingPackage>[])
      PaywallPackage(
        id: pkg.id,
        purchase: pkg.purchase,
        plan: pkg.plan,
        days: pkg.subscription ? 0 : pkg.days,
        uses: pkg.uses,
        // Bought for one result of the app: with none named the backend could not give it, so it is
        // not for sale.
        product: pkg.consumable && !pkg.belongsToUser && subject == null ? null : _productFor(pkg),
      ),
  ];

  @override
  bool get productsLoaded => _productsLoaded;

  @override
  String? get selectedId => _selectedOf(_currentPlacement, _selected);

  static String? _selectedOf(Placement? p, String? chosen) {
    if (p == null) return null;
    if (chosen != null && p.packages.any((k) => k.id == chosen)) return chosen;
    if (p.selected.isNotEmpty && p.packages.any((k) => k.id == p.selected)) return p.selected;
    return p.packages.isEmpty ? null : p.packages.first.id;
  }

  @override
  void select(String packageId) {
    if (_selected == packageId) return;
    _selected = packageId;
    _emit(
      PaywallEventType.packageSelected,
      package: packages.where((k) => k.id == packageId).firstOrNull,
    );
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
      ..._allPackages.map((k) => k.plan).where((s) => s.isNotEmpty),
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
    unawaited(_prefetch());
  }

  /// While the app is in the background a purchase can be approved and a plan can end, so the
  /// session looks again when the user comes back: at most once a minute, but always at once for a
  /// purchase that waits.
  void _watchReturn() {
    if (_life != null) return;
    try {
      _life = AppLifecycleListener(
        onResume: () {
          if (_redeeming) {
            // A code redeemed outside the app is an ordinary purchase the store has to be asked for.
            _redeeming = false;
            gateway.restore().ignore();
          }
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
    final shows = _decode(await _storage.read(_kShows));
    _shows = {
      if (shows is Map)
        for (final e in shows.entries)
          if (e.value is List)
            '${e.key}': [for (final t in e.value as List) ?DateTime.tryParse('$t')],
    };
    final second = _decode(await _storage.read(_kSecond));
    _secondSeen = {if (second is List) ...second.whereType<String>()};
    final passes = _decode(await _storage.read(_kPasses));
    _passes = {
      if (passes is Map)
        for (final e in passes.entries)
          if (e.value is String) '${e.key}': e.value as String,
    };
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
    final waiting = _queue.unanswered;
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
    await _askOfferings();
    if (!_available) {
      _productsLoaded = true;
      if (_status is PurchaseIdle) _status = const PurchaseNoStore();
    } else if (_status is PurchaseNoStore) {
      _status = const PurchaseIdle();
    }
    await _askProducts();
    _notify();
  }

  /// Asks the backend what is offered. With nothing kept and no network the packages stay empty and
  /// the products unloaded, so the paywall says so and offers Retry.
  Future<void> _askOfferings() async {
    try {
      _offerings = await backend.offerings(
        country: _country,
        locale: _localeTag,
        appVersion: appVersion,
        schema: supportedSchema,
      );
    } on Exception {
      // The offerings kept stay.
    }
  }

  /// Asks the store for every product that is offered, and for the offers that packages name.
  Future<void> _askProducts() async {
    if (!_available || _offerings == null) return;
    final packages = _allPackages.toList();
    final ids = <String>{
      for (final k in packages)
        if (_productIdOf(k).isNotEmpty) _productIdOf(k),
    };
    try {
      final found = ids.isEmpty ? const <StoreProduct>[] : await gateway.queryProducts(ids);
      final offered = <String, StoreProduct>{};
      if (gateway case final NamesOffers named) {
        for (final k in packages) {
          final key = _offerKeyOf(k);
          if (key == null || offered.containsKey(key)) continue;
          final product = await named.withOffer(_productIdOf(k), _offerIdOf(k));
          if (product != null) offered[key] = product;
        }
      }
      _products
        ..clear()
        ..addEntries(found.map((p) => MapEntry(p.id, p)));
      _offered
        ..clear()
        ..addAll(offered);
    } on Exception {
      _products.clear();
      _offered.clear();
    }
    // The store answered, or said it cannot: either way the paywall is no longer waiting.
    _productsLoaded = true;
  }

  /// Every package of every placement, those of a second offer too.
  Iterable<OfferingPackage> get _allPackages sync* {
    for (final p in _offerings?.placements.values ?? const <Placement>[]) {
      yield* p.packages;
      yield* p.onClose?.packages ?? const [];
    }
  }

  String _offerIdOf(OfferingPackage k) =>
      gateway.kind.vendor == 'google' ? k.googleOffer : k.appleOffer;

  String? _offerKeyOf(OfferingPackage k) {
    final id = _productIdOf(k), offer = _offerIdOf(k);
    return id.isEmpty || offer.isEmpty ? null : '$id/$offer';
  }

  /// The product of a package: with the offer it names when the store gives this user that offer,
  /// and otherwise as the store sells it to them.
  StoreProduct? _productFor(OfferingPackage k) {
    final p = _offered[_offerKeyOf(k)] ?? _products[_productIdOf(k)];
    if (p == null || p.period == null || k.subscription) return p;
    // The test store knows a product by its id alone, and calls each one a month: what the offering
    // sells once has no period, and never reads as if it renews.
    return StoreProduct(
      id: p.id,
      title: p.title,
      price: p.price,
      rawPrice: p.rawPrice,
      currencyCode: p.currencyCode,
      description: p.description,
    );
  }

  StoreProduct? _productOf(String productId) =>
      _products[productId] ??
      _products.values.where((p) => _sameProduct(p.id, productId)).firstOrNull;

  String _productIdOf(OfferingPackage k) => _idAt(gateway.kind, k);

  /// The id [store] sells [k] by. The test store sells whatever it is asked for, so an app that is on
  /// Google Play alone can be tried in it as well.
  static String _idAt(StoreKind store, OfferingPackage k) {
    if (store.vendor == 'google') return k.google;
    return store == StoreKind.test && k.apple.isEmpty ? k.google : k.apple;
  }

  static bool _sameProduct(String packageProduct, String productId) =>
      packageProduct.isNotEmpty &&
      (packageProduct == productId ||
          packageProduct.startsWith('$productId:') ||
          packageProduct.split(':').first == productId.split(':').first);

  /// The manifest purchases a store product id can be. A Play update carries the subscription id
  /// (`plus`), not the base plan (`plus:monthly`), because Play does not say which was bought: so
  /// more than one package may match, and the exact id comes first.
  List<String> _purchaseIdsFor(String productId, StoreKind store) {
    String idOf(OfferingPackage k) => _idAt(store, k);
    final all = _allPackages.toList();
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

  /// Whether [p] is what the store's sheet was opened for, now or while its payment is pending.
  bool _isBuying(StorePurchase p) =>
      (_status is PurchaseBuying || _status is PurchasePending) &&
      _sameProduct(_buying?.package.product?.id ?? '', p.productId);

  /// The purchase an update is, when it is certain: the package the session was buying, or the only
  /// package that matches.
  String? _purchaseHint(StorePurchase p) {
    if (_isBuying(p)) return _buying!.package.purchase;
    final ids = _purchaseIdsFor(p.productId, p.store);
    return ids.length == 1 ? ids.single : null;
  }

  OfferingPackage? _packageOfPurchase(String purchase) =>
      _allPackages.where((k) => k.purchase == purchase).firstOrNull;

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
    final waiting = _queue.unanswered;
    _setStatus(waiting.isEmpty ? s : _waitingStatus(waiting));
  }

  /// The store said no, or the user did, before any money moved.
  void _fail(PurchaseFailed s) {
    _emit(
      s.cancelled ? PaywallEventType.purchaseCancelled : PaywallEventType.purchaseFailed,
      from: _buying?.from,
      package: _buying?.package,
    );
    _buying = null;
    _setEnding(s);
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
        if (_status is! PurchasePending) {
          _emit(PaywallEventType.purchasePending, from: _buying?.from, package: _buying?.package);
        }
        if (_queue.unanswered.isEmpty) _setStatus(const PurchasePending());
      case StorePurchaseStatus.canceled:
        if (_status is PurchasePending || _status is PurchaseBuying || _status is PurchaseIdle) {
          _fail(const PurchaseFailed(cancelled: true));
        }
      case StorePurchaseStatus.error:
        _fail(PurchaseFailed(message: p.errorMessage));
      case StorePurchaseStatus.purchased:
      case StorePurchaseStatus.restored:
        // A store's proof is never empty. A gateway of the app's own may send none for a test
        // purchase, which the backend takes for who is signed in.
        if (p.proof.isEmpty && p.store != StoreKind.test) return;
        // Written before anything else is done with it: the process may die in the next call, and
        // the store will not say it again.
        final purchase = _purchaseHint(p);
        final package = purchase == null ? null : _packageOfPurchase(purchase);
        final buying = _isBuying(p) ? _buying : null;
        final bought =
            p.status == StorePurchaseStatus.purchased &&
            (buying != null || (_buying == null && _status is PurchasePending));
        final q = await _queue.add(
          p,
          now: _clock(),
          purchase: purchase,
          viewId: buying?.view,
          held: package != null && !package.belongsToUser,
          boughtAgain: package?.boughtAgain ?? false,
          bought: bought,
          subject: buying?.subject,
        );
        if (q.honoured) {
          // The store holds one the backend honoured before. Somebody who asked for it gets the
          // backend's answer again, which may be about another account now; for the rest the store
          // is told at once.
          final asked = _restoring || buying != null;
          await _queue.update(
            q.copyWith(honoured: !asked, bought: q.bought && !asked, clearNextTry: true),
          );
        }
        if (buying != null) _buying = null;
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

  /// Names the paywall view a purchase made now comes from: the UUID of the opening
  /// (`AppBackend.newViewId`). A purchase bought while it is set carries it to `me/purchases`, also
  /// after a restart. For an app that draws its own paywall; the ones of this package do it
  /// themselves.
  set paywallView(String? viewId) => _paywallView = viewId;

  /// Buys the selected package.
  @override
  Future<void> buy() async {
    final id = selectedId;
    if (id != null) await buyPackage(id);
  }

  /// Buys [packageId] of the placement shown. Does nothing while a purchase is open.
  Future<void> buyPackage(String packageId) async {
    final package = packages.where((k) => k.id == packageId).firstOrNull;
    if (package != null) await _buy(package);
  }

  Future<void> _buy(PaywallPackage package, {OpenPaywall? from}) async {
    final product = package.product;
    if (_status.isOpen || _buyBusy || product == null) return;
    _buyBusy = true;
    _buying = (
      package: package,
      view: from?.viewId ?? _paywallView,
      subject: from?.subject,
      from: from,
    );
    try {
      // A pack belongs to the install, so nobody has to sign in for one, and the store is told of no
      // account.
      final held = _packageOfPurchase(package.purchase)?.belongsToUser == false;
      String? account;
      if (!held) {
        final before = backend.session?.id;
        account = await _accountForBuying();
        if (account == null) return;
        // They signed in on the way, and have this plan already: the store would charge them for a
        // second subscription.
        if (before != account && product.isSubscription && _view.value.isActive(package.plan)) {
          _setStatus(PurchaseEntitled(plan: package.plan));
          return;
        }
      }
      from?._begin();
      _setStatus(PurchaseBuying(package.id));
      _emit(PaywallEventType.purchaseStarted, from: from, package: package);
      try {
        final accepted = await gateway.buy(product, accountId: account);
        // The store would not open its sheet: nothing the user did wrong, and nothing to say.
        if (!accepted && _status is PurchaseBuying) _setStatus(const PurchaseIdle());
      } on Exception catch (e) {
        _fail(PurchaseFailed(message: '${e.runtimeType}'));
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
    _buying = (package: pkg, view: _paywallView, subject: null, from: null);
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
        _fail(PurchaseFailed(message: '${e.runtimeType}'));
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
    await _tellStore(force: force, asOf: asOf);
    var waiting = _queue.unanswered;
    if (waiting.isEmpty) {
      _scheduleRetry();
      return;
    }
    final open = waiting.where(_canAsk).toList();
    if (open.isEmpty) {
      // Paid, and nobody is signed in to give it to: it waits, and `flush` after the sign-in goes
      // on.
      _setStatus(_waitingStatus(waiting));
      _scheduleRetry();
      return;
    }
    _outcome = null;
    final at = asOf ?? _clock();
    for (final q in open) {
      final cur = _queue.items.where((e) => e.proof == q.proof).firstOrNull;
      if (cur == null || cur.refused) continue;
      if (!force && cur.nextTry != null && cur.nextTry!.isAfter(at)) continue;
      _setStatus(const PurchaseVerifying());
      await _verify(cur);
      if (_disposed) return;
    }
    waiting = _queue.unanswered;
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

  /// Whether [q] can be worked on now: what is a user's needs one signed in, unless only the store
  /// has to be told.
  bool _canAsk(QueuedPurchase q) => q.held || q.honoured || backend.session != null;

  /// Tells the store about what the backend honoured and the store could not hear at the time. The
  /// user has it already, so the status does not move.
  Future<void> _tellStore({required bool force, DateTime? asOf}) async {
    final at = asOf ?? _clock();
    for (final q in _queue.items.where((q) => q.honoured).toList()) {
      if (!force && q.nextTry != null && q.nextTry!.isAfter(at)) continue;
      if (await _finish(q)) {
        await _queue.remove(q.proof);
      } else {
        await _defer(q);
      }
      if (_disposed) return;
    }
  }

  /// Whether the store took the word that [q] was honoured.
  Future<bool> _finish(QueuedPurchase q) async {
    try {
      await gateway.finish(q.toStorePurchase()).timeout(requestTimeout);
      return true;
    } on Exception {
      return false;
    }
  }

  /// Gives the purchase [c] to the backend by the route it belongs to. A phone that does not know the
  /// package (the offering changed since) tries the other one when the backend says so.
  Future<Map<String, Object?>> _give(String c, QueuedPurchase q, {required bool held}) async {
    Future<Map<String, Object?>> send(bool held) =>
        (held
                ? backend.verifyPurchase(
                    c,
                    q.store.platform,
                    q.proof,
                    subject: q.subject,
                    viewId: q.viewId,
                  )
                : backend.redeemPass(c, q.store.platform, q.proof, viewId: q.viewId))
            .timeout(requestTimeout);
    try {
      return await send(held);
    } on YourGlobalAppError catch (e) {
      final other = held ? 'app_purchase_is_pass' : 'app_pass_unknown';
      if (e.code != other || _packageOfPurchase(c) != null) rethrow;
      return send(!held);
    }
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
        body = await _give(c, q, held: !(_packageOfPurchase(c)?.belongsToUser ?? !q.held));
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
    // 200. Only now is the store told it was honoured, and that a pass or a pack was used up. When
    // the store cannot be told, the user still has what they paid for, and it is told later.
    final pkg = _packageOfPurchase(accepted);
    final again = pkg?.boughtAgain ?? q.boughtAgain;
    final given = q.copyWith(purchase: accepted, boughtAgain: again, honoured: true, attempts: 0);
    if (await _finish(given)) {
      await _queue.remove(q.proof);
    } else {
      await _defer(given);
    }
    // Only a subscription can be changed into another one.
    if (!again && !q.held) await _queue.setCurrent(q.toStorePurchase());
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
    // A pass the store still held from before, and that has run out since, gives nothing any more.
    final until = again ? DateTime.tryParse('${body['until'] ?? ''}') : null;
    final over = until != null && !until.isAfter(now());
    _outcome = body['held'] == false || over
        ? const PurchaseIdle()
        : PurchaseEntitled(plan: plan, provisional: provisional, purchase: accepted);
    if (pkg != null && pkg.days > 0 && plan.isNotEmpty && _passes[plan] != accepted) {
      _passes[plan] = accepted;
      await _storage.write(_kPasses, jsonEncode(_passes));
    }
    await refreshEntitlements();
    if (q.bought && !over) {
      final from = _openPaywalls[q.viewId];
      from?._boughtPurchase = accepted;
      _emit(
        PaywallEventType.purchased,
        from: from,
        viewId: q.viewId,
        package: pkg == null
            ? PaywallPackage(id: '', purchase: accepted, plan: plan)
            : _asSold(pkg, from),
      );
    }
  }

  /// The package as the paywall it was bought on drew it, or as it is sold now.
  PaywallPackage _asSold(OfferingPackage k, OpenPaywall? from) =>
      from?.packages.where((p) => p.purchase == k.purchase).firstOrNull ??
      PaywallPackage(
        id: k.id,
        purchase: k.purchase,
        plan: k.plan,
        days: k.subscription ? 0 : k.days,
        uses: k.uses,
        product: _productFor(k),
      );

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
    if (q.bought) {
      final package = q.purchase == null ? null : _packageOfPurchase(q.purchase!);
      _emit(
        PaywallEventType.purchaseRefused,
        from: _openPaywalls[q.viewId],
        viewId: q.viewId,
        package: package == null ? null : _asSold(package, _openPaywalls[q.viewId]),
      );
    }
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
      if (q.refused || q.nextTry == null || !_canAsk(q)) continue;
      if (next == null || q.nextTry!.isBefore(next)) next = q.nextTry;
    }
    return next;
  }

  Future<void> _retryLoop() async {
    try {
      while (!_disposed) {
        final next = _nextTry();
        if (next == null) break;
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
      if (_lastRestore == RestoreOutcome.found) _emit(PaywallEventType.restored);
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
    await _askOfferings();
    // This user may be offered something the store was not asked about yet.
    if (_allPackages.any((k) => _productIdOf(k).isNotEmpty && _productFor(k) == null)) {
      await _askProducts();
    }
    _notify();
    await refreshEntitlements();
    await flush();
    unawaited(_prefetch());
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
  ///
  /// With [secondOffer] it is the document of the placement's second offer.
  Future<Map<String, Object?>?> paywallDocument(
    String placement, {
    bool secondOffer = false,
  }) async {
    await start();
    final place = _offerings?[placement];
    final hash = (secondOffer ? place?.onClose : place)?.paywallHash ?? '';
    final kept = secondOffer ? '$placement.second' : placement;
    if (hash.isEmpty) {
      if (_offerings?.stale != true) return null;
      return _lastGoodPaywall(kept, '');
    }
    try {
      final doc = await backend.paywall(hash);
      await _storage.write('$_kPaywallHash$kept', hash);
      return doc;
    } on Exception {
      // Fall back to the last good one: the backend serves a copy it kept by its hash without a
      // call.
    }
    return _lastGoodPaywall(kept, hash);
  }

  /// Fetches the documents of every placement and then the pictures of their first screens, so that
  /// the first paywall opens from the phone. Quietly: what fails is fetched when it is opened.
  Future<void> _prefetch() async {
    final offerings = _offerings;
    if (_disposed || offerings == null || offerings.stale) return;
    final documents = <Map<String, Object?>>[];
    final hashes = <String>{};
    for (final p in offerings.placements.values) {
      for (final (place, kept) in [(p, p.name), (p.onClose, '${p.name}.second')]) {
        final hash = place?.paywallHash ?? '';
        if (hash.isEmpty) continue;
        try {
          if (hashes.add(hash)) documents.add(await backend.paywall(hash));
          await _storage.write('$_kPaywallHash$kept', hash);
        } on Exception {
          // Fetched when it is opened.
        }
        if (_disposed) return;
      }
    }
    try {
      // A paywall that is not used any more does not stay on the phone for ever.
      final before = _decode(await _storage.read(_kDocuments));
      if (before is List) {
        for (final old in before.whereType<String>()) {
          if (!hashes.contains(old)) await _storage.write('yg.paywall.$old', null);
        }
      }
      if (hashes.isNotEmpty || before != null) {
        await _storage.write(_kDocuments, jsonEncode(hashes.toList()));
      }
    } on Exception {
      // Tidied the next time.
    }
    if (prefetchPictures) documents.forEach(_prefetchPictures);
  }

  void _prefetchPictures(Map<String, Object?> json) {
    try {
      final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
      for (final asset in PaywallDocument.parse(json).firstPictures(dark: dark).take(3)) {
        NetworkImage('${backend.assetUrl(asset)}')
            .resolve(ImageConfiguration.empty)
            .addListener(ImageStreamListener((_, _) {}, onError: (_, _) {}));
      }
    } on Object {
      // A plain Dart test draws no pictures.
    }
  }

  // ---- Whether a paywall opens

  /// Why the paywall of [placement] would not be drawn now, or null when it would be. [plan] is the
  /// plan that makes it unneeded, as in `presentPaywallIfNeeded`. With [askedFor] false the app wants
  /// to open it by itself, and then the placement's limit counts, and so does a paywall the user
  /// closed less than a day ago.
  PaywallNotShownReason? whyNotShown(String placement, {String? plan, bool askedFor = true}) {
    if (plan != null) {
      if (_view.value.isActive(plan)) return PaywallNotShownReason.alreadyHasPlan;
      if (_status.isOpen) return PaywallNotShownReason.purchaseOpen;
    }
    final offerings = _offerings;
    if (offerings == null) return PaywallNotShownReason.notLoaded;
    final place = offerings[placement];
    if (place == null || place.isEmpty || place.packages.isEmpty) {
      return PaywallNotShownReason.nothingOffered;
    }
    return !askedFor && _shownEnough(place) ? PaywallNotShownReason.limitReached : null;
  }

  /// Whether the paywall of [placement] would be drawn now, without drawing it: for a lock, a badge
  /// or a button that is only there when there is something behind it. [start] has to have run; a
  /// listener of the session hears when the answer can be another.
  bool wouldShow(String placement, {String? plan, bool askedFor = true}) =>
      whyNotShown(placement, plan: plan, askedFor: askedFor) == null;

  bool _shownEnough(Placement p) {
    final at = _clock(), no = _lastNo;
    if (no != null && at.difference(no).abs() < const Duration(days: 1)) return true;
    final limit = p.limit;
    if (limit == null) return false;
    final since = at.subtract(Duration(days: limit.days));
    return (_shows[p.name] ?? const []).where((t) => t.isAfter(since)).length >= limit.times;
  }

  void _saidNo() => _lastNo = _clock();

  /// Notes that the app opened the paywall of [placement] by itself.
  @internal
  Future<void> noteShown(String placement) async {
    final at = _clock().toUtc();
    // A limit is at most a year long.
    final since = at.subtract(const Duration(days: 366));
    _shows[placement] = [...?_shows[placement]?.where((t) => t.isAfter(since)), at];
    await _storage.write(
      _kShows,
      jsonEncode({
        for (final e in _shows.entries) e.key: [for (final t in e.value) t.toIso8601String()],
      }),
    );
  }

  /// Whether the second offer of [placement] is still to be shown: there is one, it has something
  /// this phone can sell, and this phone never showed that offering as a second offer.
  @internal
  bool hasSecondOffer(String placement) {
    final second = _offerings?[placement]?.onClose;
    final offering = second?.offering;
    return offering != null &&
        !_secondSeen.contains(offering) &&
        _packagesOf(second).any((k) => k.product != null);
  }

  /// Notes that the second offer of [placement] was shown.
  @internal
  Future<void> noteSecondOffer(String placement) async {
    final offering = _offerings?[placement]?.onClose?.offering;
    if (offering == null || !_secondSeen.add(offering)) return;
    await _storage.write(_kSecond, jsonEncode(_secondSeen.toList()));
  }

  // ---- What the app is told

  void _emit(PaywallEventType type, {OpenPaywall? from, PaywallPackage? package, String? viewId}) {
    final tell = onEvent;
    if (tell == null) return;
    final place = from?.placement;
    final product = package?.product;
    try {
      tell(
        PaywallEvent(
          type: type,
          store: gateway.kind,
          placement: from?.placementName,
          offering: place?.offering,
          paywall: from != null && from._drawnFromDocument ? place?.paywall : null,
          secondOffer: from?.secondOffer ?? false,
          viewId: from?.viewId ?? viewId,
          package: package == null || package.id.isEmpty ? null : package.id,
          purchase: package?.purchase,
          plan: package == null || package.plan.isEmpty ? null : package.plan,
          price: product?.rawPrice,
          currency: product?.currencyCode,
          offer: product?.intro?.kind,
        ),
      );
    } on Object catch (e) {
      debugPrint('PurchaseSession: onEvent threw (${e.runtimeType})');
    }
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

  /// The store product id the plan is sold as here: a subscription before a pass.
  String? productIdOfPlan(String plan) {
    final sold = _allPackages.where((k) => k.plan == plan && _productIdOf(k).isNotEmpty);
    final first = sold.where((k) => k.subscription).firstOrNull ?? sold.firstOrNull;
    return first == null ? null : _productIdOf(first);
  }

  // ---- A pass

  @override
  DateTime? planEnds(String plan) {
    final e = _view.value[plan];
    return e != null && _view.value.isActive(plan) ? e.untilTime : null;
  }

  /// When the pass that gives [plan] ends, once that is near: a tenth of its days before, and at most
  /// two weeks (three days for a month's, two weeks for a year's). Null before then, for a pass
  /// shorter than two weeks, and for a plan that is not a pass: a subscription renews or was
  /// cancelled, a trial has its own words.
  DateTime? passEnding(String plan) {
    final e = _view.value[plan];
    if (e == null || !_view.value.isActive(plan) || e.renews || e.state != 'active' || e.isTrial) {
      return null;
    }
    if (!const {'google', 'apple', 'test', 'web'}.contains(e.store)) return null;
    final until = e.untilTime;
    if (until == null) return null;
    final days = passAgain(plan)?.days ?? 30;
    final lead = days < 14 ? 0 : min(days ~/ 10, 14);
    final left = until.difference(now());
    return left > Duration.zero && left <= Duration(days: lead) ? until : null;
  }

  /// The pass of [plan] that is sold here: the one this phone bought last, else the first that is
  /// offered. Null when none is.
  PaywallPackage? passAgain(String plan) {
    final sold = _allPackages.where(
      (k) => k.plan == plan && k.days > 0 && !k.subscription && _productFor(k) != null,
    );
    final again = sold.where((k) => k.purchase == _passes[plan]).firstOrNull ?? sold.firstOrNull;
    return again == null ? null : _asSold(again, null);
  }

  /// Buys the pass of [passAgain]. Its days count from the end of the one that runs.
  Future<void> buyPassAgain(String plan) async {
    final package = passAgain(plan);
    if (package != null) await _buy(package);
  }

  // ---- Codes and coins

  /// Whether the store of this phone has a place to redeem a code.
  bool get canRedeemCode => gateway is RedeemsCodes && gateway.kind != StoreKind.test;

  /// Opens the store's own place to redeem a code: Apple's sheet on an iPhone, the store's page on
  /// Android and on a Mac. What the code gives arrives like any purchase. False when nothing opened.
  Future<bool> redeemCode() async {
    final store = gateway;
    if (store is! RedeemsCodes) return false;
    _redeeming = gateway.kind != StoreKind.appStore;
    try {
      return await (store as RedeemsCodes).redeemCode();
    } on Exception {
      return false;
    }
  }

  /// The user's coins and credits, as the backend keeps them. Empty for an app that has none, and
  /// when the backend cannot be reached.
  Future<List<({String key, String name, int balance})>> balances() async {
    if (backend.session == null) return const [];
    try {
      return await backend.currencyList();
    } on Exception {
      return const [];
    }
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
      final purchase = _purchaseHint(p);
      final package = purchase == null ? null : _packageOfPurchase(purchase);
      await _queue.add(
        p,
        now: _clock(),
        purchase: purchase,
        held: package != null && !package.belongsToUser,
        boughtAgain: package?.boughtAgain ?? p.boughtAgain,
      );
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
  Future<void> webCheckout() => _webCheckout(packages.where((k) => k.id == selectedId).firstOrNull);

  Future<void> _webCheckout(PaywallPackage? pkg) async {
    if (!storefrontAllowsWebCheckout || pkg == null) return;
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
