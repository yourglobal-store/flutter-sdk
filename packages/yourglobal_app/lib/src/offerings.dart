// What the app puts in front of this user to buy: the answer of GET …/offerings. The prices are
// never here: the phone's store names them, in the user's own currency.

/// One thing to buy, with its product in each store.
class OfferingPackage {
  const OfferingPackage({
    required this.id,
    required this.purchase,
    this.google = '',
    this.apple = '',
    this.googleOffer = '',
    this.plan = '',
    this.subscription = false,
    this.days = 0,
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

  /// The plan (the entitlement) it gives.
  final String plan;

  /// A subscription renews by itself; otherwise [days] is how long one purchase lasts.
  final bool subscription;
  final int days;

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
      plan: m['plan'] as String? ?? '',
      subscription: m['subscription'] == true,
      days: (m['days'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'purchase': purchase,
    if (google.isNotEmpty) 'google': google,
    if (apple.isNotEmpty) 'apple': apple,
    if (googleOffer.isNotEmpty) 'google_offer': googleOffer,
    if (plan.isNotEmpty) 'plan': plan,
    if (subscription) 'subscription': true,
    if (days > 0) 'days': days,
  };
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

  bool get isEmpty => offering == null;

  static Placement of(String name, Object? v) {
    final m = v is Map ? v : const {};
    final exp = m['experiment'];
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
