// The Google Play half of the store boundary, with what a paywall needs: the store's own price and
// period, the introductory offer THIS user may take, base plans, plan change and the payment-fix
// prompt.
//
// Pinned against in_app_purchase 3.3.x / in_app_purchase_android 0.5.x (Play Billing Library 8).
// What is true of that version:
//  * The purchase token is `verificationData.serverVerificationData`; `localVerificationData` is
//    the original JSON and is never sent.
//  * There is no `obfuscatedAccountId` field on the purchase param: `applicationUserName` is what
//    reaches `launchBillingFlow` and comes back on the purchase as `obfuscatedAccountId`.
//  * A subscription with several base plans and offers yields one `GooglePlayProductDetails` per
//    offer, all sharing the product id, and the plugin's own `price` is the FIRST pricing phase:
//    during a free trial it is "Free". So every price here is read off the base plan's recurring
//    phase of the raw `ProductDetailsWrapper`, never off `details.price`.
//  * Play lists only the offers this user may take. An offer in the list is therefore an offer to
//    show.
//
// This class is never constructed off Android with a real port: the platform picks it
// (platform_gateway.dart) before the plugin is reached, and constructing it touches no plugin.

import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:url_launcher/url_launcher.dart';

import '../gateway.dart';
// model.dart's PurchaseStatus (the session's) is not the plugin's: the plugin's is the one used
// here.
import '../model.dart' hide PurchaseStatus;
import 'support.dart';

/// How a plan change (month to year) takes effect. One place, so the choice is one line to change.
///
/// `deferred`: the new plan starts when the paid period of the old one ends, with nothing charged
/// now and no proration. The account says so: "Changes to yearly on 3 February". An immediate
/// switch would charge a prorated price the user never saw on the paywall.
const ReplacementMode kPlanChangeReplacementMode = ReplacementMode.deferred;

/// Every call of the plugin that [PlayGateway] makes. A test gives it a fake; the real one reaches
/// `InAppPurchase.instance`, and only when a method is called.
abstract class PlayStorePort {
  Future<bool> isAvailable();
  Stream<List<PurchaseDetails>> get purchaseStream;
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids);
  Future<bool> buy(GooglePlayPurchaseParam param);
  Future<void> completePurchase(PurchaseDetails details);
  Future<void> restorePurchases();

  /// Google's in-app message (the "fix your payment" prompt). Account-wide, not per product.
  Future<InAppMessageResponse> showInAppMessages();
}

/// The plugin, reached lazily: `InAppPurchase.instance` registers the Android platform on first
/// touch.
class PluginPlayStorePort implements PlayStorePort {
  const PluginPlayStorePort();

  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) =>
      _iap.queryProductDetails(ids);

  @override
  Future<bool> buy(GooglePlayPurchaseParam param) => _iap.buyNonConsumable(purchaseParam: param);

  @override
  Future<void> completePurchase(PurchaseDetails details) => _iap.completePurchase(details);

  @override
  Future<void> restorePurchases() => _iap.restorePurchases();

  @override
  Future<InAppMessageResponse> showInAppMessages() async {
    final result = await _iap
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .showInAppMessages();
    return result.responseCode;
  }
}

class PlayGateway implements StoreGateway, NamesOffers {
  @override
  Map<String, String> offerIds = const {};

  PlayGateway({PlayStorePort? port, Future<bool> Function(Uri url)? launch, String? packageName})
    : _port = port ?? const PluginPlayStorePort(),
      _launch = launch ?? _launchExternally,
      _package = packageName;

  final PlayStorePort _port;
  final Future<bool> Function(Uri url) _launch;

  /// The app's package name, learned from a purchase seen (or given), for the deep link to its
  /// subscription page.
  String? _package;

  /// What `buy` needs per full product id: the plugin's details object (its `.id` is the
  /// subscription id) and the offer token.
  final Map<String, _Choice> _choices = <String, _Choice>{};

  /// Purchases the store still waits to hear about, by token. `finish` completes only these, and
  /// only when told.
  final Map<String, PurchaseDetails> _toFinish = <String, PurchaseDetails>{};

  StreamSubscription<List<PurchaseDetails>>? _subscription;
  StreamController<StorePurchase>? _out;

  @override
  StoreKind get kind => StoreKind.play;

  @override
  Future<bool> isAvailable() => _port.isAvailable();

