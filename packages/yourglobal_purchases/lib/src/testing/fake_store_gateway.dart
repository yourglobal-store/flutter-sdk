// A StoreGateway for tests: no store, no account, no money. The test scripts what the store answers
// and reads what the code asked.
//
//     final store = FakeStoreGateway(kind: StoreKind.appStore, country: 'US')
//       ..addProduct(FakeStoreGateway.product('app.plus.month', price: '€4,99', period: 'P1M'))
//       ..onBuy = (product, accountId) => [FakeStoreGateway.purchase(product.id, accountId: accountId)];
//
// `buy` answers true and emits what `onBuy` returns, a microtask later, the way a store's sheet
// answers on the stream. With no `onBuy` it emits nothing (the sheet stays open); the test calls
// `emit`.

import 'dart:async';

import '../gateway.dart';
import '../model.dart';

/// One call of [FakeStoreGateway.buy].
class FakeBuyCall {
  const FakeBuyCall(this.product, this.accountId, this.replacing);
  final StoreProduct product;
  final String? accountId;
  final StorePurchase? replacing;
}

/// One call of [FakeStoreGateway.openManage].
class FakeManageCall {
  const FakeManageCall(this.productId, this.fallback);
  final String? productId;
  final Uri? fallback;
}

class FakeStoreGateway implements StoreGateway, NamesOffers, RedeemsCodes {
  FakeStoreGateway({
    this.kind = StoreKind.test,
    this.available = true,
    this.country,
    Iterable<StoreProduct> products = const [],
  }) {
    for (final p in products) {
      addProduct(p);
    }
  }

  @override
  final StoreKind kind;

  /// What [isAvailable] answers.
  bool available;

  /// What [storefrontCountry] answers.
  String? country;

  /// What [queryProducts] may answer, by id. A product not here is one the store does not sell on
  /// this phone.
  final Map<String, StoreProduct> products = {};

  /// What [withOffer] may answer: the product as it is with an offer, by `product/offer`. An offer
  /// not here is one the store does not give this user.
  final Map<String, StoreProduct> offers = {};

  /// What [redeemCode] answers, and how often it was asked.
  bool redeemResult = true;
  int redeemCalls = 0;

  /// When set, [queryProducts] throws it.
  Object? queryError;

  /// When set, [buy] throws it.
  Object? buyError;

  /// What [buy] answers (the sheet opened or did not).
  bool acceptBuy = true;

  /// The purchase updates a [buy] produces, from the product and the account id it was given.
  List<StorePurchase> Function(StoreProduct product, String? accountId)? onBuy;

  /// What [restore] emits, before its future completes.
  List<StorePurchase> restoreResults = [];

  /// Purchases the store replays to whoever listens first (Play does it at start).
  List<StorePurchase> replayOnListen = [];

  /// What [openManage] answers.
  bool manageResult = true;

  /// When set, [finish] throws it.
  Object? finishError;

  // What the code asked, in order.
  final List<FakeBuyCall> buyCalls = [];
  final List<StorePurchase> finished = [];
  final List<FakeManageCall> manageCalls = [];
  final List<Set<String>> queries = [];
  int restoreCalls = 0;
  int availabilityChecks = 0;
  bool disposed = false;

  /// How many listeners the purchase stream has now.
  int get listeners => _listeners;
  int _listeners = 0;

  late final StreamController<StorePurchase> _controller =
      StreamController<StorePurchase>.broadcast(
        onListen: () {
          _listeners++;
          if (replayOnListen.isNotEmpty) {
            final replay = List<StorePurchase>.of(replayOnListen);
            scheduleMicrotask(() => replay.forEach(emit));
          }
        },
        onCancel: () => _listeners--,
      );

  int _counter = 0;

  /// A product as a store describes it. [rawPrice] defaults from nothing: say it when a test
  /// compares.
  static StoreProduct product(
    String id, {
    String? title,
    String price = '€4.99',
    double rawPrice = 4.99,
    String currency = 'EUR',
    String? period = 'P1M',
    IntroOffer? intro,
  }) => StoreProduct(
    id: id,
    title: title ?? id,
    price: price,
    rawPrice: rawPrice,
    currencyCode: currency,
    period: period,
    intro: intro,
  );

  static int _proofs = 0;

  /// A purchase update for [productId]. The proof is unique and recognisable: tests look for it
  /// where it must never be.
  static StorePurchase purchase(
    String productId, {
    StorePurchaseStatus status = StorePurchaseStatus.purchased,
    String? proof,
    String? accountId,
    String? orderId,
    String? errorMessage,
    StoreKind store = StoreKind.test,
  }) {
    final n = ++_proofs;
    return StorePurchase(
      productId: productId,
      proof: proof ?? 'PROOF-SECRET-$n',
      status: status,
      store: store,
      orderId: orderId ?? 'order-$n',
      accountId: accountId,
      errorMessage: errorMessage,
      needsFinish: true,
    );
  }

  void addProduct(StoreProduct p) => products[p.id] = p;

  /// Puts a purchase update on the stream, as the store would.
  void emit(StorePurchase p) {
    if (!_controller.isClosed) _controller.add(p);
  }

  @override
  Future<bool> isAvailable() async {
    availabilityChecks++;
    return available;
  }

  @override
  Stream<StorePurchase> get purchases => _controller.stream;

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) async {
    queries.add(Set.of(productIds));
    final e = queryError;
    if (e != null) throw e;
    return [
      for (final id in productIds)
        if (products[id] != null) products[id]!,
    ];
  }

  @override
  Future<StoreProduct?> withOffer(String productId, String offerId) async =>
      offers['$productId/$offerId'];

  @override
  Future<bool> redeemCode() async {
    redeemCalls++;
    return redeemResult;
  }

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) async {
    buyCalls.add(FakeBuyCall(product, accountId, replacing));
    final e = buyError;
    if (e != null) throw e;
    if (!acceptBuy) return false;
    final script = onBuy;
    if (script != null) {
      final out = script(product, accountId);
      scheduleMicrotask(() => out.forEach(emit));
    }
    return true;
  }

  @override
  Future<void> finish(StorePurchase purchase) async {
    final e = finishError;
    if (e != null) throw e;
    finished.add(purchase);
  }

  @override
  Future<void> restore() async {
    restoreCalls++;
    for (final p in restoreResults) {
      emit(p);
    }
    // Let the listeners see them before the future completes, so a test reads one outcome.
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<String?> storefrontCountry() async => country;

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) async {
    manageCalls.add(FakeManageCall(productId, fallback));
    return manageResult;
  }

  @override
  void dispose() {
    disposed = true;
    unawaited(_controller.close());
  }

  /// A fresh id, for tests that need two.
  String nextId(String prefix) => '$prefix-${++_counter}';
}
