// What happens around a paywall, told to the app: `PurchaseSession(onEvent: …)`. For the app's own
// analytics; our backend keeps its own figures and needs none of it.
import 'package:flutter/foundation.dart';

import 'model.dart';

/// What happened. [PaywallEvent.name] is the word to send on.
enum PaywallEventType {
  /// A paywall was drawn.
  shown('paywall_shown'),

  /// The user chose another package.
  packageSelected('paywall_package_selected'),

  /// The app store's own sheet was asked for.
  purchaseStarted('purchase_started'),

  /// The user closed that sheet.
  purchaseCancelled('purchase_cancelled'),

  /// The store could not make the purchase. Nothing was charged.
  purchaseFailed('purchase_failed'),

  /// The payment is not final: a slow method, or a parent who has to agree.
  purchasePending('purchase_pending'),

  /// The backend confirmed the purchase. Told once for each purchase that this phone made, also
  /// when the answer came after a restart. Not told for a renewal or a restore.
  purchased('purchased'),

  /// The backend did not accept the store's proof.
  purchaseRefused('purchase_refused'),

  /// The user asked for their earlier purchases, and there were some.
  restored('purchases_restored'),

  /// The paywall was closed.
  closed('paywall_closed');

  const PaywallEventType(this.name);

  final String name;
}

/// One thing that happened around a paywall. It holds no purchase token, no signed transaction and
/// nothing about who the user is, and not the values the app gave when it opened the paywall.
@immutable
class PaywallEvent {
  const PaywallEvent({
    required this.type,
    required this.store,
    this.placement,
    this.offering,
    this.paywall,
    this.secondOffer = false,
    this.viewId,
    this.package,
    this.purchase,
    this.plan,
    this.price,
    this.currency,
    this.offer,
  });

  final PaywallEventType type;

  /// The store of this phone. [StoreKind.test] takes no money: leave its purchases out of a revenue
  /// report.
  final StoreKind store;

  /// Where the paywall was opened, the offering it showed, and the paywall that drew it (null for
  /// the one built into the app). Null when the purchase did not come from a paywall, or was
  /// confirmed after a restart.
  final String? placement;
  final String? offering;
  final String? paywall;

  /// Whether it was the second offer, shown after the first was closed.
  final bool secondOffer;

  /// One id for everything that belongs to one opening.
  final String? viewId;

  /// The package (`year`), the purchase of the manifest it is (`plus_year`) and the plan it gives.
  final String? package;
  final String? purchase;
  final String? plan;

  /// The store's price of one period, as a number in [currency]. With an [offer] the user pays that
  /// first: a free trial has taken no money yet.
  final double? price;
  final String? currency;
  final IntroKind? offer;

  /// The word to send on: `paywall_shown`, `purchased`.
  String get name => type.name;

  /// Everything that is known, ready to send on.
  Map<String, Object> get properties => {
    'store': store.platform,
    'placement': ?placement,
    'offering': ?offering,
    'paywall': ?paywall,
    if (secondOffer) 'second_offer': true,
    'view_id': ?viewId,
    'package': ?package,
    'purchase': ?purchase,
    'plan': ?plan,
    'price': ?price,
    'currency': ?currency,
    if (offer != null)
      'offer': switch (offer!) {
        IntroKind.free => 'free_trial',
        IntroKind.payUpFront => 'paid_up_front',
        IntroKind.payAsYouGo => 'paid_each_period',
      },
  };

  @override
  String toString() => 'PaywallEvent($name, $properties)';
}
