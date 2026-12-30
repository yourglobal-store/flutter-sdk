import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/gateways.dart';
import 'package:yourglobal_purchases/src/model.dart';
import 'package:yourglobal_purchases/testing.dart';

void main() {
  late FakeStoreGateway real;
  late bool tester;
  late TesterAwareGateway gateway;

  setUp(() {
    tester = false;
    real = FakeStoreGateway(kind: StoreKind.play)
      ..addProduct(FakeStoreGateway.product('plus.month', price: '€4,99', period: 'P1M'));
    gateway = TesterAwareGateway(real: real, isTester: () => tester);
  });
  tearDown(() => gateway.dispose());

  test('everybody else has the phone\'s own store', () async {
    expect(gateway.kind, StoreKind.play);
    final products = await gateway.queryProducts({'plus.month', 'ghost'});
    expect(products.map((p) => p.id), ['plus.month'], reason: 'the real store lists what it sells');
    expect(products.single.price, '€4,99');
  });

  test(
    'a tester has the test store, which sells whatever the manifest offers and names each purchase itself',
    () async {
      tester = true;
      expect(gateway.kind, StoreKind.test);
      expect(await gateway.isAvailable(), isTrue);
      final products = await gateway.queryProducts({'a.b', 'c'});
      expect(products.map((p) => p.id), ['a.b', 'c']);
      expect(products.first.price, contains('Test'));
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      expect(await gateway.buy(products.first, accountId: 'u1'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(seen.single.store, StoreKind.test);
      expect(seen.single.proof, startsWith('test-'));
      expect(real.buyCalls, isEmpty, reason: 'no money, no store');
    },
  );

  test('the test store calls a yearly product yearly', () {
    expect(defaultTestProduct('plus_month').period, 'P1M');
    expect(defaultTestProduct('com.example.plus.year').period, 'P1Y');
    expect(defaultTestProduct('Plus-Annual').period, 'P1Y');
    expect(defaultTestProduct('plus:weekly').period, 'P1W');
  });

  test('becoming a tester is read at each call', () async {
    expect(gateway.kind, StoreKind.play);
    tester = true;
    expect(gateway.kind, StoreKind.test);
    tester = false;
    expect(gateway.kind, StoreKind.play);
  });

  test(
    'a purchase of the real store comes through the same stream, and each is finished in its own store',
    () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      final p = FakeStoreGateway.purchase('plus.month', store: StoreKind.play);
      real.emit(p);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [p]);
      await gateway.finish(p);
      expect(real.finished, [p]);
    },
  );
}
