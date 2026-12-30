import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/gateways.dart';
import 'package:yourglobal_purchases/src/model.dart';

const monthly = StoreProduct(
  id: 'plus.month',
  title: 'Plus',
  price: '€4,99',
  rawPrice: 4.99,
  currencyCode: 'EUR',
  period: 'P1M',
);
const yearly = StoreProduct(
  id: 'plus.year',
  title: 'Plus',
  price: '€39,99',
  rawPrice: 39.99,
  currencyCode: 'EUR',
  period: 'P1Y',
);

void main() {
  late TestStoreGateway gateway;
  late List<String> bought;

  setUp(() {
    bought = [];
    gateway = TestStoreGateway(
      TestStoreBridge(
        products: const {'plus.month': monthly, 'plus.year': yearly},
        onBuy: (p) => bought.add(p.id),
      ),
    );
  });
  tearDown(() => gateway.dispose());

  test('it is a store that is always there, and says so', () async {
    expect(gateway.kind, StoreKind.test);
    expect(StoreKind.test.platform, 'test');
    expect(await gateway.isAvailable(), isTrue);
    expect(await gateway.storefrontCountry(), isNull);
    expect(
      await gateway.openManage(productId: 'plus.month', fallback: Uri.parse('https://example.com')),
      isFalse,
    );
  });

  test('products come from the caller\'s table; an id it does not list is not sold', () async {
    final products = await gateway.queryProducts({'plus.month', 'ghost'});
    expect(products.map((p) => p.id), ['plus.month']);
    expect(products.single.price, '€4,99');
  });

  test(
    'buy answers true, and the purchase arrives after one microtask, under a name of its own',
    () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);

      final accepted = await gateway.buy(monthly, accountId: 'acct-1');
      expect(accepted, isTrue);
      expect(bought, ['plus.month']);
      await Future<void>.delayed(Duration.zero);

      final p = seen.single;
      expect(p.status, StorePurchaseStatus.purchased);
      expect(p.store, StoreKind.test);
      expect(p.proof, startsWith('test-'), reason: 'a name, and nothing a store would check');
      expect(p.productId, 'plus.month');
      expect(p.accountId, 'acct-1');
      expect(p.needsFinish, isFalse);
      expect(p.isSuccessful, isTrue);
    },
  );

  test('the purchase is not there before the microtask', () async {
    final seen = <StorePurchase>[];
    final sub = gateway.purchases.listen(seen.add);
    addTearDown(sub.cancel);
    final future = gateway.buy(monthly);
    expect(seen, isEmpty);
    await future;
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(1));
  });

  test('finish does nothing; restore replays what this run bought, as restored', () async {
    final seen = <StorePurchase>[];
    final sub = gateway.purchases.listen(seen.add);
    addTearDown(sub.cancel);

    await gateway.restore();
    await Future<void>.delayed(Duration.zero);
    expect(seen, isEmpty, reason: 'nothing bought, nothing to restore');

    await gateway.buy(monthly, accountId: 'acct-1');
    await Future<void>.delayed(Duration.zero);
    await gateway.finish(seen.single);
    await gateway.buy(yearly);
    await Future<void>.delayed(Duration.zero);
    final names = [for (final p in seen) p.proof];
    expect(names.toSet(), hasLength(2), reason: 'two purchases, two names');
    seen.clear();

    await gateway.restore();
    await Future<void>.delayed(Duration.zero);
    expect(seen.map((p) => p.productId), ['plus.month', 'plus.year']);
    expect(
      seen.every((p) => p.status == StorePurchaseStatus.restored && p.store == StoreKind.test),
      isTrue,
    );
    expect(seen.map((p) => p.proof), names, reason: 'the same purchase, so it gives once');
    expect(seen.first.accountId, 'acct-1');
  });
}
