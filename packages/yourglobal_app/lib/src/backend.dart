import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:http/http.dart' as http;

import 'app.dart' show YourGlobalAppError, maxBatch;
import 'entitlements.dart';
import 'offerings.dart';
import 'platform_name.dart';
import 'storage.dart';

// The install is kept under the keys YourGlobalApp keeps it under, so an app that uses both is one
// install.
const String _kToken = 'yg.install_token';
const String _kTokenExpires = 'yg.install_expires';
const String _kSession = 'yg.session';
// What billing keeps: the last signed entitlements, the latest server time seen, the last offerings
// and the paywalls fetched.
const String _kEntitlements = 'yg.entitlements';
const String _kServerTime = 'yg.server_time';
const String _kOfferings = 'yg.offerings';
const String _kPaywallPrefix = 'yg.paywall.';

/// The version of the paywall schema [AppBackend.offerings] asks for when the caller names none.
const int paywallSchema = 1;

/// Who a call is made as: nobody, this install (a token the backend gave the app on first use), or
/// the user signed in.
enum Credential { none, install, user }

/// A pack an app sells (`Purchase.uses`), as this install holds it.
class AppPack {
  const AppPack(this.purchase, {required this.uses, required this.held});

  /// The purchase's name in the manifest.
  final String purchase;

  /// How many uses one pack gives.
  final int uses;

  /// How many of it this install bought and was not refunded.
  final int held;
}

/// One thing that happened in the app, by a name its manifest lists. [props] are at most 2 KB as
/// JSON.
class AppEvent {
  AppEvent(this.name, {this.props = const {}, DateTime? at}) : at = (at ?? DateTime.now()).toUtc();

  final String name;
  final DateTime at;
  final Map<String, Object?> props;

  Map<String, Object?> toJson() => {
    'name': name,
    'at': at.toIso8601String(),
    if (props.isNotEmpty) 'props': props,
  };
}

/// Whose keys a state collection of the app's manifest holds: the user's, or the install's.
enum StateOwner { user, install }

/// A signed-in user's tokens, kept between runs.
class AppSession {
  const AppSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.newUser = false,
    this.user = const {},
    this.anonymous = false,
  });

  final String accessToken;
  final String refreshToken;

  /// When the access token ends; the session renews itself before then.
  final DateTime expiresAt;

  /// Whether this sign-in made the user.
  final bool newUser;

  /// The user as the backend says: `id`, `email`, `google`, `created_at`.
  final Map<String, Object?> user;

  /// Whether this is an anonymous user (`signInAnonymously`): the next sign-in of another kind
  /// takes what they hold.
  final bool anonymous;

  String? get id => user['id'] as String?;
  String? get email => user['email'] as String?;

  Map<String, Object?> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'new_user': newUser,
    'user': user,
    if (anonymous) 'anonymous': true,
  };

  static AppSession? fromJson(Object? v) {
    if (v is! Map) return null;
    final access = v['access_token'], refresh = v['refresh_token'], ends = v['expires_at'];
    if (access is! String || refresh is! String || ends is! String) return null;
    final expiresAt = DateTime.tryParse(ends);
    if (expiresAt == null) return null;
    final user = v['user'];
    return AppSession(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expiresAt,
      newUser: v['new_user'] == true,
      user: user is Map ? user.cast<String, Object?>() : const {},
      anonymous: v['anonymous'] == true,
    );
  }
}

/// A job the backend runs for an app route.
class AppJob {
  const AppJob(this.raw);

  final Map<String, Object?> raw;

  String get id => raw['id'] as String? ?? '';

  /// `queued`, `running`, `succeeded`, `failed` or `cancelled`.
  String get status => raw['status'] as String? ?? '';
  bool get done => const {'succeeded', 'failed', 'cancelled'}.contains(status);
  bool get succeeded => status == 'succeeded';
  String? get error => raw['error'] as String?;

  /// What the job made: `{name, kind, mime, size, url, …}` each.
  List<Map<String, Object?>> get outputs => ((raw['outputs'] as List?) ?? const [])
      .whereType<Map>()
      .map((o) => o.cast<String, Object?>())
      .toList();
}

/// One key of a state collection and what it holds.
class StateItem {
  const StateItem(this.key, this.value, this.updatedAt);

  final String key;
  final Object? value;
  final DateTime? updatedAt;

  static StateItem of(Object? v) {
    final m = v is Map ? v : const {};
    return StateItem(
      m['key'] as String? ?? '',
      m['value'],
      DateTime.tryParse(m['updated_at'] as String? ?? ''),
    );
  }
}

/// A page of keys. [next] is the cursor for the page after it, or null at the end.
class StatePage {
  const StatePage(this.items, this.next);

  final List<StateItem> items;
  final String? next;
}

