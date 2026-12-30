// The backend's routes, answered in memory, so a test needs no network: the installs, the
// offerings, the purchases a user redeems, the signed entitlements, the paywalls, the web checkout
// and the claims. It signs the entitlements with a real ML-DSA-65 key, in the text format the phone
// verifies (`entitlementText`), so the phone's own checks run.
//
//     final server = FakeBackendServer()..setPlacement('settings', packages: [FakeBackendServer.package('month', 'plus_month', apple: 'app.plus.month', plan: 'plus')]);
//     final backend = await server.backend(MemoryStorage());   // signed in as `server.userId`

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pqcrypto/pqcrypto.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

/// Storage whose contents a test can read: the keys and the strings.
class FakeStorage implements AppStorage {
  /// What is kept.
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

/// One request the server saw.
class FakeCall {
  FakeCall(this.method, this.path, this.body, this.query);
  final String method;

  /// The path after `/v1/apps/{handle}/{app}/`.
  final String path;
  final Map<String, Object?> body;
  final Map<String, String> query;

  @override
  String toString() => '$method $path';
}

class FakeBackendServer {
  FakeBackendServer({
    this.handle = 'shop',
    this.app = 'plus',
    DateTime Function()? clock,
    this.userId = 'user-1',
  }) : now = clock ?? (() => DateTime.utc(2026, 12, 19, 10));

  final String handle;
  final String app;

  /// Who the signed-in user is: the `id` of the session and the `user` the entitlements name.
  final String userId;

  /// The server's clock: what `signed_at` says.
  DateTime Function() now;

  /// False: every call fails as a dropped connection does.
  bool online = true;

  /// When set, every call is answered with this status and no body (a gateway that is down).
  int? down;

  /// A call that never answers, for a timeout (`purchases` only): the future the handler waits on.
  Completer<void>? hang;

  /// A signature that does not verify.
  bool tamper = false;

  final List<FakeCall> calls = [];

  List<FakeCall> to(String method, String path) =>
      calls.where((c) => c.method == method && c.path == path).toList();

  // ---- What is offered

  final Map<String, Map<String, Object?>> placements = {};
  final Map<String, Map<String, Object?>> paywalls = {};

  /// One package of an offering, as `GET offerings` writes it.
  static Map<String, Object?> package(
    String id,
    String purchase, {
    String google = '',
    String apple = '',
    String plan = '',
    bool subscription = true,
    int days = 0,
    int uses = 0,
    bool consumable = false,
    String googleOffer = '',
    String appleOffer = '',
  }) => {
    'id': id,
    'purchase': purchase,
    if (google.isNotEmpty) 'google': google,
    if (apple.isNotEmpty) 'apple': apple,
    if (plan.isNotEmpty) 'plan': plan,
    if (subscription) 'subscription': true,
    if (days > 0) 'days': days,
    if (uses > 0) 'uses': uses,
    if (consumable) 'consumable': true,
    if (googleOffer.isNotEmpty) 'google_offer': googleOffer,
    if (appleOffer.isNotEmpty) 'apple_offer': appleOffer,
  };

  /// What a user is shown who closes the paywall of a placement: [setPlacement]'s `onClose`.
  static Map<String, Object?> secondOffer({
    required String offering,
    String paywall = '',
    required List<Map<String, Object?>> packages,
    String selected = '',
    Map<String, Object?> values = const {},
  }) => {
    'offering': offering,
    if (paywall.isNotEmpty) 'paywall': 'second',
    if (paywall.isNotEmpty) 'paywall_hash': paywall,
    'packages': packages,
    if (selected.isNotEmpty) 'selected': selected,
    'values': values,
  };

  void setPlacement(
    String name, {
    String offering = 'default',
    String paywall = '',
    List<Map<String, Object?>> packages = const [],
    String selected = '',
    Map<String, Object?> values = const {},
    Map<String, Object?>? onClose,
    ({int times, int days})? limit,
  }) {
    placements[name] = {
      'offering': offering,
      'because': 'default',
      if (paywall.isNotEmpty) 'paywall': 'main',
      if (paywall.isNotEmpty) 'paywall_hash': paywall,
      'packages': packages,
      if (selected.isNotEmpty) 'selected': selected,
      'values': values,
      'on_close': ?onClose,
      if (limit != null) 'limit': {'times': limit.times, 'days': limit.days},
    };
  }

  // ---- What the user has

  /// The plans as `GET me/entitlements` writes them, by name.
  final Map<String, Map<String, Object?>> plans = {};

  void setPlan(
    String name, {
    bool active = true,
    DateTime? until,
    String state = 'active',
    bool renews = true,
    String store = 'test',
    String fixUrl = '',
    Map<String, Object?>? priceChange,
    String trial = '',
  }) {
    plans[name] = {
      'active': active,
      'until': until == null ? '' : until.toUtc().toIso8601String(),
      'state': state,
      'renews': renews,
      'store': store,
      'fix_url': fixUrl,
      'price_change': ?priceChange,
      // `platform`, `store` or empty; only a format 2 answer carries it.
      'trial': trial,
    };
  }

