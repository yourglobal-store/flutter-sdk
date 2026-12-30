import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:yourglobal_app/yourglobal_app.dart' show OfferingPackage;
import 'package:yourglobal_purchases/gateways.dart';
import 'package:yourglobal_purchases/src/model.dart' hide PurchaseStatus;

const token = 'tok_AbCdEf0123456789_AbCdEf0123456789-AbCdEf0123456789.secret';

class FakePlayPort implements PlayStorePort {
  final StreamController<List<PurchaseDetails>> updates =
      StreamController<List<PurchaseDetails>>.broadcast();
  ProductDetailsResponse response = ProductDetailsResponse(
    productDetails: const [],
    notFoundIDs: const [],
  );
  InAppMessageResponse message = InAppMessageResponse.noActionNeeded;
  bool messageThrows = false;
  bool buyThrows = false;
  bool buyAccepted = true;
  bool available = true;

  final List<Set<String>> queries = [];
  final List<GooglePlayPurchaseParam> buys = [];
  final List<PurchaseDetails> completed = [];
  int restores = 0;
  int messages = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async {
    queries.add(ids);
    return response;
  }

  @override
  Future<bool> buy(GooglePlayPurchaseParam param) async {
    if (buyThrows) throw PlatformException(code: 'boom', message: 'launch failed for $token');
    buys.add(param);
    return buyAccepted;
  }

  @override
  Future<void> completePurchase(PurchaseDetails details) async => completed.add(details);

  final List<PurchaseDetails> consumed = [];
  BillingResponse consumeAnswer = BillingResponse.ok;

  @override
  Future<BillingResponse> consumePurchase(PurchaseDetails details) async {
    consumed.add(details);
    return consumeAnswer;
  }

  @override
  Future<void> restorePurchases() async => restores++;

  @override
  Future<InAppMessageResponse> showInAppMessages() async {
    messages++;
    if (messageThrows) throw StateError('no prompt');
    return message;
  }
}

PricingPhaseWrapper phase({
  int micros = 4990000,
  String price = '€4,99',
  String period = 'P1M',
  int cycles = 0,
  RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
}) => PricingPhaseWrapper(
  billingCycleCount: cycles,
  billingPeriod: period,
  formattedPrice: price,
  priceAmountMicros: micros,
  priceCurrencyCode: 'EUR',
  recurrenceMode: mode,
);

SubscriptionOfferDetailsWrapper offer(
  String basePlan,
  String offerToken,
  List<PricingPhaseWrapper> phases, {
  String? offerId,
  List<String> tags = const [],
}) => SubscriptionOfferDetailsWrapper(
  basePlanId: basePlan,
  offerId: offerId,
  offerTags: tags,
  offerIdToken: offerToken,
  pricingPhases: phases,
);

GooglePlayProductDetails subscription(String id, List<SubscriptionOfferDetailsWrapper> offers) =>
    GooglePlayProductDetails.fromProductDetails(
      ProductDetailsWrapper(
        description: 'Everything',
        name: 'Plus',
        productId: id,
        productType: ProductType.subs,
        subscriptionOfferDetails: offers,
        title: 'Plus (app)',
      ),
    ).first;

PurchaseWrapper wrapper({
  String proof = token,
  String product = 'plus',
  bool acknowledged = false,
  String? account,
  PurchaseStateWrapper state = PurchaseStateWrapper.purchased,
}) => PurchaseWrapper(
  orderId: 'GPA.1',
  packageName: 'nl.example.app',
  purchaseTime: 1,
  purchaseToken: proof,
  signature: 'sig',
  products: [product],
  isAutoRenewing: true,
  originalJson: '{"orig":"json"}',
  isAcknowledged: acknowledged,
  purchaseState: state,
  obfuscatedAccountId: account,
);

