// The App Store half of the store boundary, for iPhone and for Mac (one bundle id sells on both):
// the same code, [StoreKind.macAppStore] when the build runs on macOS.
//
// Pinned against in_app_purchase_storekit 0.4.17+ (StoreKit 2 is the default there). What is true
// of that version:
//  * The proof is the signed transaction (the JWS): for an `SK2PurchaseDetails`,
//    `verificationData.serverVerificationData` is `VerificationResult.jwsRepresentation`. That is
//    what the backend checks (an x5c chain ending at Apple Root CA - G3, for this bundle id and
//    product). `localVerificationData` is the unsigned JSON and is never sent. A StoreKit 1 receipt
//    is a base64 blob the server cannot verify, so [isAvailable] answers false unless StoreKit 2 is
//    on: "not for sale", never taken money.
//  * Finishing is by transaction id (`purchaseID`), so a purchase with none (pending, cancelled) is
//    never kept for finishing, and a restored one (already finished) reads `pendingCompletePurchase
//    == false`.
//  * `applicationUserName` becomes the `appAccountToken` only when it is a UUID; the native side
//    drops anything else without a word. The app's user id is a UUID, so it is passed when it is
//    one and left out, visibly here, when it is not.
//  * The introductory offer is in `subscription.promotionalOffers` with type `introductory` (the
//    native side appends it there), whether or not THIS user may take it.
//    `isIntroductoryOfferEligible` says whether they may; when it cannot be read there is no intro,
//    because no trial words is the safe side.
//  * The plugin gives an offer's price as a number only. A paid introductory price is therefore
//    written in the shape of the product's own formatted price; when that cannot be done, the offer
//    is left out. A free trial needs no price.
//  * A win-back offer is in the same list with type `winBack`. The App Store decides who may have it
//    (`isWinBackOfferEligible`) and takes it off the price itself when the purchase names it. It
//    needs no signature. Only a package that names one asks for it.
//  * `showManageSubscriptions` is not supported on macOS: there the fallback address is used.

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show PlatformException;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:url_launcher/url_launcher.dart';

import '../gateway.dart';
// model.dart's PurchaseStatus (the session's) is not the plugin's: the plugin's is the one used
// here.
import '../model.dart' hide PurchaseStatus;
import 'support.dart';

/// Every call of the plugin that [AppStoreGateway] makes. A test gives it a fake; the real one
/// reaches `InAppPurchase.instance`, and only when a method is called.
abstract class AppStorePort {
  /// False when StoreKit 2 is not on, or the store cannot take payments.
  Future<bool> isAvailable();
  Stream<List<PurchaseDetails>> get purchaseStream;
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids);

  /// Whether this user may take the product's introductory offer. Throws when the store cannot say.
  Future<bool> isIntroOfferEligible(String productId);

  /// Whether this user may have the product's win-back offer [offerId]. Throws when the store cannot
  /// say.
  Future<bool> isWinBackOfferEligible(String productId, String offerId);

  /// Apple's own sheet to type an offer code in. Not on a Mac.
  Future<void> presentCodeSheet();
  Future<bool> buy(PurchaseParam param);
  Future<void> completePurchase(PurchaseDetails details);
  Future<void> restorePurchases();

  /// The storefront's country as Apple writes it: ISO 3166-1 alpha-3.
  Future<String> countryCode();
  Future<void> showManageSubscriptions();
}

class PluginAppStorePort implements AppStorePort {
  const PluginAppStorePort();

  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Future<bool> isAvailable() {
    final iap = _iap; // registering the platform is what settles the StoreKit 2 flag
    if (!InAppPurchaseStoreKitPlatform.isStoreKit2Enabled) return Future<bool>.value(false);
    return iap.isAvailable();
  }

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) =>
      _iap.queryProductDetails(ids);

  @override
  Future<bool> isIntroOfferEligible(String productId) =>
      SK2Product.isIntroductoryOfferEligible(productId);

  @override
  Future<bool> isWinBackOfferEligible(String productId, String offerId) =>
      SK2Product.isWinBackOfferEligible(productId, offerId);

  @override
  Future<void> presentCodeSheet() => _iap
      .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
      .presentCodeRedemptionSheet();

  @override
  Future<bool> buy(PurchaseParam param) => _iap.buyNonConsumable(purchaseParam: param);

  @override
  Future<void> completePurchase(PurchaseDetails details) => _iap.completePurchase(details);

  @override
  Future<void> restorePurchases() => _iap.restorePurchases();

  @override
  Future<String> countryCode() => _iap.countryCode();

  @override
  Future<void> showManageSubscriptions() =>
      _iap.getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>().showManageSubscriptions();
}