  void clearPlan(String name) => plans.remove(name);

  // ---- Purchases

  /// Answers of `POST me/purchases` in order; when it runs out the purchase is granted.
  final List<http.Response Function(Map<String, Object?> body)> purchaseScript = [];

  /// The bodies `POST me/purchases` was sent.
  List<Map<String, Object?>> get purchaseBodies => [
    for (final c in to('POST', 'me/purchases')) c.body,
  ];

  /// The bodies `POST purchases` was sent: a pack, or what is bought once and kept. It asks for no
  /// sign-in.
  List<Map<String, Object?>> get packBodies => [for (final c in to('POST', 'purchases')) c.body];

  /// The user's coins and credits, as `GET me/currencies` writes them.
  List<Map<String, Object?>> currencies = [];

  /// What a granted purchase's 200 carries besides `purchase`, `held`, `plan` and `until`:
  /// `{'temporary': true}` for access given while the store could not be asked.
  Map<String, Object?> grantExtras = {};

  /// How long a granted pass or subscription runs from [now].
  Duration grantFor = const Duration(days: 30);

  /// The store's refusal as the backend writes it: `{code, kind, message, retryable}`. [attemptId]
  /// is the number the server kept a refused purchase under (`attempt_id`), when it says one.
  static http.Response failure(
    int status,
    String code, [
    String message = 'no',
    String? attemptId,
  ]) => http.Response(
    jsonEncode({
      'code': code,
      'kind': 'error',
      'message': message,
      'retryable': status >= 500,
      'attempt_id': ?attemptId,
    }),
    status,
    headers: {'content-type': 'application/json'},
  );

