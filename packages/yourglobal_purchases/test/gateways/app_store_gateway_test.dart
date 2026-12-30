import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:yourglobal_purchases/gateways.dart';
import 'package:yourglobal_purchases/src/model.dart' hide PurchaseStatus;

const jws =
    'eyJhbGciOiJFUzI1NiIsIng1YyI6WyJNSUkuLi4iXX0.eyJ0eCI6MX0.c2lnbmF0dXJlLXNpZ25hdHVyZS1zaWduYXR1cmU';
const uuid = '3f2504e0-4f89-11d3-9a0c-0305e82c3301';

class FakeAppStorePort implements AppStorePort {
  final StreamController<List<PurchaseDetails>> updates =
      StreamController<List<PurchaseDetails>>.broadcast();
  ProductDetailsResponse response = ProductDetailsResponse(
    productDetails: const [],
    notFoundIDs: const [],
  );

  /// Eligibility per product; a missing key throws, as the store does when it cannot say.
  final Map<String, bool> eligible = {};
  final List<String> eligibilityAsked = [];
  final List<PurchaseParam> buys = [];
  final List<PurchaseDetails> completed = [];
  bool available = true;
  bool buyThrows = false;
  bool manageThrows = false;
  int manageShown = 0;
  int restores = 0;
  String country = 'NLD';
  bool countryThrows = false;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async => response;

  @override
  Future<bool> isIntroOfferEligible(String productId) async {
    eligibilityAsked.add(productId);
    final value = eligible[productId];
    if (value == null) throw PlatformException(code: 'storekit2_eligibility_check_failed');
    return value;
  }

  /// The win-back offers this user may have, by `product/offer`; a missing key throws.
  final Map<String, bool> winBack = {};
  int codeSheets = 0;

  @override
  Future<bool> isWinBackOfferEligible(String productId, String offerId) async =>
      winBack['$productId/$offerId'] ?? (throw PlatformException(code: 'no_answer'));

  @override
  Future<void> presentCodeSheet() async => codeSheets++;

  @override
  Future<bool> buy(PurchaseParam param) async {
    if (buyThrows) throw PlatformException(code: 'boom', message: 'failed for $jws');
    buys.add(param);
    return true;
  }

  @override
  Future<void> completePurchase(PurchaseDetails details) async => completed.add(details);

  @override
  Future<void> restorePurchases() async => restores++;

  @override
  Future<String> countryCode() async {
    if (countryThrows) throw StateError('no storefront');
    return country;
  }

  @override
  Future<void> showManageSubscriptions() async {
    manageShown++;
    if (manageThrows) throw PlatformException(code: 'unsupported');
  }
}

SK2SubscriptionOffer introOffer(
  SK2SubscriptionOfferPaymentMode mode, {
  double price = 0,
  int count = 1,
  int value = 1,
  SK2SubscriptionPeriodUnit unit = SK2SubscriptionPeriodUnit.week,
}) => SK2SubscriptionOffer(
  price: price,
  type: SK2SubscriptionOfferType.introductory,
  period: SK2SubscriptionPeriod(value: value, unit: unit),
  periodCount: count,
  paymentMode: mode,
);

AppStoreProduct2Details product(
  String id, {
  String price = '€4,99',
  double raw = 4.99,
  List<SK2SubscriptionOffer> offers = const [],
  SK2SubscriptionPeriod period = const SK2SubscriptionPeriod(
    value: 1,
    unit: SK2SubscriptionPeriodUnit.month,
  ),
  bool subscription = true,
}) => AppStoreProduct2Details.fromSK2Product(
  SK2Product(
    id: id,
    displayName: 'Plus',
    displayPrice: price,
    description: 'Everything',
    price: raw,
    type: subscription ? SK2ProductType.autoRenewable : SK2ProductType.nonConsumable,
    priceLocale: SK2PriceLocale(currencyCode: 'EUR', currencySymbol: '€'),
    subscription: subscription
        ? SK2SubscriptionInfo(
            subscriptionGroupID: 'g',
            promotionalOffers: offers,
            subscriptionPeriod: period,
          )
        : null,
  ),
);

