// The purchases the store took money for and the backend has not honoured yet, kept in the storage
// the app supplies.
//
// Why a queue on disk: the window that matters is the one where the phone is offline or the backend
// is down. The store has the money, nothing has been acknowledged, and Play does not replay a
// purchase it thinks is handled. So the proof is written BEFORE the first call to the backend, and
// leaves only after the backend said 200 (or the user is told it was refused, and even then it
// stays, marked, for a retry). Sign-out never clears it: the keys here are the package's own
// (`ygp.`), which `AppBackend.signOut` does not touch.
//
// The proof is a bearer credential. It is written here and sent to the backend, and it is in no
// status, log line, exception text or `toString` (below): a log of the queue shows what it holds,
// never what it is worth.

import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:yourglobal_app/yourglobal_app.dart' show AppStorage;

import '../model.dart';

/// One paid purchase waiting for the backend, or for the store to hear that it was honoured.
class QueuedPurchase {
  const QueuedPurchase({
    required this.productId,
    required this.proof,
    required this.store,
    required this.reference,
    required this.queuedAt,
    this.purchase,
    this.orderId,
    this.accountId,
    this.attempts = 0,
    this.nextTry,
    this.refused = false,
    this.refusalCode = '',
    this.anotherAccount = false,
    this.viewId,
    this.attemptId = '',
    this.held = false,
    this.boughtAgain = false,
    this.bought = false,
    this.honoured = false,
    this.subject,
  });

  final String productId;

  /// The store's proof: a bearer credential. Never in a string.
  final String proof;
  final StoreKind store;

  /// A short number a user can read out to support. It is not derived from the proof.
  final String reference;
  final DateTime queuedAt;

  /// The manifest's purchase this product is, when it was known at the time.
  final String? purchase;
  final String? orderId;
  final String? accountId;

  /// How many times the backend was asked and did not answer.
  final int attempts;

  /// The earliest the next ask is made; null means now.
  final DateTime? nextTry;

  /// The backend said no. The proof is kept, and asked again only when the user says so.
  final bool refused;
  final String refusalCode;
  final bool anotherAccount;

  /// The paywall view this purchase came from (the UUID `AppBackend.newViewId` made when the
  /// paywall opened), kept here so a retry after a restart still carries it. Null when the purchase
  /// did not come from a paywall.
  final String? viewId;

  /// It is held by this install and not by a user: a pack, or something unlocked once. It goes to
  /// `POST purchases` and needs nobody signed in.
  final bool held;

  /// The product is bought again and again, so the store is told that this one was used up. Kept
  /// here, because the package may be gone from the offering by the time the backend answers.
  final bool boughtAgain;

  /// This phone bought it, as opposed to a renewal or a restore the store handed over.
  final bool bought;

  /// The backend honoured it: the user has what they paid for. It is only kept because the store
  /// could not be told yet, and that is asked again without a word to the user.
  final bool honoured;

  /// The job of the app it was bought for, for a purchase that is for one result.
  final String? subject;

  /// The number the backend kept the refused attempt under, when it said one: what a support
  /// conversation carries instead of [reference].
  final String attemptId;

  /// What to read out to support: the server's attempt number when it gave one, else the phone's
  /// own reference.
  String get supportNumber => attemptId.isNotEmpty ? attemptId : reference;

  QueuedPurchase copyWith({
    String? purchase,
    int? attempts,
    DateTime? nextTry,
    bool clearNextTry = false,
    bool? refused,
    String? refusalCode,
    bool? anotherAccount,
    String? attemptId,
    bool? boughtAgain,
    bool? bought,
    bool? honoured,
  }) => QueuedPurchase(
    productId: productId,
    proof: proof,
    store: store,
    reference: reference,
    queuedAt: queuedAt,
    purchase: purchase ?? this.purchase,
    orderId: orderId,
    accountId: accountId,
    attempts: attempts ?? this.attempts,
    nextTry: clearNextTry ? null : (nextTry ?? this.nextTry),
    refused: refused ?? this.refused,
    refusalCode: refusalCode ?? this.refusalCode,
    anotherAccount: anotherAccount ?? this.anotherAccount,
    viewId: viewId,
    attemptId: attemptId ?? this.attemptId,
    held: held,
    boughtAgain: boughtAgain ?? this.boughtAgain,
    bought: bought ?? this.bought,
    honoured: honoured ?? this.honoured,
    subject: subject,
  );

