// The types the store gateways, the purchase session and the paywall view share.
//
// Three rules sit under every type here:
//  * A price, a period and an introductory offer come from the store on the phone and from nowhere
//    else. Nothing here is ever worked out from a number the server sent.
//  * An introductory offer is on a product only when the store says THIS user may take it. No offer
//    on the product means no trial words anywhere.
//  * A purchase token or a signed transaction is a bearer credential: it lives in the gateway, the
//    queue and the call to the backend, and in no state, no message and no log.

import 'package:flutter/foundation.dart';

/// Which store a purchase went through.
enum StoreKind {
  play('android', 'google'),
  appStore('ios', 'apple'),
  macAppStore('macos', 'apple'),
  test('test', 'test');

  const StoreKind(this.platform, this.vendor);

  /// What `POST …/me/purchases` calls the platform: `android`, `ios`, `macos` or `test`.
  final String platform;

  /// Whose product ids a package names: `google` or `apple`. The test store sells the apple one, and
  /// the google one of an app that is not in the App Store.
  final String vendor;
}

/// How an introductory offer is paid.
enum IntroKind { free, payUpFront, payAsYouGo }

/// An introductory offer on a product, which THIS user may take. Never built for somebody who may
/// not.
@immutable
class IntroOffer {
  const IntroOffer({
    required this.kind,
    required this.price,
    required this.period,
    this.cycles = 1,
    this.endsAt,
  });

  final IntroKind kind;

  /// The store's own formatted price of one cycle of the offer; empty when it is free.
  final String price;

  /// ISO 8601 length of one cycle: `P7D`, `P1W`, `P1M`, `P3M`.
  final String period;

  /// How many cycles it runs.
  final int cycles;

  /// A date the offer itself ends, when the store says one (a win-back or promotional offer).
  final DateTime? endsAt;
}

/// A product as the store describes it on this phone, for this user.
@immutable
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.title,
    required this.price,
    required this.rawPrice,
    required this.currencyCode,
    this.period,
    this.intro,
    this.offerToken,
    this.offerId,
    this.description = '',
  });

  /// The store's id for it (Play's `product:base_plan` when the manifest names a base plan).
  final String id;
  final String title;
  final String description;

  /// The store's own localised, formatted price of one period. Always the text drawn.
  final String price;

  /// The price as a number, for working out a per-month figure and for comparing: never drawn by
  /// itself.
  final double rawPrice;
  final String currencyCode;

  /// ISO 8601 period a subscription renews on (`P1W`, `P1M`, `P3M`, `P6M`, `P1Y`); null for a
  /// one-off purchase.
  final String? period;

  /// What this user may take first, or null.
  final IntroOffer? intro;

  /// Play's offer token for [intro]; opaque, stays in the gateway.
  final String? offerToken;

  /// The App Store win-back offer [intro] is, when it is one: the App Store said this user may have
  /// it, and the purchase names it.
  final String? offerId;

  bool get isSubscription => period != null;
}

/// Where a purchase update is in the store's own lifecycle. Nothing here says the user has the
/// plan: only the backend says that.
enum StorePurchaseStatus { pending, purchased, restored, canceled, error }

/// One purchase update, flattened out of a plugin's types. Its [proof] is a bearer credential.
@immutable
class StorePurchase {
  const StorePurchase({
    required this.productId,
    required this.proof,
    required this.status,
    required this.store,
    this.orderId,
    this.accountId,
    this.errorMessage,
    this.needsFinish = false,
    this.boughtAgain = false,
  });

  final String productId;

  /// What the backend checks with the store: Play's purchase token, the App Store's signed
  /// transaction, the test store's grant.
  final String proof;
  final StorePurchaseStatus status;
  final StoreKind store;
  final String? orderId;

  /// The user's id as set on the purchase (Play's obfuscated account id, Apple's account token),
  /// echoed back.
  final String? accountId;
  final String? errorMessage;

  /// The store still waits to be told it was honoured.
  final bool needsFinish;

  /// The product is bought again and again (a day pass, a pack). Finishing it then says that it was
  /// used up: Google Play sells the same product a second time only after that.
  final bool boughtAgain;

  bool get isSuccessful =>
      status == StorePurchaseStatus.purchased || status == StorePurchaseStatus.restored;
}

/// One package of an offering with what the store says of its product here.
@immutable
class PaywallPackage {
  const PaywallPackage({
    required this.id,
    required this.purchase,
    this.product,
    this.plan = '',
    this.days = 0,
    this.uses = 0,
  });

  /// The offering's id for it: what a paywall component names (`month`, `year`).
  final String id;

  /// The manifest's purchase.
  final String purchase;

  /// The plan it gives; empty for a pack.
  final String plan;

  /// How many days a pass lasts; 0 for anything else.
  final int days;

  /// How many uses a pack gives; 0 for anything else.
  final int uses;

  /// The store's product; null while the store has not answered, or when the store does not sell it
  /// here.
  final StoreProduct? product;
}

/// Where the one purchase of this install is. Kept across screens and restarts by the session;
/// every screen reads this one.
sealed class PurchaseStatus {
  const PurchaseStatus();