GooglePlayPurchaseDetails purchase({
  PurchaseStatus status = PurchaseStatus.purchased,
  bool acknowledged = false,
  String? account,
  String? errorMessage,
}) {
  final details = GooglePlayPurchaseDetails.fromPurchase(
    wrapper(acknowledged: acknowledged, account: account),
  ).single;
  details.status = status;
  if (errorMessage != null) {
    details.error = IAPError(source: 'google_play', code: 'x', message: errorMessage);
  }
  return details;
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakePlayPort port;
  late PlayGateway gateway;
  late List<Uri> launched;
  bool launchOk = true;

  setUp(() {
    port = FakePlayPort();
    launched = [];
    launchOk = true;
    gateway = PlayGateway(
      port: port,
      launch: (url) async {
        launched.add(url);
        return launchOk;
      },
    );
  });
  tearDown(() => gateway.dispose());

  test('constructing it, and the facts that need no store, touch no plugin', () async {
    final bare = PlayGateway(); // the real port is lazy: nothing is reached
    expect(bare.kind, StoreKind.play);
    expect(await bare.storefrontCountry(), isNull);
    bare.dispose();
  });

  group('products', () {
    test('a plain subscription: the store\'s price and period, no intro', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'base-token', [phase()]),
          ]),
        ],
        notFoundIDs: const [],
      );
      final products = await gateway.queryProducts({'plus'});
      expect(products, hasLength(1));
      final p = products.single;
      expect(p.id, 'plus');
      expect(p.price, '€4,99');
      expect(p.rawPrice, closeTo(4.99, 1e-9));
      expect(p.currencyCode, 'EUR');
      expect(p.period, 'P1M');
      expect(p.isSubscription, isTrue);
      expect(p.intro, isNull);
      expect(p.offerToken, 'base-token');
      expect(p.title, 'Plus (app)');
    });

    test(
      'a free trial: intro is the trial, the price is still the recurring one (never "Free")',
      () async {
        port.response = ProductDetailsResponse(
          productDetails: [
            subscription('plus', [
              offer('monthly', 'base-token', [phase()]),
              offer('monthly', 'trial-token', [
                phase(
                  micros: 0,
                  price: 'Free',
                  period: 'P1W',
                  cycles: 1,
                  mode: RecurrenceMode.finiteRecurring,
                ),
                phase(),
              ], offerId: 'trial'),
            ]),
          ],
          notFoundIDs: const [],
        );
        final p = (await gateway.queryProducts({'plus'})).single;
        expect(p.price, '€4,99');
        expect(p.rawPrice, closeTo(4.99, 1e-9));
        expect(p.period, 'P1M');
        expect(p.intro, isNotNull);
        expect(p.intro!.kind, IntroKind.free);
        expect(p.intro!.price, '');
        expect(p.intro!.period, 'P1W');
        expect(p.intro!.cycles, 1);
        expect(p.offerToken, 'trial-token');
      },
    );

    test('a discounted start: one cycle is paid up front, several are pay as you go', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'base', [phase()]),
            offer('monthly', 'once', [
              phase(
                micros: 990000,
                price: '€0,99',
                cycles: 1,
                mode: RecurrenceMode.finiteRecurring,
              ),
              phase(),
            ], offerId: 'once'),
          ]),
          subscription('pro', [
            offer('monthly', 'base', [phase()]),
            offer('monthly', 'three', [
              phase(
                micros: 990000,
                price: '€0,99',
                cycles: 3,
                mode: RecurrenceMode.finiteRecurring,
              ),
              phase(),
            ], offerId: 'three'),
          ]),
        ],
        notFoundIDs: const [],
      );
      final byId = {
        for (final p in await gateway.queryProducts({'plus', 'pro'})) p.id: p,
      };
      expect(byId['plus']!.intro!.kind, IntroKind.payUpFront);
      expect(byId['plus']!.intro!.price, '€0,99');
      expect(byId['plus']!.intro!.cycles, 1);
      expect(byId['pro']!.intro!.kind, IntroKind.payAsYouGo);
      expect(byId['pro']!.intro!.cycles, 3);
      expect(byId['pro']!.intro!.period, 'P1M');
    });

    test('an offer that does not start below the plain price is not an intro', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'base', [phase()]),
            offer('monthly', 'same', [phase()], offerId: 'same'),
          ]),
        ],
        notFoundIDs: const [],
      );
      final p = (await gateway.queryProducts({'plus'})).single;
      expect(p.intro, isNull);
      expect(p.offerToken, 'base');
    });

    test(
      'the offer a package names is the one it gets, and one Play does not list to this user is none',
      () async {
        port.response = ProductDetailsResponse(
          productDetails: [
            subscription('plus', [
              offer('monthly', 'base', [phase()]),
              offer('monthly', 'first', [
                phase(
                  micros: 0,
                  price: 'Free',
                  period: 'P1W',
                  cycles: 1,
                  mode: RecurrenceMode.finiteRecurring,
                ),
                phase(),
              ], offerId: 'trial'),
              offer('monthly', 'named', [
                phase(
                  micros: 990000,
                  price: '€0,99',
                  cycles: 1,
                  mode: RecurrenceMode.finiteRecurring,
                ),
                phase(),
              ], offerId: 'launch'),
            ]),
          ],
          notFoundIDs: const [],
        );
        expect((await gateway.queryProducts({'plus'})).single.offerToken, 'first');
        final named = await gateway.withOffer('plus', 'launch');
        expect(named!.offerToken, 'named');
        expect(named.intro!.price, '€0,99');
        expect(await gateway.withOffer('plus', 'gone'), isNull);
        expect(await gateway.withOffer('never-asked', 'launch'), isNull);
      },
    );

    test('an offer tagged yg-by-name is for nobody until a package names it', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'base', [phase()]),
            offer(
              'monthly',
              'for-who-left',
              [
                phase(
                  micros: 990000,
                  price: '€0,99',
                  cycles: 1,
                  mode: RecurrenceMode.finiteRecurring,
                ),
                phase(),
              ],
              offerId: 'back',
              tags: ['yg-by-name'],
            ),
          ]),
        ],
        notFoundIDs: const [],
      );
      final plain = (await gateway.queryProducts({'plus'})).single;
      expect(plain.intro, isNull, reason: 'Play lists it to everybody; the seller did not mean it');
      expect(plain.offerToken, 'base');
      final named = await gateway.withOffer('plus', 'back');
      expect(named!.intro!.price, '€0,99');
      // The first paywall keeps the plain price after the second offer was asked for.
      await gateway.buy(plain);
      await gateway.buy(named);
      expect(port.buys.map((b) => b.offerToken), ['base', 'for-who-left']);
    });

    test('two base plans of one product each take their own named offer', () async {
      final month = OfferingPackage.of({
        'id': 'm',
        'purchase': 'm',
        'google': 'plus',
        'google_base_plan': 'monthly',
        'google_offer': 'a',
      });
      final year = OfferingPackage.of({
        'id': 'y',
        'purchase': 'y',
        'google': 'plus',
        'google_base_plan': 'yearly',
        'google_offer': 'b',
      });
      final less = phase(
        micros: 990000,
        price: '€0,99',
        cycles: 1,
        mode: RecurrenceMode.finiteRecurring,
      );
      expect([month.google, year.google], ['plus:monthly', 'plus:yearly']);
      expect(OfferingPackage.of(month.toJson()).google, 'plus:monthly');
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'm-base', [phase()]),
            offer('monthly', 'm-a', [less, phase()], offerId: 'a'),
            offer('yearly', 'y-base', [phase()]),
            offer('yearly', 'y-b', [less, phase()], offerId: 'b'),
          ]),
        ],
        notFoundIDs: const [],
      );
      await gateway.queryProducts({month.google, year.google});
      expect((await gateway.withOffer(month.google, month.googleOffer))!.offerToken, 'm-a');
      expect((await gateway.withOffer(year.google, year.googleOffer))!.offerToken, 'y-b');
    });

    test(
      'product:base_plan is queried by the part before the colon and answers with the full id',
      () async {
        port.response = ProductDetailsResponse(
          productDetails: [
            subscription('plus', [
              offer('monthly', 'm-base', [phase()]),
              offer('yearly', 'y-base', [phase(micros: 39990000, price: '€39,99', period: 'P1Y')]),
              offer('yearly', 'y-trial', [
                phase(
                  micros: 0,
                  price: 'Free',
                  period: 'P2W',
                  cycles: 1,
                  mode: RecurrenceMode.finiteRecurring,
                ),
                phase(micros: 39990000, price: '€39,99', period: 'P1Y'),
              ], offerId: 'trial'),
            ]),
          ],
          notFoundIDs: const [],
        );
        final products = await gateway.queryProducts({'plus:monthly', 'plus:yearly'});
        expect(port.queries.single, {'plus'}, reason: 'one query, by the subscription id');
        final byId = {for (final p in products) p.id: p};
        expect(byId.keys, {'plus:monthly', 'plus:yearly'});
        expect(byId['plus:monthly']!.price, '€4,99');
        expect(byId['plus:monthly']!.period, 'P1M');
        expect(
          byId['plus:monthly']!.intro,
          isNull,
          reason: 'the yearly plan\'s trial is not the monthly plan\'s',
        );
        expect(byId['plus:yearly']!.price, '€39,99');
        expect(byId['plus:yearly']!.period, 'P1Y');
        expect(byId['plus:yearly']!.intro!.kind, IntroKind.free);
        expect(byId['plus:yearly']!.intro!.period, 'P2W');
        expect(byId['plus:yearly']!.offerToken, 'y-trial');
      },
    );

    test('a base plan or product the store does not sell is left out', () async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'm', [phase()]),
          ]),
        ],
        notFoundIDs: const ['ghost'],
      );
      final products = await gateway.queryProducts({'plus:weekly', 'plus:monthly', 'ghost'});
      expect(products.map((p) => p.id), ['plus:monthly']);
    });

    test('a one-off product has no period', () async {
      port.response = ProductDetailsResponse(
        productDetails: GooglePlayProductDetails.fromProductDetails(
          const ProductDetailsWrapper(
            description: 'd',
            name: 'Pack',
            productId: 'pack',
            productType: ProductType.inapp,
            title: 'Pack',
            oneTimePurchaseOfferDetails: OneTimePurchaseOfferDetailsWrapper(
              formattedPrice: '€9,99',
              priceAmountMicros: 9990000,
              priceCurrencyCode: 'EUR',
            ),
          ),
        ),
        notFoundIDs: const [],
      );
      final p = (await gateway.queryProducts({'pack'})).single;
      expect(p.period, isNull);
      expect(p.isSubscription, isFalse);
      expect(p.price, '€9,99');
      expect(p.offerToken, isNull);
    });

    test('a store fault throws a query error, with no proof in it', () async {
      port.response = ProductDetailsResponse(
        productDetails: const [],
        notFoundIDs: const [],
        error: IAPError(source: 'google_play', code: 'x', message: 'failed for $token'),
      );
      await expectLater(
        gateway.queryProducts({'plus'}),
        throwsA(
          isA<StoreQueryException>().having(
            (e) => '${e.message} ${e.toString()}',
            'text',
            isNot(contains(token)),
          ),
        ),
      );
    });
  });

  group('buy', () {
    late StoreProduct monthly;
    setUp(() async {
      port.response = ProductDetailsResponse(
        productDetails: [
          subscription('plus', [
            offer('monthly', 'm-base', [phase()]),
            offer('yearly', 'y-base', [phase(micros: 39990000, price: '€39,99', period: 'P1Y')]),
          ]),
        ],
        notFoundIDs: const [],
      );
      final all = await gateway.queryProducts({'plus:monthly', 'plus:yearly'});
      monthly = all.firstWhere((p) => p.id == 'plus:monthly');
    });

    test('passes the subscription, the offer token and the account id', () async {
      final accepted = await gateway.buy(
        monthly,
        accountId: '3f2504e0-4f89-11d3-9a0c-0305e82c3301',
      );
      expect(accepted, isTrue);
      final param = port.buys.single;
      expect(
        param.productDetails.id,
        'plus',
        reason: 'the plugin sends productDetails.id to the billing flow',
      );
      expect(param.offerToken, 'm-base');
      expect(param.applicationUserName, '3f2504e0-4f89-11d3-9a0c-0305e82c3301');
      expect(param.changeSubscriptionParam, isNull);
    });

    test('says no when the request is not accepted, or the launch throws', () async {
      port.buyAccepted = false;
      expect(await gateway.buy(monthly), isFalse);
      port.buyAccepted = true;
      port.buyThrows = true;
      expect(await gateway.buy(monthly), isFalse);
    });

    test('before a query it is not accepted (nothing to buy with)', () async {
      final ghost = const StoreProduct(
        id: 'never-queried',
        title: 't',
        price: 'x',
        rawPrice: 1,
        currencyCode: 'EUR',
      );
      expect(await gateway.buy(ghost), isFalse);
      expect(port.buys, isEmpty);
    });

    test('a plan change carries the old purchase\'s token and product, deferred', () async {
      final yearly = (await gateway.queryProducts({'plus:yearly'})).single;
      const old = StorePurchase(
        productId: 'plus',
        proof: token,
        status: StorePurchaseStatus.purchased,
        store: StoreKind.play,
        orderId: 'GPA.9',
      );
      expect(await gateway.buy(yearly, accountId: 'u1', replacing: old), isTrue);
      final change = port.buys.single.changeSubscriptionParam!;
      expect(change.oldPurchaseDetails.verificationData.serverVerificationData, token);
      expect(change.oldPurchaseDetails.productID, 'plus');
      expect(change.replacementMode, ReplacementMode.deferred);
      expect(change.replacementMode, kPlanChangeReplacementMode);
      expect(port.buys.single.offerToken, 'y-base');
    });

    test('a plan change with no old token is refused rather than bought twice', () async {
      const old = StorePurchase(
        productId: 'plus',
        proof: '',
        status: StorePurchaseStatus.purchased,
        store: StoreKind.play,
      );
      expect(await gateway.buy(monthly, replacing: old), isFalse);
      expect(port.buys, isEmpty);
    });
  });

  group('purchase updates', () {
    test('every status maps, with the token as proof and the account id echoed', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      for (final status in PurchaseStatus.values) {
        port.updates.add([purchase(status: status, account: 'acct-1')]);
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
        expect(p.proof, token);
        expect(p.productId, 'plus');
        expect(p.store, StoreKind.play);
        expect(p.accountId, 'acct-1');
        expect(p.orderId, 'GPA.1');
        expect(p.needsFinish, isTrue, reason: 'not acknowledged yet');
      }
      expect(seen.where((p) => p.isSuccessful), hasLength(2));
    });

    test('an acknowledged purchase needs no finish', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([purchase(status: PurchaseStatus.restored, acknowledged: true)]);
      await settle();
      expect(seen.single.needsFinish, isFalse);
      await gateway.finish(seen.single);
      expect(port.completed, isEmpty);
    });

    test('the proof never appears in an error string', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([
        purchase(
          status: PurchaseStatus.error,
          errorMessage: 'Billing said no for $token (try later)',
        ),
      ]);
      await settle();
      final p = seen.single;
      expect(p.errorMessage, isNotNull);
      expect(p.errorMessage, contains('try later'));
      expect(p.errorMessage, isNot(contains(token)));
      expect(p.errorMessage, isNot(contains('tok_AbCdEf')));
    });

    test('an error with no words has no message', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([purchase(status: PurchaseStatus.error, errorMessage: '')]);
      await settle();
      expect(seen.single.errorMessage, isNull);
    });

    test('is one upstream subscription however many listen', () async {
      final a = <StorePurchase>[];
      final b = <StorePurchase>[];
      final s1 = gateway.purchases.listen(a.add);
      final s2 = gateway.purchases.listen(b.add);
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);
      port.updates.add([purchase()]);
      await settle();
      expect(a, hasLength(1));
      expect(b, hasLength(1));
      expect(port.updates.hasListener, isTrue);
    });
  });

  group('finish and restore', () {
    test('acknowledges only when told, and only once', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([purchase()]);
      await settle();
      expect(port.completed, isEmpty, reason: 'nothing is acknowledged by arriving');
      await gateway.finish(seen.single);
      expect(port.completed, hasLength(1));
      await gateway.finish(seen.single);
      expect(port.completed, hasLength(1));
    });

    test('a day pass is used up, so that Play sells it again', () async {
      final seen = <StorePurchase>[];
      final sub = gateway.purchases.listen(seen.add);
      addTearDown(sub.cancel);
      port.updates.add([purchase()]);
      await settle();
      final pass = StorePurchase(
        productId: seen.single.productId,
        proof: seen.single.proof,
        status: seen.single.status,
        store: seen.single.store,
        needsFinish: true,
        boughtAgain: true,
      );
      port.consumeAnswer = BillingResponse.serviceUnavailable;
      await expectLater(
        gateway.finish(pass),
        throwsA(isA<StoreQueryException>()),
        reason: 'the session keeps it and tries again',
      );
      port.consumeAnswer = BillingResponse.ok;
      await gateway.finish(pass);
      await gateway.finish(pass);
      expect(port.consumed, hasLength(2), reason: 'one that failed, one that did not, no third');
      expect(port.completed, isEmpty, reason: 'using it up acknowledges it too');
    });

    test('after a restart the purchase is built again from its token', () async {
      // Nothing is in the gateway's memory: the queue on disk is all there is.
      const pass = StorePurchase(
        productId: 'pass_30',
        proof: token,
        status: StorePurchaseStatus.purchased,
        store: StoreKind.play,
        needsFinish: true,
        boughtAgain: true,
      );
      port.consumeAnswer = BillingResponse.itemNotOwned;
      await gateway.finish(pass);
      expect(port.consumed.single.productID, 'pass_30');
      expect(port.consumed.single.verificationData.serverVerificationData, token);

      const ever = StorePurchase(
        productId: 'ever',
        proof: 'tok-ever',
        status: StorePurchaseStatus.purchased,
        store: StoreKind.play,
        needsFinish: true,
      );
      await gateway.finish(ever);
      final sent = port.completed.single as GooglePlayPurchaseDetails;
      expect(sent.verificationData.serverVerificationData, 'tok-ever');
      expect(sent.billingClientPurchase.isAcknowledged, isFalse, reason: 'or the plugin skips it');
    });

    test('Play that says the product is still held is asked for it', () async {
      final sub = gateway.purchases.listen((_) {});
      addTearDown(sub.cancel);
      port.updates.add([
        purchase(status: PurchaseStatus.error, errorMessage: '${BillingResponse.itemAlreadyOwned}'),
      ]);
      await settle();
      expect(port.restores, 1);
    });

    test('a purchase the gateway never saw is not acknowledged', () async {
      await gateway.finish(
        const StorePurchase(
          productId: 'plus',
          proof: 'other',
          status: StorePurchaseStatus.purchased,
          store: StoreKind.play,
        ),
      );
      expect(port.completed, isEmpty);
    });

    test('restore asks the store to replay', () async {
      await gateway.restore();
      expect(port.restores, 1);
    });

    test('availability and country', () async {
      expect(await gateway.isAvailable(), isTrue);
      port.available = false;
      expect(await gateway.isAvailable(), isFalse);
      expect(await gateway.storefrontCountry(), isNull);
    });
  });

  group('openManage', () {
    test('Google\'s own prompt first: when it fixed the payment, nothing else opens', () async {
      port.message = InAppMessageResponse.subscriptionStatusUpdated;
      expect(
        await gateway.openManage(
          productId: 'plus:monthly',
          fallback: Uri.parse('https://example.com/fix'),
        ),
        isTrue,
      );
      expect(launched, isEmpty);
    });

    test('with no prompt to show, the fallback address opens', () async {
      final fix = Uri.parse('https://example.com/fix');
      expect(await gateway.openManage(productId: 'plus', fallback: fix), isTrue);
      expect(launched, [fix]);
    });

    test('with no fallback, the plain Play subscription page opens', () async {
      expect(await gateway.openManage(productId: 'plus'), isTrue);
      expect(launched.single, Uri.parse('https://play.google.com/store/account/subscriptions'));
    });

    test('a prompt that throws falls through, and a launch that fails says false', () async {
      port.messageThrows = true;
      launchOk = false;
      expect(await gateway.openManage(), isFalse);
      expect(launched, hasLength(1));
    });

    test('once a purchase has shown the package, the page names the product', () async {
      final sub = gateway.purchases.listen((_) {});
      addTearDown(sub.cancel);
      port.updates.add([purchase()]);
      await settle();
      await gateway.openManage(productId: 'plus:yearly');
      expect(launched.single.queryParameters, {'sku': 'plus', 'package': 'nl.example.app'});
    });
  });
}