  /// What the gateway needs to finish it: the proof is the gateway's own.
  StorePurchase toStorePurchase() => StorePurchase(
    productId: productId,
    proof: proof,
    status: StorePurchaseStatus.purchased,
    store: store,
    orderId: orderId,
    accountId: accountId,
    needsFinish: true,
    boughtAgain: boughtAgain,
  );

  Map<String, Object?> toJson() => {
    'product_id': productId,
    'proof': proof,
    'store': store.name,
    'reference': reference,
    'queued_at': queuedAt.toUtc().toIso8601String(),
    if (purchase != null) 'purchase': purchase,
    if (orderId != null) 'order_id': orderId,
    if (accountId != null) 'account_id': accountId,
    'attempts': attempts,
    if (nextTry != null) 'next_try': nextTry!.toUtc().toIso8601String(),
    if (refused) 'refused': true,
    if (refusalCode.isNotEmpty) 'refusal_code': refusalCode,
    if (anotherAccount) 'another_account': true,
    if (viewId != null) 'view_id': viewId,
    if (attemptId.isNotEmpty) 'attempt_id': attemptId,
    if (held) 'held': true,
    if (boughtAgain) 'bought_again': true,
    if (bought) 'bought': true,
    if (honoured) 'honoured': true,
    if (subject != null) 'subject': subject,
  };

  static QueuedPurchase? fromJson(Object? v) {
    if (v is! Map) return null;
    final product = v['product_id'], proof = v['proof'], reference = v['reference'];
    if (product is! String || proof is! String || proof.isEmpty || reference is! String) {
      return null;
    }
    final store = StoreKind.values.where((s) => s.name == v['store']).firstOrNull ?? StoreKind.test;
    return QueuedPurchase(
      productId: product,
      proof: proof,
      store: store,
      reference: reference,
      queuedAt:
          DateTime.tryParse('${v['queued_at']}') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      purchase: v['purchase'] as String?,
      orderId: v['order_id'] as String?,
      accountId: v['account_id'] as String?,
      attempts: (v['attempts'] as num?)?.toInt() ?? 0,
      nextTry: DateTime.tryParse('${v['next_try'] ?? ''}'),
      refused: v['refused'] == true,
      refusalCode: v['refusal_code'] as String? ?? '',
      anotherAccount: v['another_account'] == true,
      viewId: v['view_id'] as String?,
      attemptId: v['attempt_id'] as String? ?? '',
      held: v['held'] == true,
      boughtAgain: v['bought_again'] == true,
      bought: v['bought'] == true,
      honoured: v['honoured'] == true,
      subject: v['subject'] as String?,
    );
  }

  /// Says what it is and how it stands. Never the proof.
  @override
  String toString() =>
      'QueuedPurchase($productId via ${store.name}, ref $reference, attempts $attempts${refused ? ', refused $refusalCode' : ''}${honoured ? ', honoured' : ''})';
}

/// The durable list. One instance per session; reads once, writes through, one write at a time.
class PurchaseQueue {
  PurchaseQueue(this._storage, {Random? random}) : _random = random ?? Random.secure();

  static const String _kQueue = 'ygp.queue.v1';
  static const String _kCurrent = 'ygp.current.v1';

  final AppStorage _storage;
  final Random _random;
  final List<QueuedPurchase> _items = [];
  StorePurchase? _current;
  Future<void> _writing = Future<void>.value();
  bool _loaded = false;

  /// What waits, oldest first.
  List<QueuedPurchase> get items => List.unmodifiable(_items);