/// One of the manifest's `state:` collections, as the user or the install reaches it.
class StateCollection {
  StateCollection._(this._backend, this.name, this.owner);

  final AppBackend _backend;
  final String name;
  final StateOwner owner;

  String get _base =>
      '${owner == StateOwner.user ? 'me/state' : 'state'}/${Uri.encodeComponent(name)}';
  Credential get _credential => owner == StateOwner.user ? Credential.user : Credential.install;

  Future<StatePage> list({String? prefix, String? after, int? limit}) async {
    final out = await _backend.call(
      'GET',
      _base,
      credential: _credential,
      query: {'prefix': ?prefix, 'after': ?after, if (limit != null) 'limit': '$limit'},
    );
    final items = ((out['items'] as List?) ?? const []).map(StateItem.of).toList();
    final next = out['next'];
    return StatePage(items, next is String && next.isNotEmpty ? next : null);
  }

  /// The key's item, or null when nothing is kept under it.
  Future<StateItem?> get(String key) async {
    try {
      return StateItem.of(
        await _backend.call('GET', '$_base/${Uri.encodeComponent(key)}', credential: _credential),
      );
    } on YourGlobalAppError catch (e) {
      if (e.status == 404 && e.code == 'app_state_not_found') return null;
      rethrow;
    }
  }

  Future<StateItem> put(String key, Object? value) async => StateItem.of(
    await _backend.call(
      'PUT',
      '$_base/${Uri.encodeComponent(key)}',
      credential: _credential,
      body: {'value': value},
    ),
  );

  Future<void> delete(String key) async {
    await _backend.call('DELETE', '$_base/${Uri.encodeComponent(key)}', credential: _credential);
  }
}

/// The backend of one app, as its manifest (`backend.yaml`) defines it: the install, the user's
/// sign-in, the state it keeps, the routes that run as jobs, its purchases and offers.
///
/// This is the generic half. `yg app client --lang dart` writes the typed half from the app's
/// manifest: its state collections, routes, purchases and values by name, on top of this.
///
/// Every call carries the credential it needs: the install token is made on first use and renewed
/// before it ends; the user's access token is renewed with their refresh token before it ends and
/// once more when the backend refuses it. A refusal is a [YourGlobalAppError].
class AppBackend {
  AppBackend({
    required this.handle,
    required this.app,
    required AppStorage storage,
    Uri? baseUri,
    http.Client? client,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    String? platform,
    this.entitlementKeys = const [],
    this.timeout = const Duration(seconds: 30),
  }) : _storage = storage,
       platform = platform ?? currentPlatformName(),
       _base = baseUri ?? Uri.parse('https://api.yourglobal.store'),
       _http = client ?? http.Client(),
       _now = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed;

  /// The store's handle, the first part of its app addresses.
  final String handle;

  /// The app's SKU in the store's catalogue.
  final String app;

  /// What every request says it runs on, as `X-App-Platform`: ios, android, web, macos, windows or
  /// linux, read from the platform the build runs on unless given. The dashboard splits its figures
  /// (installs, events, jobs, which API version builds use, the devices used) by it; null sends
  /// nothing.
  final String? platform;

  /// The app's public keys for signed entitlements, as `yg app client` writes them into the
  /// generated client: the one in use and a spare. Empty means no answer can be verified, and no
  /// plan reads as active from [entitlements].
  final List<EntitlementKey> entitlementKeys;

  /// How long one request may take before it fails with a [TimeoutException]. A phone that has a
  /// network with nothing behind it would otherwise wait for as long as the system lets it.
  final Duration timeout;

  /// The headers every request carries.
  Map<String, String> _headers() => {'accept': 'application/json', 'x-app-platform': ?platform};

  final AppStorage _storage;
  final Uri _base;
  final http.Client _http;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;

  String? _token;
  DateTime? _tokenExpires;
  AppSession? _session;
  Future<void>? _loading;
  Future<void>? _installing;
  Future<AppSession?>? _renewing;

  /// The user signed in, once [load] or a sign-in has run.
  AppSession? get session => _session;

  /// This install's id, as its token names it; null before the first call made one. What an install
  /// bought is kept under it, and an install whose token ran out unused for half a year is given a
  /// new one.
  String? get installId {
    final parts = (_token ?? '').split('.');
    if (parts.length != 3) return null;
    try {
      final said = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      return said is Map && said['iid'] is String ? said['iid'] as String : null;
    } on FormatException {
      return null;
    }
  }

  /// Deletes what the backend keeps of this install, `DELETE installs`, for a user with no account:
  /// events, experiment arms, refused purchases and the anonymous user. What was bought stays in
  /// the store's books and names nobody. The next call that needs an install makes a new one.
  /// Delete a signed-in user first ([deleteAccount]).
  Future<void> deleteInstall() async {
    await load();
    if (_token != null) await call('DELETE', 'installs');
    _token = null;
    _tokenExpires = null;
    await _storage.write(_kToken, null);
    await _storage.write(_kTokenExpires, null);
    await _keep(null);
  }

