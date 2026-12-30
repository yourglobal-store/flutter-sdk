// The test store: a tester named in the app's manifest buys with no store and no money. The server
// accepts it because of who is signed in (platform `test`), so nothing a store would check is made
// up: where a store's proof goes stands a name of our own for the purchase, which lets the server
// tell a purchase that is sent again from a second one. The test store has no price list, so the
// caller says what each product looks like.

import 'dart:async';

import '../gateway.dart';
import '../model.dart';

/// What the test store sells: each product as it should look, and optionally a call when one is
/// bought (to show "A test: no money moved", for instance). Kept this small on purpose.
class TestStoreBridge {
  const TestStoreBridge({required this.products, this.onBuy});

  /// By product id.
  final Map<String, StoreProduct> products;

  final FutureOr<void> Function(StoreProduct product)? onBuy;
}

class TestStoreGateway implements StoreGateway {
  TestStoreGateway(this.bridge);

  final TestStoreBridge bridge;

  final StreamController<StorePurchase> _out = StreamController<StorePurchase>.broadcast();

  /// What was bought in this run, in order, for [restore]. The server keeps the real record; this
  /// is only the phone's memory.
  final List<StorePurchase> _held = <StorePurchase>[];
  int _count = 0;

  @override
  StoreKind get kind => StoreKind.test;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Stream<StorePurchase> get purchases => _out.stream;

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) async => [
    for (final id in productIds) ?bridge.products[id],
  ];

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) async {
    // Its own name in every run of the app: a second pass of today is not the first one again.
    final name = 'test-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${++_count}';
    final purchase = StorePurchase(
      productId: product.id,
      proof: name,
      status: StorePurchaseStatus.purchased,
      store: StoreKind.test,
      orderId: name,
      accountId: accountId,
    );
    _held.add(purchase);
    // After the call has returned, as a store's answer is: the session is waiting on the stream by
    // then.
    scheduleMicrotask(() {
      if (!_out.isClosed) _out.add(purchase);
    });
    await bridge.onBuy?.call(product);
    return true;
  }

  @override
  Future<void> finish(StorePurchase purchase) async {}

  @override
  Future<void> restore() async {
    for (final held in List<StorePurchase>.of(_held)) {
      if (_out.isClosed) return;
      _out.add(
        StorePurchase(
          productId: held.productId,
          proof: held.proof,
          status: StorePurchaseStatus.restored,
          store: StoreKind.test,
          orderId: held.orderId,
          accountId: held.accountId,
        ),
      );
    }
  }

  @override
  Future<String?> storefrontCountry() async => null;

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) async => false;

  @override
  void dispose() {
    unawaited(_out.close());
  }
}
