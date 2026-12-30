part of 'purchase_session.dart';

/// One opening of a paywall: what it draws from ([PaywallHost]), the id its views and its purchase
/// carry, and how it ended. `presentPaywall` and `PaywallSlot` make one each time a paywall is
/// drawn, so a paywall in a page and one over it keep their own package, values and view.
@internal
class OpenPaywall implements PaywallHost {
  OpenPaywall(
    this.session,
    this.placementName, {
    this.secondOffer = false,
    Map<String, Object?> values = const {},
    this.subject,
  }) : _given = values,
       viewId = session.backend.newViewId(),
       _heldAtStart = {...session.view.value.activePlans} {
    _last = _now;
  }

  final PurchaseSession session;
  final String placementName;

  /// Whether it draws the placement's second offer.
  final bool secondOffer;

  /// The job of the app a purchase is for, when it is bought for one result.
  final String? subject;

  /// The values the app gave when it opened the paywall. They stay on the phone.
  final Map<String, Object?> _given;

  /// The id of this opening, told with each thing that happens to it.
  final String viewId;

  final Set<String> _heldAtStart;
  final ValueNotifier<String?> _selected = ValueNotifier<String?>(null);
  late final Listenable _changes = Listenable.merge([session, session._view, _selected]);

  Placement? _last;
  bool _drawnFromDocument = false;
  bool _open = false;
  bool _begun = false;
  bool _restored = false;
  String? _boughtPurchase;

  Placement? get _now {
    final p = session._offerings?[placementName];
    return secondOffer ? p?.onClose : p;
  }

  /// What is offered. A placement can turn empty while it is open, for somebody who signs in on it;
  /// what was drawn then stays.
  Placement? get placement {
    final p = _now;
    if (p != null && !p.isEmpty && p.packages.isNotEmpty) _last = p;
    return _last;
  }

  /// Whether the store's sheet was asked for from this opening.
  bool get purchaseBegun => _begun;

  /// Whether the user got a plan of this paywall while it was open: bought, restored, or found by
  /// signing in.
  bool get gained =>
      _boughtPurchase != null ||
      packages.any(
        (k) =>
            k.plan.isNotEmpty &&
            !_heldAtStart.contains(k.plan) &&
            session.view.value.isActive(k.plan),
      );

  /// How it ended, asked when it is closed.
  PaywallOutcome get outcome {
    final bought = _boughtPurchase;
    if (bought != null) {
      return PaywallBought(
        packages.where((k) => k.purchase == bought).firstOrNull ??
            PaywallPackage(id: '', purchase: bought),
      );
    }
    if (gained) return const PaywallRestored();
    final status = session.status;
    if (_begun && (status.isOpen || status is PurchaseRefused)) return const PaywallWaiting();
    return const PaywallClosed();
  }

  /// It is drawn now. [drawn] is false for the paywall built into the app.
  void opened({required bool drawn}) {
    if (_open) return;
    _open = true;
    _drawnFromDocument = drawn;
    session._openPaywalls[viewId] = this;
    _tell('shown');
    session._emit(PaywallEventType.shown, from: this);
  }

  void _begin() {
    if (_begun) return;
    _begun = true;
    _tell('purchase_started');
  }

  /// It is not drawn any more. [byUser] is false when it only went out of sight with its page: that
  /// is not a no.
  void closed({bool byUser = true}) {
    if (!_open) return;
    _open = false;
    if (byUser && outcome is PaywallClosed) session._saidNo();
    _tell('closed');
    session._emit(PaywallEventType.closed, from: this);
    session._openPaywalls.remove(viewId);
  }

  void dispose() => _selected.dispose();

  // A view, not a fetch, counts as shown. The paywall built into the app is a view too, with no
  // paywall and no hash. A lost view is not worth a failed screen.
  void _tell(String event) => session.backend
      .recordPaywallView(
        viewId: viewId,
        event: event,
        placement: placementName,
        offering: placement?.offering,
        paywall: _drawnFromDocument ? (placement?.paywall ?? '') : '',
        hash: _drawnFromDocument ? (placement?.paywallHash ?? '') : '',
      )
      .ignore();

  // ---- What the view reads

  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _changes.removeListener(listener);

  @override
  List<PaywallPackage> get packages => session._packagesOf(placement, subject: subject);

  @override
  Map<String, Object?> get values => {...?placement?.values, ..._given};

  @override
  String? get selectedId => PurchaseSession._selectedOf(placement, _selected.value);

  @override
  void select(String packageId) {
    if (selectedId == packageId) return;
    _selected.value = packageId;
    session._emit(
      PaywallEventType.packageSelected,
      from: this,
      package: packages.where((k) => k.id == packageId).firstOrNull,
    );
  }

  @override
  Future<void> buy() async {
    final id = selectedId;
    final package = packages.where((k) => k.id == id).firstOrNull;
    if (package != null) await session._buy(package, from: this);
  }

  @override
  Future<void> webCheckout() =>
      session._webCheckout(packages.where((k) => k.id == selectedId).firstOrNull);

  /// What a restore on THIS paywall found: an older one says nothing about it.
  @override
  RestoreOutcome? get lastRestore => _restored ? session._lastRestore : null;

  @override
  Future<void> restore() {
    _restored = true;
    return session.restore();
  }

  // ---- The rest is the session's

  @override
  String get appName => session.appName;
  @override
  String get planName => session.planName;
  @override
  String planLabel(String plan) => session.planLabel(plan);
  @override
  DateTime? planEnds(String plan) => session.planEnds(plan);
  @override
  StoreKind get storeKind => session.storeKind;
  @override
  Map<String, Object?> get facts => session.facts;
  @override
  bool get productsLoaded => session.productsLoaded;
  @override
  PurchaseStatus get status => session.status;
  @override
  bool get signedIn => session.signedIn;
  @override
  bool get webCheckoutAllowed => session.webCheckoutAllowed;
  @override
  DateTime now() => session.now();
  @override
  void close() => session.close();
  @override
  Future<void> signIn() => session.signIn();
  @override
  Future<void> openLink(Uri url) => session.openLink(url);
  @override
  Future<void> retry() => session.retry();
}