  /// Reads what earlier runs kept: the install and the session. Calls do it when they need to. Two
  /// calls at once wait for one read, so they share one install. When the storage cannot be read, as
  /// on an iPhone that is still locked, this throws, and the next call reads again.
  Future<void> load() => _loading ??= _load().onError<Object>((e, s) {
    _loading = null;
    return Future<void>.error(e, s);
  });

  Future<void> _load() async {
    _token = await _storage.read(_kToken);
    _tokenExpires = DateTime.tryParse(await _storage.read(_kTokenExpires) ?? '');
    final raw = await _storage.read(_kSession);
    if (raw != null) {
      try {
        _session = AppSession.fromJson(jsonDecode(raw));
      } on FormatException {
        _session = null;
      }
    }
  }

  /// Closes the connections to the backend, for a program that ends or an object that is done with.
  void close() => _http.close();

  /// A state collection of the manifest, for the user or the install.
  StateCollection state(String name, StateOwner owner) => StateCollection._(this, name, owner);

  /// What the app reads on start: the contract, the values (with this install's experiment arms
  /// laid over them), the public tables, and whatever its app type adds.
  Future<Map<String, Object?>> config({String? country}) =>
      call('GET', 'config', query: {'country': ?country});

  // ---- Sign-in

  /// Mails a code to [email]. [verifyEmailCode] with it signs the user in.
  Future<void> startEmailSignIn(String email, {String? locale}) async {
    await call('POST', 'auth/email/start', body: {'email': email, 'locale': ?locale});
  }

  Future<AppSession> verifyEmailCode(String email, String code) async =>
      _signIn('auth/email/verify', {'email': email, 'code': code});

  /// Signs in with a Google ID token for one of the app's OAuth client ids.
  ///
  /// Google does not know who has every address today. For one outside gmail.com the first sign-in can
  /// be refused with `email_code_needed`. Mail a code to the address with [startEmailSignIn], and call
  /// this again with the same token and the [code]. From then on the token alone is enough.
  Future<AppSession> signInWithGoogle(String idToken, {String? code}) async =>
      _signIn('auth/google', {'id_token': idToken, 'code': ?code});

  /// Signs in with an Apple identity token. [nonce] is the raw value whose SHA-256 (in hex) the
  /// sign-in asked Apple to put in the token; the backend accepts no other.
  Future<AppSession> signInWithApple(String idToken, String nonce) async =>
      _signIn('auth/apple', {'id_token': idToken, 'nonce': nonce});

  /// Signs in with an ID token of an OpenID issuer the app names (`POST auth/oidc`).
  Future<AppSession> signInWithOidc(String idToken) async =>
      _signIn('auth/oidc', {'id_token': idToken});

  /// Signs in a user your own server vouches for (`POST auth/signed`): [id] is the user's id in your
  /// own system, [delivery] a value your server made up, and [signature] is `t=UNIX,v2=HEX`: the time
  /// in seconds, and the HMAC-SHA256 your server makes with the call secret. The phone never holds
  /// that secret: your server makes the signature and hands it down.
  Future<AppSession> signInWithSignedId(String id, String signature, String delivery) async =>
      _signIn('auth/signed', {'id': id, 'signature': signature, 'delivery': delivery});

  /// Signs in with the claim link of a web order that bought a plan (`POST claims/sign-in`, [token]
  /// is the link's last part): as the address the order was bought with, and the plan is given to
  /// that account. A link that was used already is a conflict (`app_claim_used`: sign in with the
  /// address it was bought with); one that unlocks an install, not an account, is
  /// `app_claim_for_install` (send it to [claim]).
  Future<AppSession> signInWithClaim(String token) async =>
      _signIn('claims/sign-in', {'token': token});

  /// Signs in with no address (`POST auth/anonymous`) when the app's auth allows it. An install has
  /// one anonymous user, so a lost token is no new user. The next sign-in of another kind takes
  /// what this user holds (the session says so in its `anonymous`).
  Future<AppSession> signInAnonymously() async {
    await load();
    final out = await call('POST', 'auth/anonymous');
    return _signedIn(out, anonymous: true);
  }

  /// One sign-in. When the user is anonymous now, their access token goes in `X-App-Anonymous`, and
  /// everything they hold moves to the account that signs in.
  Future<AppSession> _signIn(String path, Map<String, Object?> body) async {
    await load();
    Map<String, String>? headers;
    var s = _session;
    if (s != null && s.anonymous) {
      if (!s.expiresAt.isAfter(_now())) s = await refreshSession();
      if (s != null && s.anonymous) headers = {'X-App-Anonymous': s.accessToken};
    }
    return _signedIn(await call('POST', path, body: body, extraHeaders: headers));
  }