  @override
  Stream<StorePurchase> get purchases {
    final existing = _out;
    if (existing != null) return existing.stream;
    // One upstream subscription, fanned out: the plugin delivers every event to every listener, so
    // two would verify each purchase twice. Play replays pending and unacknowledged purchases to
    // the first listener and drops them when nobody listens.
    final controller = StreamController<StorePurchase>.broadcast();
    _out = controller;
    _subscription = _port.purchaseStream.listen(
      (batch) {
        for (final details in batch) {
          final proof = details.verificationData.serverVerificationData;
          if (details.pendingCompletePurchase && proof.isNotEmpty) _toFinish[proof] = details;
          controller.add(_toStorePurchase(details));
        }
      },
      onError: controller.addError,
      onDone: () => unawaited(controller.close()),
    );
    return controller.stream;
  }

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) async {
    final subscriptionIds = <String>{for (final id in productIds) _split(id).product};
    final response = await _port.queryProductDetails(subscriptionIds);
    final error = response.error;
    if (error != null) throw StoreQueryException(withoutProof(error.message));

    final byId = <String, GooglePlayProductDetails>{};
    for (final details in response.productDetails) {
      if (details is GooglePlayProductDetails) byId.putIfAbsent(details.id, () => details);
    }

    final out = <StoreProduct>[];
    for (final id in productIds) {
      final (product: subscriptionId, plan: plan) = _split(id);
      final details = byId[subscriptionId];
      if (details == null) continue;
      final wrapper = details.productDetails;
      final built = wrapper.productType == ProductType.subs
          ? _subscriptionProduct(id, wrapper, plan)
          : _oneOff(id, wrapper);
      if (built == null) continue;
      _choices[id] = _Choice(details, built.offerToken);
      out.add(built);
    }
    return out;
  }

  StoreProduct? _oneOff(String id, ProductDetailsWrapper wrapper) {
    final offer = wrapper.oneTimePurchaseOfferDetails;
    if (offer == null) return null;
    return StoreProduct(
      id: id,
      title: wrapper.title,
      description: wrapper.description,
      price: offer.formattedPrice,
      rawPrice: offer.priceAmountMicros / 1000000.0,
      currencyCode: offer.priceCurrencyCode,
    );
  }

  StoreProduct? _subscriptionProduct(String id, ProductDetailsWrapper wrapper, String? plan) {
    final offers = wrapper.subscriptionOfferDetails ?? const <SubscriptionOfferDetailsWrapper>[];
    if (offers.isEmpty) return null;
    final basePlanId = plan ?? offers.first.basePlanId;
    final mine = offers.where((o) => o.basePlanId == basePlanId).toList();
    if (mine.isEmpty) return null;

    // The base plan itself is the entry with no offer id; its recurring phase is what is charged
    // once any offer is over.
    final base = mine.firstWhere((o) => o.offerId == null, orElse: () => mine.first);
    final recurring = _recurringPhase(base.pricingPhases);
    if (recurring == null) return null;

    // The offer the catalog names, when Play lists it to this user.
    final named = offerIds[id] == null
        ? null
        : mine.where((o) => o.offerId == offerIds[id]).firstOrNull;
    // Play lists only offers this user may take, so the first one that starts below the plain price
    // is theirs to see.
    IntroOffer? intro;
    String token = base.offerIdToken;
    if (named != null) {
      intro = _introOf(named.pricingPhases, recurring);
      token = named.offerIdToken;
    }
    for (final offer in named != null ? const <SubscriptionOfferDetailsWrapper>[] : mine) {
      if (offer.offerId == null) continue;
      final found = _introOf(offer.pricingPhases, recurring);
      if (found == null) continue;
      intro = found;
      token = offer.offerIdToken;
      break;
    }

    return StoreProduct(
      id: id,
      title: wrapper.title,
      description: wrapper.description,
      price: recurring.formattedPrice,
      rawPrice: recurring.priceAmountMicros / 1000000.0,
      currencyCode: recurring.priceCurrencyCode,
      period: recurring.billingPeriod,
      intro: intro,
      offerToken: token,
    );
  }

  static PricingPhaseWrapper? _recurringPhase(List<PricingPhaseWrapper> phases) {
    if (phases.isEmpty) return null;
    for (final phase in phases.reversed) {
      if (phase.recurrenceMode == RecurrenceMode.infiniteRecurring) return phase;
    }
    return phases.last;
  }

  /// The first phase of an offer's chain, when it is a free trial or a lower price than the plain
  /// one.
  static IntroOffer? _introOf(List<PricingPhaseWrapper> phases, PricingPhaseWrapper recurring) {
    if (phases.isEmpty) return null;
    final first = phases.first;
    if (first.recurrenceMode == RecurrenceMode.infiniteRecurring) return null;
    final free = first.priceAmountMicros == 0;
    if (!free && first.priceAmountMicros >= recurring.priceAmountMicros) return null;
    final cycles = first.billingCycleCount < 1 ? 1 : first.billingCycleCount;
    return IntroOffer(
      kind: free
          ? IntroKind.free
          : (first.recurrenceMode == RecurrenceMode.finiteRecurring && cycles > 1
                ? IntroKind.payAsYouGo
                : IntroKind.payUpFront),
      price: free ? '' : first.formattedPrice,
      period: first.billingPeriod,
      cycles: cycles,
    );
  }

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) async {
    final choice = _choices[product.id];
    // Buying needs the plugin's own details object, which only a query makes. Not accepted, not a
    // crash.
    if (choice == null) return false;

    ChangeSubscriptionParam? change;
    if (replacing != null) {
      if (replacing.proof.isEmpty) {
        return false; // no old token, no plan change: a second subscription would double-charge
      }
      change = ChangeSubscriptionParam(
        oldPurchaseDetails: _oldPurchase(replacing),
        replacementMode: kPlanChangeReplacementMode,
      );
    }
    try {
      return await _port.buy(
        GooglePlayPurchaseParam(
          productDetails: choice.details,
          // Not a field named obfuscatedAccountId: this is what reaches
          // launchBillingFlow(accountId:) and comes back on the purchase, so the backend can tell
          // one token shown under a second account.
          applicationUserName: accountId,
          offerToken: product.offerToken ?? choice.offerToken,
          changeSubscriptionParam: change,
        ),
      );
    } on PlatformException {
      return false;
    }
  }

  /// The plugin reads only the product id and the token of the old purchase; an acknowledged one is
  /// not kept here, so it is built from what the caller holds.
  GooglePlayPurchaseDetails _oldPurchase(StorePurchase old) {
    final productId = _split(old.productId).product;
    return GooglePlayPurchaseDetails(
      purchaseID: old.orderId,
      productID: productId,
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: old.proof,
        source: 'google_play',
      ),
      transactionDate: null,
      billingClientPurchase: PurchaseWrapper(
        orderId: old.orderId ?? '',
        packageName: _package ?? '',
        purchaseTime: 0,
        purchaseToken: old.proof,
        signature: '',
        products: <String>[productId],
        isAutoRenewing: true,
        originalJson: '',
        isAcknowledged: true,
        purchaseState: PurchaseStateWrapper.purchased,
      ),
      status: PurchaseStatus.purchased,
    );
  }

  /// Acknowledges the purchase. Only ever after the backend said it honoured it: acknowledging what
  /// was not honoured keeps the user's money and gives them nothing, and left alone Play refunds it
  /// after three days.
  @override
  Future<void> finish(StorePurchase purchase) async {
    final details = _toFinish.remove(purchase.proof);
    if (details == null) return;
    await _port.completePurchase(details);
  }

  @override
  Future<void> restore() => _port.restorePurchases();

  @override
  Future<String?> storefrontCountry() async => null;

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) async {
    try {
      final result = await _port.showInAppMessages();
      if (result == InAppMessageResponse.subscriptionStatusUpdated) return true;
    } on Object {
      // No prompt to show here; the page below is the next best thing.
    }
    final target = fallback ?? _subscriptionsPage(productId);
    try {
      return await _launch(target);
    } on Object {
      return false;
    }
  }

  Uri _subscriptionsPage(String? productId) {
    final package = _package;
    if (productId == null || package == null || package.isEmpty) {
      return Uri.https('play.google.com', '/store/account/subscriptions');
    }
    return Uri.https('play.google.com', '/store/account/subscriptions', {
      'sku': _split(productId).product,
      'package': package,
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_out?.close());
    _out = null;
    _toFinish.clear();
    _choices.clear();
  }

  StorePurchase _toStorePurchase(PurchaseDetails details) {
    final android = details is GooglePlayPurchaseDetails ? details.billingClientPurchase : null;
    final package = android?.packageName;
    if (package != null && package.isNotEmpty) _package ??= package;
    final proof = details.verificationData.serverVerificationData;
    return StorePurchase(
      // The store's own id: the subscription, not the base plan. Which base plan was bought is for
      // the backend to read off Google.
      productId: details.productID,
      proof: proof,
      status: switch (details.status) {
        PurchaseStatus.pending => StorePurchaseStatus.pending,
        PurchaseStatus.purchased => StorePurchaseStatus.purchased,
        PurchaseStatus.restored => StorePurchaseStatus.restored,
        PurchaseStatus.canceled => StorePurchaseStatus.canceled,
        PurchaseStatus.error => StorePurchaseStatus.error,
      },
      store: StoreKind.play,
      orderId: android?.orderId ?? details.purchaseID,
      accountId: android?.obfuscatedAccountId,
      errorMessage: storeErrorText(details.error?.message, known: [proof]),
      needsFinish: details.pendingCompletePurchase,
    );
  }

  /// `product:base_plan` into its two parts; a plain id has no plan.
  static ({String product, String? plan}) _split(String id) {
    final colon = id.indexOf(':');
    if (colon < 0) return (product: id, plan: null);
    return (product: id.substring(0, colon), plan: id.substring(colon + 1));
  }

  static Future<bool> _launchExternally(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);
}

class _Choice {
  const _Choice(this.details, this.offerToken);
  final GooglePlayProductDetails details;
  final String? offerToken;
}
