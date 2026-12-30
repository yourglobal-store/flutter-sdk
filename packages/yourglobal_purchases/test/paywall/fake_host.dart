// A host for the paywall view's own tests: every member of PaywallHost as a field a test sets, and
// a log of what the view called.
import 'package:flutter/foundation.dart';
import 'package:yourglobal_purchases/src/model.dart';

class FakePaywallHost extends ChangeNotifier implements PaywallHost {
  FakePaywallHost({List<PaywallPackage>? packages, String? selected})
    : packages = packages ?? standardPackages() {
    selectedId = selected ?? (this.packages.isEmpty ? null : this.packages.first.id);
  }

  @override
  String appName = 'Acme';
  @override
  String planName = 'Plus';
  @override
  String planLabel(String plan) => plan.toLowerCase() == planName.toLowerCase() ? planName : plan;

  /// When each running plan ends.
  Map<String, DateTime> ends = {};
  @override
  DateTime? planEnds(String plan) => ends[plan];
  @override
  StoreKind storeKind = StoreKind.play;
  @override
  RestoreOutcome? lastRestore;
  @override
  Map<String, Object?> values = {};
  @override
  Map<String, Object?> facts = {};
  @override
  List<PaywallPackage> packages;
  @override
  bool productsLoaded = true;
  @override
  String? selectedId;
  @override
  PurchaseStatus status = const PurchaseIdle();
  @override
  bool signedIn = false;
  @override
  bool webCheckoutAllowed = false;

  DateTime clock = DateTime.utc(2026, 12, 19, 12);

  /// What the view called, in order: `buy`, `restore`, `close`, `signIn`, `retry`, `webCheckout`,
  /// `select:<id>`, `open:<url>`.
  final List<String> calls = [];

  @override
  DateTime now() => clock;

  /// Changes something and tells the view.
  void update(void Function() change) {
    change();
    notifyListeners();
  }

  @override
  void select(String packageId) {
    calls.add('select:$packageId');
    selectedId = packageId;
    notifyListeners();
  }

  @override
  Future<void> buy() async => calls.add('buy');

  @override
  Future<void> restore() async => calls.add('restore');

  @override
  void close() => calls.add('close');

  @override
  Future<void> signIn() async => calls.add('signIn');

  @override
  Future<void> openLink(Uri url) async => calls.add('open:$url');

  @override
  Future<void> webCheckout() async => calls.add('webCheckout');

  @override
  Future<void> retry() async => calls.add('retry');
}

/// Realistic store text for euros: monthly, yearly (with a free week when [trial]) and once for
/// all.
const month = StoreProduct(
  id: 'plus_month',
  title: 'Plus monthly',
  price: '€4.99',
  rawPrice: 4.99,
  currencyCode: 'EUR',
  period: 'P1M',
);

StoreProduct yearProduct({bool trial = false}) => StoreProduct(
  id: 'plus_year',
  title: 'Plus yearly',
  price: '€39.99',
  rawPrice: 39.99,
  currencyCode: 'EUR',
  period: 'P1Y',
  intro: trial ? const IntroOffer(kind: IntroKind.free, price: '', period: 'P1W') : null,
);

const everProduct = StoreProduct(
  id: 'plus_ever',
  title: 'Plus for ever',
  price: '€99.99',
  rawPrice: 99.99,
  currencyCode: 'EUR',
);

List<PaywallPackage> standardPackages({bool trial = false}) => [
  const PaywallPackage(id: 'month', purchase: 'plus_month', plan: 'plus', product: month),
  PaywallPackage(
    id: 'year',
    purchase: 'plus_year',
    plan: 'plus',
    product: yearProduct(trial: trial),
  ),
  const PaywallPackage(id: 'ever', purchase: 'plus_ever', plan: 'plus', product: everProduct),
];