  /// Ends the sign-in here and on the backend.
  Future<void> signOut() async {
    await load();
    final s = _session;
    await _keep(null);
    if (s != null) {
      try {
        await call(
          'POST',
          'auth/logout',
          body: {'refresh_token': s.refreshToken},
          credential: Credential.none,
        );
      } on Object {
        // Ended here already; the backend ends it when the token is next seen or expires.
      }
    }
  }

  Future<AppSession> _signedIn(Map<String, Object?> out, {bool anonymous = false}) async {
    final s = _sessionOf(out, anonymous: anonymous);
    await _keep(s);
    return s;
  }

  AppSession _sessionOf(Map<String, Object?> out, {bool anonymous = false}) {
    final user = out['user'];
    return AppSession(
      accessToken: out['access_token'] as String? ?? '',
      refreshToken: out['refresh_token'] as String? ?? '',
      expiresAt: _now().add(Duration(seconds: (out['expires_in'] as num?)?.toInt() ?? 3600)),
      newUser: out['new_user'] == true,
      user: user is Map ? user.cast<String, Object?>() : const {},
      anonymous: anonymous,
    );
  }

  Future<void> _keep(AppSession? s) async {
    _session = s;
    await _storage.write(_kSession, s == null ? null : jsonEncode(s.toJson()));
    if (s == null) {
      // What was kept of a user goes with their sign-in (the latest server time stays: it is the
      // server's, not theirs).
      _kept = null;
      _keptRead = false;
      _anchor = null;
      await _storage.write(_kEntitlements, null);
      await _storage.write(_kOfferings, null);
    }
  }

  /// Renews the session with its refresh token. Null, with the session gone, when it has ended.
  Future<AppSession?> refreshSession() {
    return _renewing ??= () async {
      try {
        await load();
        final s = _session;
        if (s == null) return null;
        try {
          return await _signedIn(
            await call(
              'POST',
              'auth/refresh',
              body: {'refresh_token': s.refreshToken},
              credential: Credential.none,
            ),
            anonymous: s.anonymous,
          );
        } on YourGlobalAppError catch (e) {
          if (e.status == 401 || e.status == 403) {
            await _keep(null);
            return null;
          }
          rethrow;
        }
      } finally {
        _renewing = null;
      }
    }();
  }

  // ---- The user

  Future<Map<String, Object?>> me() => call('GET', 'me', credential: Credential.user);

  /// Keeps the user's preferences: one JSON object of at most 4 KB, replacing what was kept.
  Future<Map<String, Object?>> setPreferences(Map<String, Object?> preferences) =>
      call('PUT', 'me/preferences', credential: Credential.user, body: preferences);

  /// Everything the backend keeps about the user.
  Future<Map<String, Object?>> exportAccount() =>
      call('GET', 'me/export', credential: Credential.user);

  /// Deletes the account and what it keeps, and ends the sign-in here.
  Future<void> deleteAccount() async {
    await call('DELETE', 'me', credential: Credential.user);
    await _keep(null);
  }

  /// Registers the phone for pushes to the user signed in. [platform] is `android` or `ios`, and
  /// [pushToken] is the token that Firebase gave the app, on an iPhone too.
  Future<Map<String, Object?>> registerDevice(
    String platform,
    String pushToken, {
    String? name,
    String? locale,
  }) => call(
    'POST',
    'devices',
    credential: Credential.user,
    body: {'platform': platform, 'push_token': pushToken, 'name': ?name, 'locale': ?locale},
  );