SK2PurchaseDetails sk2(
  PurchaseStatus status, {
  String proof = jws,
  String? id = '2000000999',
  String? account = uuid,
  String productId = 'plus.month',
}) => SK2PurchaseDetails(
  productID: productId,
  purchaseID: id,
  verificationData: PurchaseVerificationData(
    localVerificationData: '{"unsigned":"json"}',
    serverVerificationData: proof,
    source: 'app_store',
  ),
  transactionDate: '1764806400000',
  status: status,
  appAccountToken: account,
);

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeAppStorePort port;
  late AppStoreGateway gateway;
  late List<Uri> launched;

  AppStoreGateway make({StoreKind kind = StoreKind.appStore}) => AppStoreGateway(
    port: port,
    kind: kind,
    launch: (url) async {
      launched.add(url);
      return true;
    },
  );

  setUp(() {
    port = FakeAppStorePort();
    launched = [];
    gateway = make();
  });
  tearDown(() {
    gateway.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  group('which App Store', () {
    test(
      'iPhone is the App Store and Mac is the Mac App Store, by the platform the build runs on',
      () {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        expect(AppStoreGateway(port: port).kind, StoreKind.appStore);
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        expect(AppStoreGateway(port: port).kind, StoreKind.macAppStore);
        expect(StoreKind.macAppStore.vendor, 'apple');
      },
    );

    test('constructing it reaches no plugin', () {
      AppStoreGateway().dispose();
    });
  });

  group('products', () {
    test('price, currency and period come from the product', () async {
      port.response = ProductDetailsResponse(
        productDetails: [product('plus.month')],
        notFoundIDs: const [],
      );
      final p = (await gateway.queryProducts({'plus.month'})).single;
      expect(p.id, 'plus.month');
      expect(p.price, '€4,99');
      expect(p.rawPrice, closeTo(4.99, 1e-9));
      expect(p.currencyCode, 'EUR');
      expect(p.period, 'P1M');
      expect(p.intro, isNull);
      expect(p.offerToken, isNull);
    });

    test('periods: day, week, month, year', () {
      expect(isoPeriod(7, SK2SubscriptionPeriodUnit.day), 'P7D');
      expect(isoPeriod(1, SK2SubscriptionPeriodUnit.week), 'P1W');
      expect(isoPeriod(3, SK2SubscriptionPeriodUnit.month), 'P3M');
      expect(isoPeriod(1, SK2SubscriptionPeriodUnit.year), 'P1Y');
    });

    test('a one-off purchase has no period', () async {
      port.response = ProductDetailsResponse(
        productDetails: [product('pack', subscription: false)],
        notFoundIDs: const [],
      );
      final p = (await gateway.queryProducts({'pack'})).single;
      expect(p.period, isNull);
      expect(p.intro, isNull);
    });

    test('a store fault throws a query error, with no proof in it', () async {
      port.response = ProductDetailsResponse(
        productDetails: const [],
        notFoundIDs: const [],
        error: IAPError(source: 'app_store', code: 'x', message: 'failed for $jws'),
      );
      await expectLater(
        gateway.queryProducts({'plus.month'}),
        throwsA(
          isA<StoreQueryException>().having(
            (e) => '${e.message} ${e.toString()}',
            'text',
            isNot(contains(jws)),
          ),
        ),
      );
    });
  });

  group('the introductory offer shows only to somebody who may take it', () {
    final trial = introOffer(
      SK2SubscriptionOfferPaymentMode.freeTrial,
      value: 1,
      unit: SK2SubscriptionPeriodUnit.week,
    );

    test('eligible: a free trial', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product('plus.month', offers: [trial]),
        ],
        notFoundIDs: const [],
      );
      port.eligible['plus.month'] = true;
      final p = (await gateway.queryProducts({'plus.month'})).single;
      expect(p.intro, isNotNull);
      expect(p.intro!.kind, IntroKind.free);
      expect(p.intro!.price, '');
      expect(p.intro!.period, 'P1W');
      expect(p.intro!.cycles, 1);
      expect(p.price, '€4,99', reason: 'the product\'s own price stays the one charged after');
    });

    test('not eligible: no intro', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product('plus.month', offers: [trial]),
        ],
        notFoundIDs: const [],
      );
      port.eligible['plus.month'] = false;
      expect((await gateway.queryProducts({'plus.month'})).single.intro, isNull);
    });

    test('eligibility cannot be read: no intro (no trial words is the safe side)', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product('plus.month', offers: [trial]),
        ],
        notFoundIDs: const [],
      );
      expect((await gateway.queryProducts({'plus.month'})).single.intro, isNull);
      expect(port.eligibilityAsked, ['plus.month']);
    });

    test(
      'a promotional offer is not an intro, and with no intro offer eligibility is not even asked',
      () async {
        final promo = SK2SubscriptionOffer(
          id: 'promo',
          price: 0,
          type: SK2SubscriptionOfferType.promotional,
          period: const SK2SubscriptionPeriod(value: 1, unit: SK2SubscriptionPeriodUnit.month),
          periodCount: 1,
          paymentMode: SK2SubscriptionOfferPaymentMode.freeTrial,
        );
        port.response = ProductDetailsResponse(
          productDetails: [
            product('plus.month', offers: [promo]),
          ],
          notFoundIDs: const [],
        );
        port.eligible['plus.month'] = true;
        expect((await gateway.queryProducts({'plus.month'})).single.intro, isNull);
        expect(port.eligibilityAsked, isEmpty);
      },
    );

    test('a paid intro is written in the shape of the store\'s own price', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product(
            'up',
            offers: [
              introOffer(
                SK2SubscriptionOfferPaymentMode.payUpFront,
                price: 0.99,
                count: 1,
                value: 3,
                unit: SK2SubscriptionPeriodUnit.month,
              ),
            ],
          ),
          product(
            'go',
            price: '€ 4,99',
            offers: [
              introOffer(
                SK2SubscriptionOfferPaymentMode.payAsYouGo,
                price: 1.5,
                count: 3,
                value: 1,
                unit: SK2SubscriptionPeriodUnit.month,
              ),
            ],
          ),
        ],
        notFoundIDs: const [],
      );
      port.eligible['up'] = true;
      port.eligible['go'] = true;
      final byId = {
        for (final p in await gateway.queryProducts({'up', 'go'})) p.id: p,
      };
      expect(byId['up']!.intro!.kind, IntroKind.payUpFront);
      expect(byId['up']!.intro!.price, '€0,99');
      expect(byId['up']!.intro!.period, 'P3M');
      expect(byId['up']!.intro!.cycles, 1);
      expect(byId['go']!.intro!.kind, IntroKind.payAsYouGo);
      expect(byId['go']!.intro!.price, '€ 1,50');
      expect(byId['go']!.intro!.cycles, 3);
    });

    test('a paid intro whose price cannot be written faithfully is left out', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product(
            'plus.month',
            price: 'Gratis',
            offers: [introOffer(SK2SubscriptionOfferPaymentMode.payUpFront, price: 0.99)],
          ),
        ],
        notFoundIDs: const [],
      );
      port.eligible['plus.month'] = true;
      expect((await gateway.queryProducts({'plus.month'})).single.intro, isNull);
    });

    test('formatLike keeps the symbol, the spacing and the decimal mark', () {
      expect(AppStoreGateway.formatLike('€4,99', 0.99), '€0,99');
      expect(AppStoreGateway.formatLike('\$4.99', 0.99), '\$0.99');
      expect(AppStoreGateway.formatLike('4,99 €', 1.5), '1,50 €');
      expect(AppStoreGateway.formatLike('¥500', 300), '¥300');
      expect(AppStoreGateway.formatLike('US\$ 29.99', 2), 'US\$ 2.00');
      expect(AppStoreGateway.formatLike('Free', 1), isNull);
      expect(AppStoreGateway.formatLike('¥500', 0.5), isNull);
      expect(AppStoreGateway.formatLike('€4,99', 1500), isNull);
    });
  });

  group('buy', () {
    late StoreProduct plus;
    setUp(() async {
      port.response = ProductDetailsResponse(
        productDetails: [
          product('plus.month'),
          product('plus.year', price: '€39,99', raw: 39.99),
        ],
        notFoundIDs: const [],
      );
      final all = await gateway.queryProducts({'plus.month', 'plus.year'});
      plus = all.firstWhere((p) => p.id == 'plus.month');
    });

    test('passes the user\'s id as the account token when it is a UUID', () async {
      expect(await gateway.buy(plus, accountId: uuid), isTrue);
      expect(port.buys.single.productDetails.id, 'plus.month');
      expect(port.buys.single.applicationUserName, uuid);
    });

    test('leaves out an id StoreKit would drop without a word', () async {
      await gateway.buy(plus, accountId: 'u1');
      await gateway.buy(plus, accountId: 'someone@example.nl');
      await gateway.buy(plus);
      expect(port.buys.map((b) => b.applicationUserName), [null, null, null]);
      expect(
        AppStoreGateway.appAccountTokenFor('3F2504E0-4F89-11D3-9A0C-0305E82C3301'),
        '3F2504E0-4F89-11D3-9A0C-0305E82C3301',
      );
    });

    test('a plan change is just the other product', () async {
      final year = (await gateway.queryProducts({
        'plus.month',
        'plus.year',
      })).firstWhere((p) => p.id == 'plus.year');
      const old = StorePurchase(
        productId: 'plus.month',
        proof: jws,
        status: StorePurchaseStatus.purchased,
        store: StoreKind.appStore,
      );
      expect(await gateway.buy(year, accountId: uuid, replacing: old), isTrue);
      expect(port.buys.single.productDetails.id, 'plus.year');
    });

    test('before a query, or when the launch throws, it is not accepted', () async {
      expect(
        await gateway.buy(
          const StoreProduct(id: 'ghost', title: 't', price: 'x', rawPrice: 1, currencyCode: 'EUR'),
        ),
        isFalse,
      );
      port.buyThrows = true;
      expect(await gateway.buy(plus), isFalse);
    });
  });

  group('purchase updates', () {
    test(
      'every status maps; the proof is the signed transaction, never the unsigned JSON',
      () async {
        final seen = <StorePurchase>[];
        final sub = gateway.purchases.listen(seen.add);
        addTearDown(sub.cancel);
        for (final status in PurchaseStatus.values) {
          port.updates.add([sk2(status)]);
        }
        await settle();
        expect(seen.map((p) => p.status), [
          StorePurchaseStatus.pending,
          StorePurchaseStatus.purchased,
          StorePurchaseStatus.error,
          StorePurchaseStatus.restored,
          StorePurchaseStatus.canceled,
        ]);
        for (final p in seen) {
          expect(p.proof, jws);
          expect(p.proof, isNot(contains('unsigned')));
          expect(p.store, StoreKind.appStore);
          expect(p.orderId, '2000000999');
          expect(p.accountId, uuid);
        }
        expect(seen.map((p) => p.needsFinish), [
          false,
          true,
          false,
          false,
          false,
        ], reason: 'only a fresh purchase is owed a finish');
      },
    );

    test('on a Mac the store kind is the Mac App Store', () async {
      final mac = make(kind: StoreKind.macAppStore);
      addTearDown(mac.dispose);
      final seen = <StorePurchase>[];
      final sub = mac.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([sk2(PurchaseStatus.purchased)]);
      await settle();
      expect(seen.single.store, StoreKind.macAppStore);
      expect(seen.single.store.platform, 'macos');
    });

    test('the proof never appears in an error string', () async {
      final d = sk2(PurchaseStatus.error)
        ..error = IAPError(source: 'app_store', code: 'x', message: 'Cannot verify $jws right now');
      final p = AppStoreGateway.storePurchaseOf(d, StoreKind.appStore);
      expect(p.errorMessage, contains('right now'));
      expect(p.errorMessage, isNot(contains(jws)));
      expect(p.errorMessage, isNot(contains('eyJhbGci')));
    });

    test('a pending update carries no proof', () {
      final p = AppStoreGateway.storePurchaseOf(
        sk2(PurchaseStatus.pending, proof: '', id: null, account: null),
        StoreKind.appStore,
      );
      expect(p.proof, isEmpty);
      expect(p.needsFinish, isFalse);
      expect(p.accountId, isNull);
    });
  });

  group('finish and restore', () {
    test('finishes only when told, once, and never a restored or id-less one', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([sk2(PurchaseStatus.purchased)]);
      port.updates.add([sk2(PurchaseStatus.restored, proof: 'other-proof-restored')]);
      port.updates.add([sk2(PurchaseStatus.purchased, proof: 'proof-without-id', id: null)]);
      await settle();
      expect(port.completed, isEmpty, reason: 'nothing is finished by arriving');
      for (final p in seen) {
        await gateway.finish(p);
      }
      expect(port.completed, hasLength(1));
      expect(port.completed.single.verificationData.serverVerificationData, jws);
      await gateway.finish(seen.first);
      expect(port.completed, hasLength(1));
    });

    test('restore asks the store to replay', () async {
      await gateway.restore();
      expect(port.restores, 1);
    });

    test('availability passes through', () async {
      expect(await gateway.isAvailable(), isTrue);
      port.available = false;
      expect(await gateway.isAvailable(), isFalse);
    });
  });

  group('storefront country', () {
    test('alpha-3 becomes alpha-2', () async {
      for (final (a3, a2) in [
        ('USA', 'US'),
        ('NLD', 'NL'),
        ('BEL', 'BE'),
        ('DEU', 'DE'),
        ('GBR', 'GB'),
        ('FRA', 'FR'),
      ]) {
        port.country = a3;
        expect(await gateway.storefrontCountry(), a2, reason: a3);
      }
    });

    test('what is not in the table, is empty or fails is null, never guessed', () async {
      for (final odd in ['ZZZ', '', 'US', 'usa-x']) {
        port.country = odd;
        expect(await gateway.storefrontCountry(), isNull, reason: odd);
      }
      port.countryThrows = true;
      expect(await gateway.storefrontCountry(), isNull);
      expect(alpha2OfAlpha3(null), isNull);
      expect(alpha2OfAlpha3(' usa '), 'US');
    });
  });

  group('openManage', () {
    test('iPhone: the manage sheet, and nothing else opens', () async {
      expect(await gateway.openManage(fallback: Uri.parse('https://example.com/fix')), isTrue);
      expect(port.manageShown, 1);
      expect(launched, isEmpty);
    });

    test('iPhone where the sheet is not there: the fallback address', () async {
      port.manageThrows = true;
      final fix = Uri.parse('https://example.com/fix');
      expect(await gateway.openManage(fallback: fix), isTrue);
      expect(launched, [fix]);
    });

    test('Mac has no sheet: the fallback, else Apple\'s subscriptions page', () async {
      final mac = make(kind: StoreKind.macAppStore);
      addTearDown(mac.dispose);
      final fix = Uri.parse('https://example.com/fix');
      await mac.openManage(fallback: fix);
      await mac.openManage();
      expect(port.manageShown, 0);
      expect(launched, [fix, Uri.parse('https://apps.apple.com/account/subscriptions')]);
    });
  });

  test(
    'a win-back offer is on the product only when the App Store says this user may have it',
    () async {
      final back = SK2SubscriptionOffer(
        id: 'come_back',
        price: 0.99,
        type: SK2SubscriptionOfferType.winBack,
        period: const SK2SubscriptionPeriod(value: 1, unit: SK2SubscriptionPeriodUnit.month),
        periodCount: 1,
        paymentMode: SK2SubscriptionOfferPaymentMode.payUpFront,
      );
      port.response = ProductDetailsResponse(
        productDetails: [
          product('plus.month', offers: [back]),
        ],
        notFoundIDs: const [],
      );
      final plain = (await gateway.queryProducts({'plus.month'})).single;
      expect(plain.intro, isNull);
      expect(
        await gateway.withOffer('plus.month', 'come_back'),
        isNull,
        reason: 'no answer: no offer',
      );
      port.winBack['plus.month/come_back'] = false;
      expect(await gateway.withOffer('plus.month', 'come_back'), isNull);
      port.winBack['plus.month/come_back'] = true;
      final cheap = (await gateway.withOffer('plus.month', 'come_back'))!;
      expect(cheap.intro!.price, '€0,99');
      await gateway.buy(cheap);
      await gateway.buy(plain);
      expect((port.buys.first as Sk2PurchaseParam).winBackOfferId, 'come_back');
      expect(port.buys.last, isNot(isA<Sk2PurchaseParam>()));
    },
  );

  test('a code: Apple\'s sheet on an iPhone, the store\'s page on a Mac', () async {
    expect(await gateway.redeemCode(), isTrue);
    expect(port.codeSheets, 1);
    expect(launched, isEmpty);
    final mac = make(kind: StoreKind.macAppStore);
    addTearDown(mac.dispose);
    expect(await mac.redeemCode(), isTrue);
    expect(port.codeSheets, 1);
    expect(launched.single.host, 'apps.apple.com');
  });
}