class AppStoreGateway implements StoreGateway, NamesOffers, RedeemsCodes {
  /// [kind] is [StoreKind.macAppStore] when the build runs on macOS and [StoreKind.appStore]
  /// otherwise, unless given.
  AppStoreGateway({AppStorePort? port, StoreKind? kind, Future<bool> Function(Uri url)? launch})
    : _port = port ?? const PluginAppStorePort(),
      kind =
          kind ??
          (defaultTargetPlatform == TargetPlatform.macOS
              ? StoreKind.macAppStore
              : StoreKind.appStore),
      _launch = launch ?? _launchExternally;

  final AppStorePort _port;
  final Future<bool> Function(Uri url) _launch;

  @override
  final StoreKind kind;

  final Map<String, ProductDetails> _details = <String, ProductDetails>{};

  /// Purchases the store still waits to hear about, by signed transaction. `finish` completes only
  /// these, and only when told.
  final Map<String, PurchaseDetails> _toFinish = <String, PurchaseDetails>{};

  StreamSubscription<List<PurchaseDetails>>? _subscription;
  StreamController<StorePurchase>? _out;

  @override
  Future<bool> isAvailable() => _port.isAvailable();

  @override
  Stream<StorePurchase> get purchases {
    final existing = _out;
    if (existing != null) return existing.stream;
    // One upstream subscription, fanned out. On StoreKit 2 the first listener also starts the
    // native `Transaction.updates` task, which hands over renewals and unfinished transactions only
    // while it runs: so this is read at start, not when a paywall opens.
    final controller = StreamController<StorePurchase>.broadcast();
    _out = controller;
    _subscription = _port.purchaseStream.listen(
      (batch) {
        for (final details in batch) {
          final proof = details.verificationData.serverVerificationData;
          if (details.pendingCompletePurchase && proof.isNotEmpty && details.purchaseID != null) {
            _toFinish[proof] = details;
          }
          controller.add(storePurchaseOf(details, kind));
        }
      },
      onError: controller.addError,
      onDone: () => unawaited(controller.close()),
    );
    return controller.stream;
  }

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) async {
    final response = await _port.queryProductDetails(productIds);
    final error = response.error;
    if (error != null) throw StoreQueryException(withoutProof(error.message));
    final products = await Future.wait(response.productDetails.map(_toProduct));
    return products.whereType<StoreProduct>().toList();
  }

  Future<StoreProduct?> _toProduct(ProductDetails details) async {
    _details.putIfAbsent(details.id, () => details);
    final sk2 = details is AppStoreProduct2Details ? details.sk2Product : null;
    final subscription = sk2?.subscription;
    return StoreProduct(
      id: details.id,
      title: details.title,
      description: details.description,
      // The App Store's own formatted price for this storefront; never reformatted.
      price: details.price,
      rawPrice: details.rawPrice,
      currencyCode: details.currencyCode,
      period: subscription == null
          ? null
          : isoPeriod(subscription.subscriptionPeriod.value, subscription.subscriptionPeriod.unit),
      intro: subscription == null ? null : await _introFor(details, subscription),
    );
  }

  /// The product with the win-back offer [offerId], only when the App Store says THIS user may have
  /// it. Any doubt is no offer: they then see the normal price.
  @override
  Future<StoreProduct?> withOffer(String productId, String offerId) async {
    final details = _details[productId];
    final subscription = details is AppStoreProduct2Details
        ? details.sk2Product.subscription
        : null;
    if (details == null || subscription == null) return null;
    final offer = subscription.promotionalOffers
        .where((o) => o.type == SK2SubscriptionOfferType.winBack && o.id == offerId)
        .firstOrNull;
    if (offer == null) return null;
    try {
      if (!await _port.isWinBackOfferEligible(productId, offerId)) return null;
    } on Object {
      return null;
    }
    final intro = _offerOf(details, offer);
    if (intro == null) return null;
    return StoreProduct(
      id: details.id,
      title: details.title,
      description: details.description,
      price: details.price,
      rawPrice: details.rawPrice,
      currencyCode: details.currencyCode,
      period: isoPeriod(
        subscription.subscriptionPeriod.value,
        subscription.subscriptionPeriod.unit,
      ),
      intro: intro,
      offerId: offerId,
    );
  }

  /// The introductory offer, only when the store says THIS user may take it. Any doubt is no offer.
  Future<IntroOffer?> _introFor(ProductDetails details, SK2SubscriptionInfo subscription) async {
    SK2SubscriptionOffer? offer;
    for (final candidate in subscription.promotionalOffers) {
      if (candidate.type == SK2SubscriptionOfferType.introductory) {
        offer = candidate;
        break;
      }
    }
    if (offer == null) return null;
    try {
      if (!await _port.isIntroOfferEligible(details.id)) return null;
    } on Object {
      return null; // eligibility cannot be read: no trial words is the safe side
    }
    return _offerOf(details, offer);
  }

  /// An offer in words the paywall can draw, or null when its price cannot be written faithfully.
  static IntroOffer? _offerOf(ProductDetails details, SK2SubscriptionOffer offer) {
    final period = isoPeriod(offer.period.value, offer.period.unit);
    final cycles = offer.periodCount < 1 ? 1 : offer.periodCount;
    switch (offer.paymentMode) {
      case SK2SubscriptionOfferPaymentMode.freeTrial:
        return IntroOffer(kind: IntroKind.free, price: '', period: period, cycles: cycles);
      case SK2SubscriptionOfferPaymentMode.payUpFront:
      case SK2SubscriptionOfferPaymentMode.payAsYouGo:
        final price = formatLike(details.price, offer.price);
        if (price == null) return null;
        final upFront = offer.paymentMode == SK2SubscriptionOfferPaymentMode.payUpFront;
        return IntroOffer(
          kind: upFront ? IntroKind.payUpFront : IntroKind.payAsYouGo,
          price: price,
          period: period,
          cycles: upFront ? 1 : cycles,
        );
    }
  }

  /// [amount] written the way [sample], a store-formatted price, writes a number: same symbol,
  /// spacing and decimal mark. Null when that cannot be done faithfully (no number in the sample,
  /// no grouping rule for a large amount).
  static String? formatLike(String sample, double amount) {
    final match = _number.firstMatch(sample);
    if (match == null || amount.isNaN || amount < 0 || amount >= 1000) return null;
    final token = match.group(0)!;
    final decimal = RegExp(r'([.,])(\d{1,2})$').firstMatch(token);
    String digits;
    if (decimal != null) {
      digits = amount
          .toStringAsFixed(decimal.group(2)!.length)
          .replaceFirst('.', decimal.group(1)!);
    } else {
      if (amount != amount.roundToDouble()) return null;
      digits = amount.round().toString();
    }
    return sample.replaceRange(match.start, match.end, digits);
  }

  static final RegExp _number = RegExp('\\d(?:[\\d.,\\u00a0\\u202f ]*\\d)?');

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) async {
    final details = _details[product.id];
    if (details == null) {
      return false; // buying needs the store's own object, which only a query makes
    }
    // A plan change is just the other product: the same subscription group makes Apple change it,
    // so [replacing] is not used.
    final account = appAccountTokenFor(accountId);
    final offer = product.offerId;
    try {
      return await _port.buy(
        offer == null
            ? PurchaseParam(productDetails: details, applicationUserName: account)
            : Sk2PurchaseParam(
                productDetails: details,
                applicationUserName: account,
                winBackOfferId: offer,
              ),
      );
    } on PlatformException {
      return false;
    }
  }

  /// Finishes the transaction. Only ever after the backend said it honoured it: an unfinished
  /// transaction is handed back at the next launch for another try, which is the App Store's
  /// version of Play's refund window.
  @override
  Future<void> finish(StorePurchase purchase) async {
    final details = _toFinish.remove(purchase.proof);
    if (details == null || details.purchaseID == null) return;
    await _port.completePurchase(details);
  }

  /// Apple's own sheet on an iPhone; a Mac has none, so the App Store's page opens there. What the
  /// code gives arrives as a purchase.
  @override
  Future<bool> redeemCode() async {
    if (kind != StoreKind.macAppStore) {
      try {
        await _port.presentCodeSheet();
        return true;
      } on Object {
        // The page is the next best thing.
      }
    }
    try {
      return await _launch(Uri.https('apps.apple.com', '/redeem'));
    } on Object {
      return false;
    }
  }

  /// On StoreKit 2 this is `Transaction.currentEntitlements`, sent again on the purchase stream as
  /// restored.
  @override
  Future<void> restore() => _port.restorePurchases();

  @override
  Future<String?> storefrontCountry() async {
    try {
      return alpha2OfAlpha3(await _port.countryCode());
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) async {
    if (kind != StoreKind.macAppStore) {
      try {
        await _port.showManageSubscriptions();
        return true;
      } on Object {
        // An iOS older than 15 has no sheet; the address is the next best thing.
      }
    }
    try {
      return await _launch(fallback ?? Uri.https('apps.apple.com', '/account/subscriptions'));
    } on Object {
      return false;
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_out?.close());
    _out = null;
    _toFinish.clear();
    _details.clear();
  }

  /// One plugin purchase flattened into a [StorePurchase]. The proof is the signed transaction; it
  /// is empty on a pending or cancelled update, which carries no transaction. Visible for tests.
  static StorePurchase storePurchaseOf(PurchaseDetails details, StoreKind kind) {
    final proof = details.verificationData.serverVerificationData;
    return StorePurchase(
      productId: details.productID,
      proof: proof,
      status: switch (details.status) {
        PurchaseStatus.pending => StorePurchaseStatus.pending,
        PurchaseStatus.purchased => StorePurchaseStatus.purchased,
        PurchaseStatus.restored => StorePurchaseStatus.restored,
        PurchaseStatus.canceled => StorePurchaseStatus.canceled,
        PurchaseStatus.error => StorePurchaseStatus.error,
      },
      store: kind,
      orderId: details.purchaseID,
      accountId: details is SK2PurchaseDetails ? details.appAccountToken : null,
      errorMessage: storeErrorText(details.error?.message, known: [proof]),
      needsFinish: details.pendingCompletePurchase,
    );
  }

  /// The user's id as StoreKit takes it: a UUID, or nothing.
  static String? appAccountTokenFor(String? accountId) {
    if (accountId == null) return null;
    return _uuid.hasMatch(accountId) ? accountId : null;
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static Future<bool> _launchExternally(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);
}

/// ISO 8601 length of a StoreKit subscription period: `P1W`, `P1M`, `P1Y`, `P7D`.
String isoPeriod(int value, SK2SubscriptionPeriodUnit unit) =>
    'P$value${switch (unit) {
      SK2SubscriptionPeriodUnit.day => 'D',
      SK2SubscriptionPeriodUnit.week => 'W',
      SK2SubscriptionPeriodUnit.month => 'M',
      SK2SubscriptionPeriodUnit.year => 'Y',
    }}';