  static http.Response ok(Object? body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  // ---- Web checkout and claims

  String checkoutUrl = 'https://shop.example/checkout/abc';
  int checkoutStatus = 201;
  int claimStatus = 200;

  /// The claim is for a plan: `claims` refuses it and `claims/sign-in` signs in as the order's
  /// address.
  bool claimIsPass = false;

  /// Whether `GET me` says the user is a tester the app's manifest names (the test store is open to
  /// them).
  bool tester = false;

  /// What a claim gives: the plan that then shows in the entitlements.
  void Function()? onClaim;

  // ---- Keys

  static final Uint8List _seed = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
  static final (Uint8List, Uint8List) _pair = MlDsa.generateKeyPairSeeded(
    DilithiumParams.mlDsa65,
    _seed,
  );

  /// The id of the key that signs.
  static const String keyId = 'test-key-1';

  /// The public key as the build carries it.
  static List<EntitlementKey> get entitlementKeys => [
    EntitlementKey(keyId, base64Url.encode(_pair.$1).replaceAll('=', '')),
  ];

  // ---- A backend on this server

  /// A client that answers as the backend does.
  MockClient get client => MockClient(_handle);

  /// An [AppBackend] on this server. Signed in as [userId] unless [signedIn] is false.
  Future<AppBackend> backend(
    AppStorage storage, {
    bool signedIn = true,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    String platform = 'android',
  }) async {
    if (signedIn) {
      await storage.write(
        'yg.session',
        jsonEncode(
          AppSession(
            accessToken: 'access-1',
            refreshToken: 'refresh-1',
            expiresAt: DateTime.utc(2099),
            user: {'id': userId, 'email': 'ada@example.com'},
          ).toJson(),
        ),
      );
    }
    return AppBackend(
      handle: handle,
      app: app,
      storage: storage,
      client: client,
      clock: clock ?? now,
      sleep: sleep ?? (_) async {},
      platform: platform,
      entitlementKeys: entitlementKeys,
    );
  }

  /// The signed answer of `GET me/entitlements` for [nonce], as the server writes it now: with
  /// `format` 2 (a `trial` on each plan, signed) when the phone asked for it, else the first
  /// format.
  Map<String, Object?> signedEntitlements(String nonce, {String? format}) {
    final signedAt = now().toUtc();
    final two = format == '2';
    final body = <String, Object?>{
      if (two) 'format': 2,
      'entitlements': {
        for (final e in plans.entries)
          e.key: {
            for (final f in e.value.entries)
              if (two || f.key != 'trial') f.key: f.value,
          },
      },
      'user': userId,
      'nonce': nonce,
      'signed_at': signedAt.toIso8601String(),
      'refresh_by': signedAt.add(const Duration(days: 1)).toIso8601String(),
      'key_id': keyId,
    };
    final text = entitlementText(body, handle: handle, app: app)!;
    final sig = MlDsa.sign(
      _pair.$2,
      Uint8List.fromList(utf8.encode(tamper ? '$text\nx' : text)),
      DilithiumParams.mlDsa65,
    );
    body['signature'] = base64Url.encode(sig).replaceAll('=', '');
    return body;
  }

  Future<http.Response> _handle(http.Request req) async {
    if (!online) throw http.ClientException('connection lost', req.url);
    final prefix = '/v1/apps/$handle/$app/';
    final path = req.url.path.startsWith(prefix)
        ? req.url.path.substring(prefix.length)
        : req.url.path;
    Map<String, Object?> body = {};
    if (req.body.isNotEmpty) {
      final v = jsonDecode(req.body);
      if (v is Map) body = v.cast<String, Object?>();
    }
    final call = FakeCall(req.method, path, body, req.url.queryParameters);
    calls.add(call);
    final d = down;
    if (d != null && path != 'installs') return http.Response('', d);
    switch ('${req.method} $path') {
      case 'POST installs':
        return ok({
          'token': 'install-1',
          'install_id': 'i1',
          'expires_at': now().add(const Duration(days: 30)).toUtc().toIso8601String(),
        }, 201);
      case 'GET offerings':
        return ok({'placements': placements});
      case 'GET me/entitlements':
        return ok(
          signedEntitlements(
            req.url.queryParameters['nonce'] ?? '',
            format: req.url.queryParameters['format'],
          ),
        );
      case 'POST me/purchases':
        final h = hang;
        if (h != null) await h.future;
        if (purchaseScript.isNotEmpty) return purchaseScript.removeAt(0)(body);
        return _grant(body);
      case 'POST purchases':
        final sold = _package(body['purchase'] as String? ?? '');
        if (sold == null) return failure(404, 'app_purchase_unknown');
        if (sold['subscription'] == true || sold['days'] != null) {
          return failure(409, 'app_purchase_is_pass');
        }
        return ok({'purchase': body['purchase'], 'held': true});
      case 'POST checkouts':
        return checkoutStatus == 201
            ? ok({
                'id': 'c1',
                'url': checkoutUrl,
                'expires_at': now().add(const Duration(hours: 1)).toUtc().toIso8601String(),
              }, 201)
            : failure(checkoutStatus, 'app_checkout_purchase_refused');
      case 'POST claims/sign-in':
        if (claimStatus != 200) return failure(claimStatus, 'app_claim_used');
        onClaim?.call();
        return ok({
          'access_token': 'access-claim',
          'refresh_token': 'refresh-claim',
          'expires_in': 3600,
          'new_user': false,
          'token_type': 'Bearer',
          'user': {'id': userId, 'email': 'buyer@example.com'},
          'claimed': {
            'purchase': 'plus',
            'plan': 'plus',
            'until': now().add(const Duration(days: 365)).toUtc().toIso8601String(),
          },
        });
      case 'POST claims':
        if (claimIsPass) return failure(422, 'app_claim_needs_sign_in');
        if (claimStatus == 200) {
          onClaim?.call();
          return ok({'claimed': true});
        }
        return failure(claimStatus, 'app_claim_invalid');
      case 'POST auth/email/start':
        return ok({}, 202);
      case 'POST auth/email/verify':
        return body['code'] == '123456'
            ? ok({
                'access_token': 'access-1',
                'refresh_token': 'refresh-1',
                'expires_in': 3600,
                'user': {'id': userId, 'email': body['email']},
              })
            : failure(401, 'app_code_invalid');
      case 'POST auth/anonymous':
        return ok({
          'access_token': 'access-anon',
          'refresh_token': 'refresh-anon',
          'expires_in': 3600,
          'user': {'id': userId, 'email': '', 'anonymous': true},
        });
      case 'POST paywall-views':
      case 'PUT me/attributes':
        return ok({});
      case 'GET me':
        return ok({'id': userId, 'email': 'ada@example.com', if (tester) 'tester': true});
      case 'GET me/currencies':
        return ok({'currencies': currencies});
    }
    if (req.method == 'GET' && path.startsWith('paywalls/')) {
      final doc = paywalls[path.substring('paywalls/'.length)];
      return doc == null ? failure(404, 'app_paywall_unknown') : ok(doc);
    }
    return failure(404, 'not_found', path);
  }

  /// The package that sells [purchase], in a placement or in its second offer.
  Map<String, Object?>? _package(String purchase) {
    for (final p in placements.values) {
      for (final place in [p, ?(p['on_close'] as Map<String, Object?>?)]) {
        for (final pkg in (place['packages'] as List).cast<Map<String, Object?>>()) {
          if (pkg['purchase'] == purchase) return pkg;
        }
      }
    }
    return null;
  }

  http.Response _grant(Map<String, Object?> body) {
    final purchase = body['purchase'] as String? ?? '';
    final sold = _package(purchase);
    // As the server does: only what gives a plan is redeemed for a user.
    if (sold != null && sold['subscription'] != true && sold['days'] == null) {
      return failure(404, 'app_pass_unknown');
    }
    final plan = sold?['plan'] as String? ?? '';
    final until = now().toUtc().add(grantFor);
    if (plan.isNotEmpty) {
      setPlan(
        plan,
        until: until,
        store: body['platform'] == 'ios'
            ? 'apple'
            : body['platform'] == 'android'
            ? 'google'
            : 'test',
      );
    }
    return ok({
      'purchase': purchase,
      'held': true,
      'plan': plan,
      'until': until.toIso8601String(),
      ...grantExtras,
    });
  }
}
