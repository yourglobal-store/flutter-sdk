// What the app puts in front of this user to buy: the answer of GET …/offerings. The prices are
// never here: the phone's store names them, in the user's own currency.

import 'backend.dart' show AppBackend;

/// One thing to buy, with its product in each store.
class OfferingPackage {
  const OfferingPackage({
    required this.id,
    required this.purchase,
    this.google = '',
    this.apple = '',
    this.googleOffer = '',
    this.appleOffer = '',
    this.plan = '',
    this.subscription = false,
    this.days = 0,
    this.consumable = false,
    this.uses = 0,
  });

  /// The package's own id inside the offering (`month`, `year`): what a paywall's components name.
  final String id;

  /// The manifest's purchase this is.
  final String purchase;

  /// The product's id in Play (with `:base_plan` when the manifest names one) and in the App Store;
  /// empty where it is not sold.
  final String google;
  final String apple;

  /// The Play offer the catalog names for this package; empty when the phone takes the offer
  /// itself.
  final String googleOffer;

  /// The App Store win-back offer the catalog names for this package; empty when it names none. The
  /// App Store says who may have it.
  final String appleOffer;

  /// The plan (the entitlement) it gives.
  final String plan;

  /// A subscription renews by itself; otherwise [days] is how long one purchase lasts.
  final bool subscription;
  final int days;

  /// Bought for one result of the app (a poster), and then used up.
  final bool consumable;

  /// How many uses a pack gives; 0 for anything that is not a pack.
  final int uses;

  /// Whether it is the user's, on every phone they sign in to (a subscription or a pass). What is
  /// not (a pack, something unlocked once) is held by the install that bought it, and goes to
  /// `POST purchases` ([AppBackend.verifyPurchase]).
  bool get belongsToUser => subscription || days > 0 || plan.isNotEmpty;

  /// Whether the same product is bought again and again. Google Play sells it a second time only
  /// after the first was used up, which the app has to say.
  bool get boughtAgain => !subscription && (consumable || uses > 0 || days > 0);

  /// The id the app asks Play by: `product:base_plan` when the server names a plan (a kept copy
  /// holds it joined already).
  static String _play(String product, String plan) =>
      product.isEmpty || plan.isEmpty || product.contains(':') ? product : '$product:$plan';

  static OfferingPackage of(Object? v) {
    final m = v is Map ? v : const {};
    return OfferingPackage(
      id: m['id'] as String? ?? '',
      purchase: m['purchase'] as String? ?? '',
      google: _play(m['google'] as String? ?? '', m['google_base_plan'] as String? ?? ''),
      apple: m['apple'] as String? ?? '',
      googleOffer: m['google_offer'] as String? ?? '',
      appleOffer: m['apple_offer'] as String? ?? '',
      plan: m['plan'] as String? ?? '',
      subscription: m['subscription'] == true,
      days: (m['days'] as num?)?.toInt() ?? 0,
      consumable: m['consumable'] == true,
      uses: (m['uses'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'purchase': purchase,
    if (google.isNotEmpty) 'google': google,
    if (apple.isNotEmpty) 'apple': apple,
    if (googleOffer.isNotEmpty) 'google_offer': googleOffer,
    if (appleOffer.isNotEmpty) 'apple_offer': appleOffer,
    if (plan.isNotEmpty) 'plan': plan,
    if (subscription) 'subscription': true,
    if (days > 0) 'days': days,
    if (consumable) 'consumable': true,
    if (uses > 0) 'uses': uses,
  };
}

/// How often the app may open a paywall by itself: at most [times] in any [days] days. A paywall the
/// user asked for is never held back by it.
class ShowLimit {
  const ShowLimit({required this.times, required this.days});

  final int times;
  final int days;

  static ShowLimit? of(Object? v) {
    if (v is! Map) return null;
    final times = (v['times'] as num?)?.toInt() ?? 0;
    final days = (v['days'] as num?)?.toInt() ?? 0;
    return times < 1 || days < 1 ? null : ShowLimit(times: times, days: days);
  }

  Map<String, Object?> toJson() => {'times': times, 'days': days};
}

/// What one placement shows this user.
class Placement {
  const Placement({
    required this.name,
    this.offering,
    this.because = '',
    this.experiment,
    this.experimentArm,
    this.paywall = '',
    this.paywallHash = '',
    this.packages = const [],
    this.selected = '',
    this.values = const {},
    this.onClose,
    this.limit,
  });

  final String name;

  /// The offering's name; null when the placement shows nothing to this user.
  final String? offering;

  /// What decided it: `default`, `rule:<name or number>` or `experiment:<name>`.
  final String because;
  final String? experiment;
  final String? experimentArm;

  /// The name of the paywall that draws it; empty when none does.
  final String paywall;

  /// The hash of the content of the newest live version of it this build can draw whole
  /// (`paywall_hash`, asked for with the schema the build draws). Empty with an answer from the
  /// server means nothing is published or it was switched off: the paywall built into the app is
  /// drawn, not a copy kept before, so that switching one off works.
  final String paywallHash;
  final List<OfferingPackage> packages;

  /// The package that is chosen when the paywall opens.
  final String selected;

  /// The offering's own values a paywall's words may name as `{{values.<name>}}`.
  final Map<String, Object?> values;

  /// The one other offering to show after this one was closed without a purchase; null for none.
  final Placement? onClose;

  /// How often the app may open this placement by itself; null for no limit.
  final ShowLimit? limit;

  bool get isEmpty => offering == null;

  static Placement of(String name, Object? v) {
    final m = v is Map ? v : const {};
    final exp = m['experiment'], second = m['on_close'];
    return Placement(
      name: name,
      offering: m['offering'] as String?,
      because: m['because'] as String? ?? '',
      experiment: exp is Map ? exp['name'] as String? : null,
      experimentArm: exp is Map ? exp['arm'] as String? : null,
      paywall: m['paywall'] as String? ?? '',
      paywallHash: m['paywall_hash'] as String? ?? '',
      packages: ((m['packages'] as List?) ?? const []).map(OfferingPackage.of).toList(),
      selected: m['selected'] as String? ?? '',
      values: m['values'] is Map ? (m['values'] as Map).cast<String, Object?>() : const {},
      onClose: second is Map ? Placement.of(name, second) : null,
      limit: ShowLimit.of(m['limit']),
    );
  }

  Map<String, Object?> toJson() => {
    'offering': offering,
    'because': because,
    if (experiment != null) 'experiment': {'name': experiment, 'arm': experimentArm},
    if (paywall.isNotEmpty) 'paywall': paywall,
    if (paywallHash.isNotEmpty) 'paywall_hash': paywallHash,
    'packages': packages.map((p) => p.toJson()).toList(),
    if (selected.isNotEmpty) 'selected': selected,
    'values': values,
    if (onClose != null) 'on_close': onClose!.toJson(),
    if (limit != null) 'limit': limit!.toJson(),
  };
}

/// The answer of `GET offerings`: each placement's offering.
class Offerings {
  const Offerings(this.placements, {this.stale = false});

  final Map<String, Placement> placements;

  /// The server could not be reached: this is the last answer kept.
  final bool stale;

  Placement? operator [](String placement) => placements[placement];

  static Offerings of(Map<String, Object?> body, {bool stale = false}) {
    final p = body['placements'];
    final out = <String, Placement>{};
    if (p is Map) {
      p.forEach((k, v) => out[k as String] = Placement.of(k, v));
    }
    return Offerings(out, stale: stale);
  }

  Map<String, Object?> toJson() => {
    'placements': placements.map((k, v) => MapEntry(k, v.toJson())),
  };
}