/// The storefront's country as ISO 3166-1 alpha-2, from the alpha-3 Apple writes. Null for what is
/// not in the table: a country is never guessed (the web checkout button is drawn on `US` only, so
/// a missing country is the safe side).
String? alpha2OfAlpha3(String? alpha3) =>
    alpha3 == null ? null : _alpha3ToAlpha2[alpha3.trim().toUpperCase()];

const Map<String, String> _alpha3ToAlpha2 = {
  'ARE': 'AE',
  'ARG': 'AR',
  'AUS': 'AU',
  'AUT': 'AT',
  'BEL': 'BE',
  'BGR': 'BG',
  'BRA': 'BR',
  'CAN': 'CA',
  'CHE': 'CH',
  'CHL': 'CL',
  'CHN': 'CN',
  'COL': 'CO',
  'CYP': 'CY',
  'CZE': 'CZ',
  'DEU': 'DE',
  'DNK': 'DK',
  'EGY': 'EG',
  'ESP': 'ES',
  'EST': 'EE',
  'FIN': 'FI',
  'FRA': 'FR',
  'GBR': 'GB',
  'GRC': 'GR',
  'HKG': 'HK',
  'HRV': 'HR',
  'HUN': 'HU',
  'IDN': 'ID',
  'IND': 'IN',
  'IRL': 'IE',
  'ISL': 'IS',
  'ISR': 'IL',
  'ITA': 'IT',
  'JPN': 'JP',
  'KOR': 'KR',
  'KWT': 'KW',
  'LIE': 'LI',
  'LTU': 'LT',
  'LUX': 'LU',
  'LVA': 'LV',
  'MEX': 'MX',
  'MLT': 'MT',
  'MYS': 'MY',
  'NLD': 'NL',
  'NOR': 'NO',
  'NZL': 'NZ',
  'PHL': 'PH',
  'POL': 'PL',
  'PRT': 'PT',
  'QAT': 'QA',
  'ROU': 'RO',
  'SAU': 'SA',
  'SGP': 'SG',
  'SVK': 'SK',
  'SVN': 'SI',
  'SWE': 'SE',
  'THA': 'TH',
  'TUR': 'TR',
  'TWN': 'TW',
  'UKR': 'UA',
  'USA': 'US',
  'VNM': 'VN',
  'ZAF': 'ZA',
};