  Future<List<Map<String, Object?>>> devices() async {
    final out = await call('GET', 'devices', credential: Credential.user);
    return ((out['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((d) => d.cast<String, Object?>())
        .toList();
  }

  Future<void> removeDevice(String id) async {
    await call('DELETE', 'devices/${Uri.encodeComponent(id)}', credential: Credential.user);
  }

  // ---- Jobs

  /// Starts the manifest's route [route] (its path without the leading slash, `make` or
  /// `posters/ID/kit`) as a job, with [fields] as its request. Answers at once; [waitForJob]
  /// answers when the job is done.
  Future<AppJob> startJob(String route, [Map<String, Object?> fields = const {}]) async =>
      AppJob(await call('POST', route, body: fields));

  Future<AppJob> job(String id) async =>
      AppJob(await call('GET', 'jobs/${Uri.encodeComponent(id)}'));

  /// Asks for the job every [every] until it is done, or [timeout] passes (a [TimeoutException]).
  Future<AppJob> waitForJob(
    String id, {
    Duration every = const Duration(seconds: 2),
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final ends = _now().add(timeout);
    while (true) {
      final j = await job(id);
      if (j.done) return j;
      if (!_now().isBefore(ends)) {
        throw TimeoutException('The job did not finish in time.', timeout);
      }
      await _sleep(every);
    }
  }

  // ---- Purchases, offers and claims

  /// Checks a purchase the store took for this install: [purchase] is the manifest's id for it,
  /// [platform] `ios` or `android`, [verification] the store's own proof (the StoreKit 2 signed
  /// transaction, or the Play purchase token). [subject] is the job a consumable is bought for, and
  /// [viewId] the paywall view it came from, as in [redeemPass].
  ///
  /// In the test store ([platform] `test`) the request also says who is signed in, because only a
  /// tester can buy there: it throws `app_not_signed_in` when nobody is. [verification] is then the
  /// app's own name for the purchase; the same name again is the same purchase.
  Future<Map<String, Object?>> verifyPurchase(
    String purchase,
    String platform,
    String verification, {
    String? subject,
    String? viewId,
  }) async {
    await load();
    return call(
      'POST',
      'purchases',
      body: {
        'purchase': purchase,
        'platform': platform,
        'verification': verification,
        'subject': ?subject,
        if (viewId != null && viewId.isNotEmpty) 'view_id': viewId,
        if (platform == 'test') 'access_token': (await _liveSession()).accessToken,
      },
    );
  }

  /// The same for a pass or a subscription the user bought: it is the user's, on every phone they
  /// sign in to. Finish the transaction in the store only after this answers.
  ///
  /// [viewId] is the UUID of the paywall view the purchase came from (from [newViewId], and sent
  /// with [recordPaywallView]); the server works out the paywall, placement, offering and
  /// experiment arm from it. Absent when the purchase did not come from a paywall. The test store
  /// has no proof: the server takes the purchase for the tester who is signed in, and
  /// [verification] is the app's own name for it, so the same pass sent twice gives its days once.
  /// Empty is left out.
  Future<Map<String, Object?>> redeemPass(
    String purchase,
    String platform,
    String verification, {
    String? viewId,
  }) => call(
    'POST',
    'me/purchases',
    credential: Credential.user,
    body: {
      'purchase': purchase,
      'platform': platform,
      if (verification.isNotEmpty) 'verification': verification,
      if (viewId != null && viewId.isNotEmpty) 'view_id': viewId,
    },
  );

  /// The packs this install holds, `GET packs`: for each pack the app sells how many uses one gives
  /// and how many are held. A pack the app store refunded is no longer held.
  Future<List<AppPack>> packs() async {
    final out = await call('GET', 'packs');
    return [
      for (final p in (out['packs'] as List?) ?? const [])
        if (p is Map && p['purchase'] is String)
          AppPack(
            p['purchase'] as String,
            uses: (p['uses'] as num?)?.toInt() ?? 0,
            held: (p['held'] as num?)?.toInt() ?? 0,
          ),
    ];
  }

  /// Sends what happened in the app, `POST events`: at most [maxBatch] at once, by the names the
  /// app's manifest lists. Answers how many were kept; a name the manifest does not list is refused
  /// alone.
  Future<int> sendEvents(List<AppEvent> events) async {
    if (events.isEmpty) return 0;
    final out = await call(
      'POST',
      'events',
      body: {
        'events': [for (final e in events) e.toJson()],
      },
    );
    return (out['accepted'] as num?)?.toInt() ?? 0;
  }

  /// The codes the install holds, one object each: `code`, `purchase`, `sku`, `credit_minor`,
  /// `expires_at`.
  Future<List<Map<String, Object?>>> offers() async {
    final out = await call('GET', 'offers');
    return ((out['offers'] as List?) ?? const [])
        .whereType<Map>()
        .map((o) => o.cast<String, Object?>())
        .toList();
  }

  /// A checkout link for the offer's [code]: `{url, expires_at}`.
  Future<Map<String, Object?>> openOffer(
    String code, {
    String? variantId,
    int? quantity,
    String? returnUrl,
  }) => call(
    'POST',
    'offers/${Uri.encodeComponent(code)}/open',
    body: {'variant_id': ?variantId, 'quantity': ?quantity, 'return_url': ?returnUrl},
  );

  /// Gives this install the purchase a web order earned: [token] is the claim link's.
  Future<Map<String, Object?>> claim(String token, {String? subject}) =>
      call('POST', 'claims', body: {'token': token, 'subject': ?subject});

  // ---- Billing: what is offered, what the user has, who they are to the app

  /// What each placement of the app shows this user (`GET offerings`). Asked once when the app
  /// starts, for every placement unless [placements] names some; the answer is small and personal,
  /// and is asked again with its tag, so an unchanged one is not sent twice. With no network the
  /// last answer kept is returned, marked [Offerings.stale]. The prices are never here: the store
  /// on the phone names them.
  ///
  /// [schema] is the newest version of the paywall document the caller can draw; the answer then
  /// names the newest live paywall of that version or older. [appVersion] is what a rule on the
  /// app's version is judged by (`2.4.0`).
  Future<Offerings> offerings({
    List<String> placements = const [],
    String? country,
    String? locale,
    String? appVersion,
    int schema = paywallSchema,
  }) async {
    await load();
    final query = <String, Object>{
      'paywall_schema': '$schema',
      if (placements.isNotEmpty) 'placement': placements,
      'country': ?country,
      'locale': ?locale,
      'app_version': ?appVersion,
    };
    // The key says who asked and what: a kept answer of another user, or of other placements, is
    // not this one. The app's version is not in it: after an update the last answer is still the best
    // there is without a network, and its tag is of what it says.
    final key =
        '${_session?.id ?? 'install'}|${(placements.toList()..sort()).join(',')}|${country ?? ''}|${locale ?? ''}|';
    Map<String, Object?>? kept;
    try {
      final raw = await _storage.read(_kOfferings);
      final v = raw == null ? null : jsonDecode(raw);
      if (v is Map && v['key'] == key && v['body'] is Map) kept = v.cast<String, Object?>();
    } on FormatException {
      kept = null;
    }
    final credential = _session != null ? Credential.user : Credential.install;
    try {
      final res = await _resolve(
        'GET',
        'offerings',
        null,
        credential,
        query.isEmpty ? null : query,
        extraHeaders: {
          if (kept != null && kept['etag'] is String) 'if-none-match': kept['etag'] as String,
        },
      );
      if (res.statusCode == 304 && kept != null) {
        return Offerings.of((kept['body'] as Map).cast<String, Object?>());
      }
      if (res.statusCode >= 300) throw _refused(res);
      final body = _json(res);
      await _storage.write(
        _kOfferings,
        jsonEncode({'key': key, 'etag': res.headers['etag'], 'body': body}),
      );
      return Offerings.of(body);
    } on YourGlobalAppError catch (e) {
      if (e.status < 500 || kept == null) rethrow;
    } on Object catch (e) {
      if (e is Error || kept == null) rethrow;
    }
    return Offerings.of((kept['body'] as Map).cast<String, Object?>(), stale: true);
  }

  /// The paywall whose content has this [hash], as the document it is (`GET paywalls/{hash}`). It
  /// is public and never changes, so the phone fetches it once and keeps it; a copy kept is
  /// returned without a request.
  Future<Map<String, Object?>> paywall(String hash) async {
    await load();
    if (!RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(hash)) {
      throw YourGlobalAppError(400, 'app_paywall_unknown', 'No paywall has this name.');
    }
    final raw = await _storage.read('$_kPaywallPrefix$hash');
    if (raw != null) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) return v.cast<String, Object?>();
      } on FormatException {
        // fetched again below
      }
    }
    final doc = await call(
      'GET',
      'paywalls/${Uri.encodeComponent(hash)}',
      credential: Credential.none,
    );
    await _storage.write('$_kPaywallPrefix$hash', jsonEncode(doc));
    return doc;
  }

  /// Where a picture or a film of the store is, for the name a paywall gives it (`/assets/…`): on the
  /// store's own address, which leads to the store's own domain when it has one.
  Uri assetUrl(String asset) => Uri.https('$handle.yourglobal.store').resolve(asset);

  /// A name for one opening of a paywall: a UUID (version 4) made when it opens and sent again with
  /// each event of that opening.
  String newViewId() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// Tells the backend what happened to one opening of a paywall (`POST paywall-views`): [event] is
  /// `shown`, `purchase_started` or `closed`, and [viewId] is the one [newViewId] gave when it
  /// opened. A view, not a fetch, counts as shown. [paywall] and [hash] name what was drawn; both
  /// empty for the paywall built into the app, which is a view too. No experiment and no arm is
  /// sent: the server works them out. A failure is dropped: a lost view is not worth a failed
  /// screen.
  Future<void> recordPaywallView({
    required String viewId,
    required String event,
    required String placement,
    String? offering,
    String paywall = '',
    String hash = '',
  }) async {
    try {
      await call(
        'POST',
        'paywall-views',
        credential: _session != null ? Credential.user : Credential.install,
        body: {
          'view_id': viewId,
          'event': event,
          'paywall': paywall,
          'hash': hash,
          'placement': placement,
          'offering': ?offering,
        },
      );
    } on Object {
      // Dropped on purpose.
    }
  }

  ({DateTime server, DateTime device})? _anchor;
  Entitlements? _kept;
  bool _keptRead = false;

  /// What the user may use now (`GET me/entitlements`, signed with ML-DSA-65 by the server).
  ///
  /// With [refresh] the server is asked, with a new nonce that the answer must carry. An answer
  /// that does not verify (the signature, the key, the user, the nonce) is refused and the answer
  /// kept before it stays in use until its own end, with the reason in [EntitlementView.refusal].
  /// With no network the same. A phone clock set back before the latest server time seen makes the
  /// kept answer unusable ([EntitlementView.clockUnknown]) until the server answers. Nobody signed
  /// in has nothing.
  Future<EntitlementView> entitlements({bool refresh = true}) async {
    await load();
    final s = _session;
    final device = _now().toUtc();
    if (s == null) return EntitlementView(now: device);
    final verifier = EntitlementVerifier(handle: handle, app: app, keys: entitlementKeys);
    if (!_keptRead || (_kept != null && _kept!.user != s.id)) {
      _keptRead = true;
      _kept = null;
      try {
        final raw = await _storage.read(_kEntitlements);
        final v = raw == null ? null : jsonDecode(raw);
        if (v is Map) _kept = verifier.verify(v.cast<String, Object?>(), user: s.id);
      } on FormatException {
        _kept = null;
      } on EntitlementRefused {
        _kept = null;
      }
    }
    var fresh = false, offline = false;
    EntitlementRefusal? refusal;
    if (refresh) {
      final nonce = _nonce();
      try {
        final body = await call(
          'GET',
          'me/entitlements',
          credential: Credential.user,
          query: {'nonce': nonce, 'format': '2'},
        );
        try {
          final a = verifier.verify(body, user: s.id, nonce: nonce);
          _kept = a;
          fresh = true;
          _anchor = (server: a.signedAt, device: device);
          await _storage.write(_kEntitlements, jsonEncode(body));
          final seen = DateTime.tryParse(await _storage.read(_kServerTime) ?? '');
          if (seen == null || a.signedAt.isAfter(seen)) {
            await _storage.write(_kServerTime, a.signedAt.toIso8601String());
          }
        } on EntitlementRefused catch (e) {
          refusal = e.reason;
        }
      } on YourGlobalAppError catch (e) {
        if (e.status < 500) rethrow;
        offline = true;
      } on Object catch (e) {
        if (e is Error) rethrow;
        offline = true;
      }
    }
    // Which moment it is: the server's, moved on by the time the phone has run since, when the
    // server answered in this run; else the phone's own, which is not believed before the latest
    // server time seen.
    final anchor = _anchor;
    var now = device;
    var clockUnknown = false;
    if (anchor != null) {
      final ran = device.difference(anchor.device);
      now = anchor.server.add(ran.isNegative ? Duration.zero : ran);
    } else {
      var seen = DateTime.tryParse(await _storage.read(_kServerTime) ?? '');
      if (_kept != null && (seen == null || _kept!.signedAt.isAfter(seen))) seen = _kept!.signedAt;
      clockUnknown = seen != null && device.isBefore(seen.subtract(const Duration(minutes: 5)));
    }
    return EntitlementView(
      answer: _kept,
      now: now,
      fresh: fresh,
      clockUnknown: clockUnknown,
      refusal: refusal,
      offline: offline,
    );
  }

  /// A nonce for one request: 22 characters of the URL-safe alphabet from the platform's secure
  /// source.
  String _nonce() {
    final r = Random.secure();
    return base64Url.encode(List<int>.generate(16, (_) => r.nextInt(256))).replaceAll('=', '');
  }

  /// Sets the user's attributes the app's own rules and audiences may read (`PUT me/attributes`): a
  /// name and a text each, up to the server's limits (keys of lowercase letters, digits and `_`
  /// starting with a letter, at most 40 characters; values of at most 500; at most 50 keys). A null
  /// value removes it. Answers all the user's attributes, as `{key: value}`.
  Future<Map<String, String>> putAttributes(Map<String, String?> attributes) async {
    final out = await call(
      'PUT',
      'me/attributes',
      credential: Credential.user,
      body: {'attributes': attributes},
    );
    final a = out['attributes'];
    return a is List
        ? {
            for (final e in a)
              if (e is Map && e['key'] is String) e['key'] as String: '${e['value'] ?? ''}',
          }
        : const {};
  }

  /// The user's balance of each currency the app's manifest names (coins, credits), `GET
  /// me/currencies`: `{key: balance}`, 0 for none. The server answers a list of `{key, name,
  /// balance}`.
  Future<Map<String, int>> currencies() async => {
    for (final c in await currencyList()) c.key: c.balance,
  };

  /// The same, with each currency's name.
  Future<List<({String key, String name, int balance})>> currencyList() async {
    final out = await call('GET', 'me/currencies', credential: Credential.user);
    final c = out['currencies'];
    if (c is! List) return const [];
    return [
      for (final e in c)
        if (e is Map && e['key'] is String)
          (
            key: e['key'] as String,
            name: (e['name'] as String?) ?? e['key'] as String,
            balance: (e['balance'] as num?)?.toInt() ?? 0,
          ),
    ];
  }

  // ---- The call

  /// One call to `/v1/apps/{handle}/{app}/[path]` as [credential], answered as the JSON object it
  /// returns ({} for none). A credential the backend says it does not know
  /// (`app_install_token_invalid`, `app_session_invalid`) is renewed and the call goes once more;
  /// any other refusal, a wrong sign-in code among them, is final, so a call that counts attempts
  /// is not sent twice.
  Future<Map<String, Object?>> call(
    String method,
    String path, {
    Object? body,
    Credential credential = Credential.install,
    Map<String, Object>? query,
    Map<String, String>? extraHeaders,
  }) async {
    final res = await _resolve(method, path, body, credential, query, extraHeaders: extraHeaders);
    if (res.statusCode >= 300) throw _refused(res);
    return _json(res);
  }

  /// [call] up to the status: the renewal of a credential the backend does not know is done,
  /// whatever else the backend said is left in the response (a 304 among it).
  Future<http.Response> _resolve(
    String method,
    String path,
    Object? body,
    Credential credential,
    Map<String, Object>? query, {
    Map<String, String>? extraHeaders,
  }) async {
    var res = await _send(method, path, body, credential, query, extraHeaders: extraHeaders);
    if (res.statusCode == 401) {
      final code = _json(res)['code'];
      if (credential == Credential.install && code == 'app_install_token_invalid') {
        _token = null;
        res = await _send(method, path, body, credential, query, extraHeaders: extraHeaders);
      } else if (credential == Credential.user && code == 'app_session_invalid') {
        if (await refreshSession() == null) throw _refused(res);
        res = await _send(method, path, body, credential, query, extraHeaders: extraHeaders);
      }
    }
    return res;
  }

  Future<http.Response> _send(
    String method,
    String path,
    Object? body,
    Credential credential,
    Map<String, Object>? query, {
    Map<String, String>? extraHeaders,
  }) async {
    await load();
    final headers = _headers();
    if (extraHeaders != null) headers.addAll(extraHeaders);
    switch (credential) {
      case Credential.none:
        break;
      case Credential.install:
        await _ensureInstall();
        headers['authorization'] = 'Bearer $_token';
      case Credential.user:
        headers['authorization'] = 'Bearer ${(await _liveSession()).accessToken}';
    }
    final uri = _base.replace(
      path: '/v1/apps/$handle/$app/$path',
      queryParameters: query == null || query.isEmpty ? null : query,
    );
    final req = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    return _http.send(req).then(http.Response.fromStream).timeout(timeout);
  }

  /// The sign-in with an access token that still runs, renewed when it is about to end. Throws
  /// `app_not_signed_in` when nobody is signed in or the sign-in has ended.
  Future<AppSession> _liveSession() async {
    var s = _session;
    if (s == null) throw YourGlobalAppError(401, 'app_not_signed_in', 'Sign in first.');
    if (!s.expiresAt.isAfter(_now().add(const Duration(seconds: 30)))) s = await refreshSession();
    if (s == null) {
      throw YourGlobalAppError(401, 'app_not_signed_in', 'The sign-in has ended. Sign in again.');
    }
    return s;
  }

  /// An install token, made or renewed when it is missing or ends within a day; calls at once wait
  /// for the same one.
  Future<void> _ensureInstall() =>
      _installing ??= _renewInstall().whenComplete(() => _installing = null);

  Future<void> _renewInstall() async {
    final expires = _tokenExpires;
    if (_token != null && expires != null && expires.isAfter(_now().add(const Duration(days: 1)))) {
      return;
    }
    final headers = _headers();
    if (_token != null) headers['authorization'] = 'Bearer $_token';
    final res = await _http
        .post(_base.replace(path: '/v1/apps/$handle/$app/installs'), headers: headers)
        .timeout(timeout);
    if (res.statusCode != 200 && res.statusCode != 201) throw _refused(res);
    final out = _json(res);
    _token = out['token'] as String?;
    _tokenExpires = DateTime.tryParse(out['expires_at'] as String? ?? '');
    await _storage.write(_kToken, _token);
    await _storage.write(_kTokenExpires, _tokenExpires?.toIso8601String());
  }

  static Map<String, Object?> _json(http.Response res) {
    if (res.body.isEmpty) return {};
    try {
      final v = jsonDecode(res.body);
      return v is Map ? v.cast<String, Object?>() : {};
    } on FormatException {
      return {};
    }
  }

  /// The backend's refusal: `{"code", "kind", "message", "retryable"}`.
  static YourGlobalAppError _refused(http.Response res) {
    final out = _json(res);
    final code = out['code'], message = out['message'];
    return YourGlobalAppError(
      res.statusCode,
      code is String ? code : '',
      message is String ? message : res.reasonPhrase ?? '',
      body: out,
    );
  }
}
