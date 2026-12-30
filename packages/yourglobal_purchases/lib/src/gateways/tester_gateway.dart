// A gateway for an app that is built once and used by testers and by the public: the real store for
// everybody, and the test store for a user the app's manifest names as a tester (`AppBackend.me`
// answers `tester: true` for them). The test store takes no money and no store's proof, so a tester
// can buy where no store exists (Linux, the web) and before either store has approved anything.

import 'dart:async';
import 'dart:collection';

import '../gateway.dart';
import '../model.dart';
import 'test_store_gateway.dart';

/// What the test store shows for [productId]: free, and plainly a test. It is a year or a week when
/// the id says so (`plus_year`), and else a month. The session leaves the period off what the
/// offering sells once (a pass, a pack).
StoreProduct defaultTestProduct(String productId) => StoreProduct(
  id: productId,
  title: productId,
  price: 'Test, no money',
  rawPrice: 0,
  currencyCode: 'EUR',
  period: switch (productId.toLowerCase()) {
    final id when id.contains('year') || id.contains('annual') => 'P1Y',
    final id when id.contains('week') => 'P1W',
    _ => 'P1M',
  },
);

class TesterAwareGateway implements StoreGateway, NamesOffers, RedeemsCodes {
  /// [real] is the store this phone has; [isTester] is read at each call, so a user who signs in as
  /// a tester is one from then on. The test store has no price list, so [testProduct] says what
  /// each product looks like.
  TesterAwareGateway({
    required this.real,
    required this.isTester,
    StoreProduct Function(String productId) testProduct = defaultTestProduct,
  }) : test = TestStoreGateway(TestStoreBridge(products: _EveryProduct(testProduct)));

  final StoreGateway real;
  final bool Function() isTester;
  final TestStoreGateway test;

  StoreGateway get _active => isTester() ? test : real;

  StreamController<StorePurchase>? _out;
  StreamSubscription<StorePurchase>? _fromReal;
  StreamSubscription<StorePurchase>? _fromTest;

  /// The test store has no offers.
  @override
  Future<StoreProduct?> withOffer(String productId, String offerId) async => switch (_active) {
    final NamesOffers store => await store.withOffer(productId, offerId),
    _ => null,
  };

  @override
  Future<bool> redeemCode() async => switch (_active) {
    final RedeemsCodes store => await store.redeemCode(),
    _ => false,
  };

  @override
  StoreKind get kind => _active.kind;

  @override
  Future<bool> isAvailable() => _active.isAvailable();

  /// Both stores' updates, from the first listener on: Play replays an unfinished purchase once, to
  /// whoever listens first.
  @override
  Stream<StorePurchase> get purchases {
    final c = _out ??= StreamController<StorePurchase>.broadcast(
      onListen: () {
        _fromReal ??= real.purchases.listen(_out!.add, onError: _out!.addError);
        _fromTest ??= test.purchases.listen(_out!.add, onError: _out!.addError);
      },
    );
    return c.stream;
  }

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) =>
      _active.queryProducts(productIds);

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) =>
      _active.buy(product, accountId: accountId, replacing: replacing);

  @override
  Future<void> finish(StorePurchase purchase) =>
      (purchase.store == StoreKind.test ? test : real).finish(purchase);

  @override
  Future<void> restore() => _active.restore();

  @override
  Future<String?> storefrontCountry() => real.storefrontCountry();

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) =>
      _active.openManage(productId: productId, fallback: fallback);

  @override
  void dispose() {
    unawaited(_fromReal?.cancel());
    unawaited(_fromTest?.cancel());
    unawaited(_out?.close());
    real.dispose();
    test.dispose();
  }
}

/// Every product id the test store is asked about has a product: it sells whatever the manifest
/// offers.
class _EveryProduct extends MapBase<String, StoreProduct> {
  _EveryProduct(this._make);

  final StoreProduct Function(String) _make;

  @override
  StoreProduct? operator [](Object? key) => key is String ? _make(key) : null;

  @override
  void operator []=(String key, StoreProduct value) {}

  @override
  void clear() {}

  @override
  Iterable<String> get keys => const [];

  @override
  StoreProduct? remove(Object? key) => null;
}
