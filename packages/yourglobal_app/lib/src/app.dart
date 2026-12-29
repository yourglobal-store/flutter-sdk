import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'storage.dart';

/// The most events one call carries: the backend's own limit.
const int maxBatch = 50;

/// A session ends after this long without an event.
const Duration sessionIdle = Duration(minutes: 30);

/// How long a new visitor reference is valid.
const Duration refLife = Duration(days: 400);

/// The most events kept waiting while the backend cannot be reached; the oldest go first.
const int maxQueued = 1000;

const String _kToken = 'yg.install_token';
const String _kTokenExpires = 'yg.install_expires';
const String _kRef = 'yg.visitor_ref';
const String _kRefExpires = 'yg.visitor_ref_expires';
const String _kEnabled = 'yg.enabled';

/// The phone's push service.
enum PushPlatform { android, ios }

/// What a phone says about a push.
enum PushReceipt { delivered, opened }

/// One line of a cart.
class CartLine {
  const CartLine(this.sku, this.quantity, {this.variantId, this.unitMinor, this.title});

  final String sku;
  final int quantity;
  final String? variantId;

  /// The price of one, in minor units (cents).
  final int? unitMinor;
  final String? title;

  Map<String, Object?> toJson() => {
    'sku': sku,
    'quantity': quantity,
    if (variantId != null) 'variant_id': variantId,
    if (unitMinor != null) 'unit_minor': unitMinor,
    if (title != null) 'title': title,
  };
}

/// A call the backend refused for a reason retrying will not change.
class YourGlobalAppError implements Exception {
  YourGlobalAppError(this.status, this.code, this.message, {this.body = const {}});

  final int status;
  final String code;
  final String message;

  /// What the backend answered, as JSON, for a field this class does not name.
  final Map<String, Object?> body;

  /// The number of the attempt a refused purchase was kept as (`attempt_id`), which a support
  /// conversation carries; empty when the refusal names none.
  String get attemptId {
    final v = body['attempt_id'];
    return v is String ? v : '';
  }

  @override
  String toString() => 'YourGlobalAppError($status $code: $message)';
}

/// A store's app, talking to its backend.
///
/// Create one, [start] it, and call the event methods as the shopper moves; events are sent in
/// batches in the background. Set [enabled] to false while the user has not agreed to tracking:
/// nothing is queued or sent until it is true again.
class YourGlobalApp {
  YourGlobalApp({
    required this.handle,
    required this.app,
    required AppStorage storage,
    Uri? baseUri,
    http.Client? client,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    Random? random,
    this.flushAt = 20,
    this.flushEvery = const Duration(seconds: 15),
  }) : _storage = storage,
       _base = baseUri ?? Uri.parse('https://api.yourglobal.store'),
       _http = client ?? http.Client(),
       _now = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed,
       _random = random ?? Random.secure();

  /// The store's handle, the first part of its app addresses.
  final String handle;

  /// The app's SKU in the store's catalogue.
  final String app;

  /// Events waiting before a send starts on its own.
  final int flushAt;

  /// How often waiting events are sent.
  final Duration flushEvery;

  final AppStorage _storage;
  final Uri _base;
  final http.Client _http;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;
  final Random _random;

  final List<Map<String, Object?>> _queue = [];
  bool _enabled = true;
  // Whether the app set [enabled] in this run: what an earlier run kept does not overrule it.
  bool _chosen = false;
  bool _started = false;
  bool _flushing = false;
  Timer? _timer;
  String? _token;
  DateTime? _tokenExpires;
  String? _ref;
  DateTime? _refExpires;
  Future<void>? _loading;
  Future<void>? _installing;
  Future<String>? _finding;
  String? _session;
  DateTime? _lastEventAt;
  int _failures = 0;
  DateTime? _retryAt;