  /// What the backend has not answered: paid for, and neither honoured nor refused.
  List<QueuedPurchase> get unanswered => [
    for (final q in _items)
      if (!q.refused && !q.honoured) q,
  ];

  /// The store purchase the user's plan stands on, as last seen: what a plan change replaces. A
  /// proof, kept here only.
  StorePurchase? get current => _current;

  /// Reads what earlier runs kept. A blob that does not read costs the retry, not the app. When the
  /// storage cannot be read this throws, and the next call reads again: an empty list would be
  /// written over the purchases that were kept.
  Future<void> load() async {
    if (_loaded) return;
    _items.clear();
    try {
      final raw = await _storage.read(_kQueue);
      final v = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      if (v is List) {
        for (final e in v) {
          final q = QueuedPurchase.fromJson(e);
          if (q != null && !_items.any((i) => i.proof == q.proof)) _items.add(q);
        }
      }
    } on FormatException {
      _items.clear();
    }
    try {
      final raw = await _storage.read(_kCurrent);
      final v = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      if (v is Map && v['proof'] is String && v['product_id'] is String) {
        _current = StorePurchase(
          productId: v['product_id'] as String,
          proof: v['proof'] as String,
          status: StorePurchaseStatus.purchased,
          store: StoreKind.values.where((s) => s.name == v['store']).firstOrNull ?? StoreKind.test,
          orderId: v['order_id'] as String?,
          accountId: v['account_id'] as String?,
          needsFinish: false,
        );
      }
    } on FormatException {
      _current = null;
    }
    _loaded = true;
  }

  /// Puts [p] in the queue before anything else is done with it. The same proof twice is one entry.
  Future<QueuedPurchase> add(
    StorePurchase p, {
    required DateTime now,
    String? purchase,
    String? viewId,
    bool held = false,
    bool boughtAgain = false,
    bool bought = false,
    String? subject,
  }) async {
    final before = _items.where((i) => i.proof == p.proof).firstOrNull;
    if (before != null) return before;
    final q = QueuedPurchase(
      productId: p.productId,
      proof: p.proof,
      store: p.store,
      reference: _reference(),
      queuedAt: now.toUtc(),
      purchase: purchase,
      orderId: p.orderId,
      accountId: p.accountId,
      viewId: viewId,
      held: held,
      boughtAgain: boughtAgain,
      bought: bought,
      subject: subject,
    );
    _items.add(q);
    await _persist();
    return q;
  }

  /// Replaces the entry with the same proof.
  Future<void> update(QueuedPurchase q) async {
    final i = _items.indexWhere((e) => e.proof == q.proof);
    if (i < 0) return;
    _items[i] = q;
    await _persist();
  }

  Future<void> remove(String proof) async {
    final before = _items.length;
    _items.removeWhere((e) => e.proof == proof);
    if (_items.length != before) await _persist();
  }

  /// Remembers [p] as the purchase the plan stands on (for a plan change), or forgets it.
  Future<void> setCurrent(StorePurchase? p) async {
    _current = p;
    final json = p == null
        ? null
        : jsonEncode({
            'product_id': p.productId,
            'proof': p.proof,
            'store': p.store.name,
            'order_id': p.orderId,
            'account_id': p.accountId,
          });
    await _chain(() => _storage.write(_kCurrent, json));
  }

  Future<void> _persist() => _chain(
    () => _storage.write(
      _kQueue,
      _items.isEmpty ? null : jsonEncode(_items.map((e) => e.toJson()).toList()),
    ),
  );

  // One write at a time, in order: two quick changes must not land the old one last.
  Future<void> _chain(Future<void> Function() write) {
    final next = _writing.then((_) => write());
    _writing = next.catchError((Object _) {});
    return next;
  }

  /// `YG-` and six characters with none that is read as another: a number to say aloud.
  String _reference() {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    return 'YG-${String.fromCharCodes(List.generate(6, (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length))))}';
  }

  /// Says how many wait. Never a proof.
  @override
  String toString() => 'PurchaseQueue(${_items.length} waiting)';
}