  /// A control shows a spinner and takes no second tap while it is.
  bool get isOpen => switch (this) {
    PurchaseBuying() || PurchasePending() || PurchaseVerifying() || PurchaseDeferred() => true,
    _ => false,
  };
}

/// Nothing in flight.
final class PurchaseIdle extends PurchaseStatus {
  const PurchaseIdle();
}

/// There is no store on this phone, or it cannot be reached.
final class PurchaseNoStore extends PurchaseStatus {
  const PurchaseNoStore();
}

/// The store's sheet is open for [packageId].
final class PurchaseBuying extends PurchaseStatus {
  const PurchaseBuying(this.packageId);
  final String packageId;
}

/// The store says the payment is not final (a slow method, a parent's approval). No money has
/// moved; nothing is granted.
final class PurchasePending extends PurchaseStatus {
  const PurchasePending();
}

/// The store took the payment and the backend is deciding.
final class PurchaseVerifying extends PurchaseStatus {
  const PurchaseVerifying();
}

/// The store took the payment and the backend could not be reached: the proof is kept and sent
/// again, with growing waits.
final class PurchaseDeferred extends PurchaseStatus {
  const PurchaseDeferred({this.nextTry, this.attempts = 0});
  final DateTime? nextTry;
  final int attempts;
}

/// The backend gave what was bought: the plan, or the pack.
final class PurchaseEntitled extends PurchaseStatus {
  const PurchaseEntitled({this.plan = '', this.provisional = false, this.purchase = ''});

  /// The plan's name in the manifest; empty for a pack, which gives no plan.
  final String plan;

  /// The manifest's purchase, when it is known.
  final String purchase;

  /// Whether a pack was bought, or something else that gives no plan.
  bool get isPack => plan.isEmpty && purchase.isNotEmpty;

  /// Access for up to 24 hours while the store cannot be asked: taken back if the store then
  /// refuses.
  final bool provisional;
}

/// The backend refused the proof. The phone keeps it and can try again; [attemptId] is the number a
/// support conversation carries (never the proof itself).
final class PurchaseRefused extends PurchaseStatus {
  const PurchaseRefused({this.code = '', this.attemptId, this.belongsToAnotherAccount = false});
  final String code;
  final String? attemptId;

  /// The proof is held by another account: say so, and offer to sign in to that one.
  final bool belongsToAnotherAccount;
}

/// The store failed before any money moved, or the user closed its sheet.
final class PurchaseFailed extends PurchaseStatus {
  const PurchaseFailed({this.message, this.cancelled = false});
  final String? message;
  final bool cancelled;
}

/// What a restore found.
enum RestoreOutcome {
  /// The store had purchases, and they went to the backend.
  found,

  /// The store had none for this account.
  nothing,

  /// The store has purchases that the backend holds under another account: the user signs in to
  /// that one.
  anotherAccount,
}

/// What the paywall view needs from the purchase session, and nothing else. `PurchaseSession`
/// implements it; a test gives the view a fake one. The view never reaches a gateway, a queue or
/// the network.
abstract interface class PaywallHost implements Listenable {
  /// The app's name and the plan's, for `{{app}}` and `{{plan}}`.
  String get appName;
  String get planName;

  /// What the user reads for [plan], a plan's name in the manifest: `plus` is "Plus".
  String planLabel(String plan);

  /// When the user's running [plan] ends, or null when they have none or it has no end. A pass that
  /// is bought before then counts from this date.
  DateTime? planEnds(String plan);

  /// The store of this phone: the place to cancel, and the last day to do it, are the store's.
  StoreKind get storeKind;

  /// The offering's own values, for `{{values.<name>}}`.
  Map<String, Object?> get values;

  /// What is known of this user and this screen for a component's `when` (country, plan_state,
  /// signed_in, trial_used, …). The view adds `selected_package`, `intro_offer`, `width` and `dark`
  /// itself.
  Map<String, Object?> get facts;

  /// The offering's packages in order, each with what the store says of its product.
  List<PaywallPackage> get packages;

  /// True once the store has answered for the products (or has said it cannot).
  bool get productsLoaded;

  /// The chosen package's id; select changes it.
  String? get selectedId;
  void select(String packageId);

  PurchaseStatus get status;
  bool get signedIn;

  /// Whether the web checkout button may be drawn: only on Apple's United States storefront, and
  /// only when the server says a package can be bought that way (it does not yet, so never).
  bool get webCheckoutAllowed;

  /// The time a countdown is measured against: the phone's clock, never before a server time it has
  /// seen.
  DateTime now();

  /// Buys the selected package. The outcome arrives on [status].
  Future<void> buy();

  /// Asks the store for what this account owns and tells the backend.
  Future<void> restore();

  /// What the last [restore] on this paywall found; null before one, and while one runs.
  RestoreOutcome? get lastRestore;

  /// A paywall's buttons.
  void close();
  Future<void> signIn();
  Future<void> openLink(Uri url);
  Future<void> webCheckout();

  /// Reloads the products after a failure.
  Future<void> retry();
}