  /// Whether events are kept and sent. Off drops what is waiting. Kept across runs.
  ///
  /// Set it to false before [start] when the user has not agreed to tracking. Then no visitor is
  /// made: nothing about them is kept on the phone, and nothing is sent.
  bool get enabled => _enabled;
  set enabled(bool on) {
    _enabled = on;
    _chosen = true;
    if (!on) _queue.clear();
    unawaited(_storage.write(_kEnabled, on ? null : 'off'));
  }

  /// The events waiting to be sent.
  int get pending => _queue.length;

  /// The visitor reference, once [start] has one: what the app's own server sends with
  /// recordVisitorEvents to say who this shopper is.
  String? get visitorRef => _ref;

  /// Reads what earlier runs kept, makes sure of an install and a visitor, and starts sending. With
  /// no network, or when the storage cannot be read yet, it starts too: the first events that are
  /// sent do the rest.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _timer = Timer.periodic(flushEvery, (_) => unawaited(flush()));
    try {
      await _load();
      if (_enabled) await _currentRef();
    } on YourGlobalAppError catch (e) {
      // A wrong handle or app, for example: whoever builds the app must see that.
      if (e.status < 500) rethrow;
    } on Exception {
      // No network now, or storage that cannot be read yet, as on an iPhone that is still locked.
    }
  }

  /// What earlier runs kept, read once and before anything is sent: whether the user switched this
  /// off, the install and the visitor. After a read that failed the next call reads again.
  Future<void> _load() => _loading ??= _read().onError<Object>((e, s) {
    _loading = null;
    return Future<void>.error(e, s);
  });

  Future<void> _read() async {
    final kept = await _storage.read(_kEnabled);
    if (!_chosen) _enabled = kept != 'off';
    if (!_enabled) _queue.clear();
    _token = await _storage.read(_kToken);
    _tokenExpires = _parseTime(await _storage.read(_kTokenExpires));
    _ref = await _storage.read(_kRef);
    _refExpires = _parseTime(await _storage.read(_kRefExpires));
  }

  /// Stops the background sends after one last one.
  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await flush();
  }

  /// The shopper looked at a product.
  void viewItem(String sku, {String? variantId, int? valueMinor, String? currency}) => _track({
    'type': 'view',
    'page': 'product',
    'sku': sku,
    'variant_id': ?variantId,
    'value_minor': ?valueMinor,
    'currency': ?currency,
  });

  /// The shopper looked at a collection, and these products were on it.
  void viewCategory(String handle, {List<String> skus = const []}) => _track({
    'type': 'view',
    'page': 'collection',
    'collection': {'handle': handle, 'skus': skus.take(24).toList()},
  });

  /// The shopper searched, and these products came back.
  void viewSearch(String query, {List<String> skus = const []}) => _track({
    'type': 'view',
    'page': 'search',
    'search': {
      'query': query,
      'skus': skus.take(24).toList(),
      'state': skus.isEmpty ? 'none' : 'results',
    },
  });

  /// The shopper opened a screen that is no product, collection or search: `home`, `cart`,
  /// `checkout` or `other`.
  void viewScreen(String page, {String? path}) => _track({
    'type': 'view',
    'page': const {'home', 'cart', 'checkout'}.contains(page) ? page : 'other',
    'path': ?path,
  });

  /// The shopper put these in their cart.
  void addToCart(List<CartLine> lines) => _cart('add', lines);

  /// The shopper took these out of their cart.
  void removeFromCart(List<CartLine> lines) => _cart('remove', lines);

  /// The cart is now exactly these lines; an empty list empties it.
  void setCart(List<CartLine> lines) => _cart('set', lines);

  /// An event of your own, by the name you give it.
  void custom(String name, [Map<String, Object?> props = const {}]) =>
      _track({'type': 'custom', 'name': name, if (props.isNotEmpty) 'props': props});

  /// The app was opened by a link, such as a store message's deep link. A tracked link names the
  /// shopper the message was sent to.
  void openedLink(Uri url) => _track({'type': 'link', 'url': url.toString()});

  /// Registers the phone for pushes to this shopper, with what the user chose. [token] is the one
  /// that Firebase gave the app, on an iPhone too. Send it again when they change their mind, or when
  /// Firebase gives a new token. Answers whether pushes reach the phone now.
  Future<bool> registerPushToken(
    PushPlatform platform,
    String token, {
    required bool optIn,
    String? locale,
  }) async {
    final answer = await _call('visitor-devices', {
      'visitor_ref': await _currentRef(),
      'platform': platform.name,
      'push_token': token,
      'opt_in': optIn,
      'locale': ?locale,
    });
    return answer['opted_in'] == true;
  }

  /// Tells the backend a push reached the phone or was opened. [pushId] is the `push_id` the push
  /// carried.
  Future<void> pushReceipt(String token, PushReceipt kind, {String? pushId}) async {
    await _call('push-receipts', {'push_token': token, 'kind': kind.name, 'push_id': ?pushId});
  }

  /// Sends what is waiting now, one batch at a time, unless the backend asked to wait.
  Future<void> flush() async {
    if (_flushing || !_enabled || _queue.isEmpty) return;
    final retryAt = _retryAt;
    if (retryAt != null && _now().isBefore(retryAt)) return;
    _flushing = true;
    try {
      while (_queue.isNotEmpty && _enabled) {
        final batch = _queue.take(maxBatch).toList();
        final sent = await _send(batch);
        if (!sent) return;
        _queue.removeRange(0, min(batch.length, _queue.length));
      }
    } finally {
      _flushing = false;
    }
  }

  void _cart(String op, List<CartLine> lines) => _track({
    'type': 'cart',
    'cart': {'op': op, 'lines': lines.take(20).map((l) => l.toJson()).toList()},
  });

  void _track(Map<String, Object?> event) {
    if (!_enabled) return;
    final now = _now().toUtc();
    final last = _lastEventAt;
    if (_session == null || last == null || now.difference(last) >= sessionIdle) {
      _session = _randomId(16);
    }
    _lastEventAt = now;
    _queue.add({
      'event_id': _uuid(),
      'at': now.toIso8601String(),
      'session_id': _session,
      'device': 'mobile',
      ...event,
    });
    if (_queue.length > maxQueued) _queue.removeRange(0, _queue.length - maxQueued);
    if (_queue.length >= flushAt) unawaited(flush());
  }

  /// One batch: true when it is done with (sent, or refused for good), false to keep it for later.
  Future<bool> _send(List<Map<String, Object?>> batch) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final http.Response res;
      try {
        await _load();
        // What the user chose in an earlier run may be read only now.
        if (!_enabled) return false;
        res = await _post('visitor-events', {'visitor_ref': await _currentRef(), 'events': batch});
      } on Object {
        _backoff(null);
        return false;
      }
      if (res.statusCode == 202) {
        _failures = 0;
        _retryAt = null;
        return true;
      }
      final code = _errorCode(res);
      if (res.statusCode == 401) {
        // The install token expired or was refused: a new install, then once more.
        _token = null;
        continue;
      }
      if (code == 'visitor_ref_invalid') {
        // The backend does not know this visitor any more: a new one, then once more.
        _ref = null;
        continue;
      }
      if (res.statusCode == 429 || res.statusCode >= 500) {
        _backoff(res.headers['retry-after']);
        return false;
      }
      // Refused for a reason a retry will not change: the batch goes.
      return true;
    }
    return false;
  }

  void _backoff(String? retryAfter) {
    _failures++;
    final asked = int.tryParse(retryAfter ?? '');
    final wait = asked != null
        ? Duration(seconds: asked)
        : Duration(
            milliseconds: min(300000, 1000 * pow(2, _failures - 1).toInt()) + _random.nextInt(1000),
          );
    _retryAt = _now().add(wait);
  }

  Future<Map<String, Object?>> _call(String route, Map<String, Object?> body) async {
    await _ensureInstall();
    var res = await _post(route, body);
    if (res.statusCode == 401) {
      _token = null;
      await _ensureInstall();
      res = await _post(route, body);
    }
    if (res.statusCode == 429) {
      final wait = int.tryParse(res.headers['retry-after'] ?? '') ?? 1;
      await _sleep(Duration(seconds: wait));
      res = await _post(route, body);
    }
    if (res.statusCode >= 300) {
      throw YourGlobalAppError(res.statusCode, _errorCode(res), _errorMessage(res));
    }
    return _json(res);
  }

  Future<http.Response> _post(String route, Map<String, Object?>? body, {bool withToken = true}) {
    final uri = _base.replace(path: '/v1/apps/$handle/$app/$route');
    final headers = {'content-type': 'application/json', 'accept': 'application/json'};
    final token = _token;
    if (withToken && token != null) headers['authorization'] = 'Bearer $token';
    return _http
        .post(uri, headers: headers, body: body == null ? null : jsonEncode(body))
        .timeout(const Duration(seconds: 30));
  }

  /// An install token, minted or renewed when it is missing or ends within a day.
  Future<void> _ensureInstall() =>
      _installing ??= _renewInstall().whenComplete(() => _installing = null);

  Future<void> _renewInstall() async {
    await _load();
    final expires = _tokenExpires;
    if (_token != null && expires != null && expires.isAfter(_now().add(const Duration(days: 1)))) {
      return;
    }
    final res = await _post('installs', null);
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw YourGlobalAppError(res.statusCode, _errorCode(res), _errorMessage(res));
    }
    final out = _json(res);
    _token = out['token'] as String?;
    _tokenExpires = _parseTime(out['expires_at'] as String?);
    await _storage.write(_kToken, _token);
    await _storage.write(_kTokenExpires, _tokenExpires?.toIso8601String());
    final ref = out['visitor_ref'] as String?;
    if (ref != null && ref.isNotEmpty) {
      // A new install is a new visitor.
      await _keepRef(ref, _now().add(refLife));
    }
  }

  Future<void> _ensureRef() async {
    final expires = _refExpires;
    if (_ref != null && expires != null && expires.isAfter(_now().add(const Duration(days: 30)))) {
      return;
    }
    await _renewRef();
  }

  /// This phone's visitor, made when there is none, and the install it needs. Calls at once wait for
  /// the same one.
  Future<String> _currentRef() => _finding ??= _findRef().whenComplete(() => _finding = null);

  Future<String> _findRef() async {
    await _ensureInstall();
    await _ensureRef();
    return _ref!;
  }

  /// Renews the reference for the same visitor, or starts a new visitor when it no longer opens.
  Future<void> _renewRef() async {
    final res = await _post('visitor-refs', {'visitor_ref': ?_ref});
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw YourGlobalAppError(res.statusCode, _errorCode(res), _errorMessage(res));
    }
    final out = _json(res);
    await _keepRef(
      out['visitor_ref'] as String,
      _parseTime(out['expires_at'] as String?) ?? _now().add(refLife),
    );
  }

  Future<void> _keepRef(String ref, DateTime expires) async {
    _ref = ref;
    _refExpires = expires;
    await _storage.write(_kRef, ref);
    await _storage.write(_kRefExpires, expires.toIso8601String());
  }

  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  String _randomId(int bytes) =>
      base64Url.encode(List<int>.generate(bytes, (_) => _random.nextInt(256))).replaceAll('=', '');

  static DateTime? _parseTime(String? s) => s == null ? null : DateTime.tryParse(s);

  static Map<String, Object?> _json(http.Response res) {
    try {
      final v = jsonDecode(res.body);
      return v is Map<String, Object?> ? v : {};
    } on FormatException {
      return {};
    }
  }

  /// The backend's refusal: `{"code", "kind", "message", "retryable"}`.
  static String _errorCode(http.Response res) {
    final code = _json(res)['code'];
    return code is String ? code : '';
  }

  static String _errorMessage(http.Response res) {
    final message = _json(res)['message'];
    return message is String ? message : res.reasonPhrase ?? '';
  }
}
