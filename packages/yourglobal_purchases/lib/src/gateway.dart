import 'model.dart';

/// The store-facing boundary of the package. No `in_app_purchase` type appears above an
/// implementation of this: the session, the paywall view and every test run against a fake one,
/// with no store, no account and no money.
///
/// Rules every gateway keeps:
///  * [purchases] is subscribed once at start by the session: Play replays pending and
///    unacknowledged purchases then and drops them if nobody listens.
///  * [finish] is called only after the backend said it honoured the purchase. Acknowledging what
///    was not honoured keeps a user's money and gives them nothing; left alone, Play refunds it
///    after three days.
///  * Prices, periods and introductory offers are the store's own (see model.dart).
abstract interface class StoreGateway {
  StoreKind get kind;

  /// Whether the store is present and reachable.
  Future<bool> isAvailable();

  /// Purchase updates: new ones, replays at start and restores.
  Stream<StorePurchase> get purchases;

  /// The store's own records of [productIds], each with the introductory offer this user may take
  /// (null when none, or when the store says they have had it).
  Future<List<StoreProduct>> queryProducts(Set<String> productIds);

  /// Opens the store's purchase sheet. True when the request was accepted; the outcome arrives on
  /// [purchases]. [accountId] is the user's id, set on the purchase (Play's obfuscated account id,
  /// Apple's app account token) so the backend can tell a proof shown under a second account.
  /// [replacing] is the purchase a plan change moves from (month to year).
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing});

  /// Tells the store the purchase was honoured, and that it was used up when it is one that is
  /// bought again ([StorePurchase.boughtAgain]). Throws when the store could not be told: the session
  /// keeps the purchase and does it again later.
  Future<void> finish(StorePurchase purchase);

  /// Asks the store to replay what this account owns; the results arrive on [purchases] as
  /// restored.
  Future<void> restore();

  /// The storefront's country as ISO 3166-1 alpha-2 (`US`), or null when the store does not say.
  /// Apple's rule on a web checkout reads it.
  Future<String?> storefrontCountry();

  /// Opens the store's own place to manage or repair a subscription: Apple's manage sheet, Google's
  /// in-app prompt for [productId] when there is one, otherwise [fallback] (the address the backend
  /// gave as `fix_url`). False when nothing opened.
  Future<bool> openManage({String? productId, Uri? fallback});

  void dispose();
}

/// A store whose subscriptions have offers the catalog can name: a Google Play offer, or an App
/// Store win-back offer.
abstract interface class NamesOffers {
  /// The product [productId], as it was queried (`plus:monthly`), with the offer [offerId] on it.
  /// Null when the store does not give this user that offer: they then see the product as
  /// [StoreGateway.queryProducts] gave it. Asked for one package at a time, because two packages
  /// may sell one product, and only one of them with the offer.
  Future<StoreProduct?> withOffer(String productId, String offerId);
}

/// A store with a place to redeem a code.
abstract interface class RedeemsCodes {
  /// Opens it. What the code gives arrives on [StoreGateway.purchases]. False when nothing opened.
  Future<bool> redeemCode();
}

/// A store that is not there: Linux, the web, a phone with no Play Services. It says that nothing
/// is for sale here.
class NoStoreGateway implements StoreGateway {
  const NoStoreGateway();

  @override
  StoreKind get kind => StoreKind.test;

  @override
  Future<bool> isAvailable() async => false;

  @override
  Stream<StorePurchase> get purchases => const Stream<StorePurchase>.empty();

  @override
  Future<List<StoreProduct>> queryProducts(Set<String> productIds) async => const [];

  @override
  Future<bool> buy(StoreProduct product, {String? accountId, StorePurchase? replacing}) async =>
      false;

  @override
  Future<void> finish(StorePurchase purchase) async {}

  @override
  Future<void> restore() async {}

  @override
  Future<String?> storefrontCountry() async => null;

  @override
  Future<bool> openManage({String? productId, Uri? fallback}) async => false;

  @override
  void dispose() {}
}
