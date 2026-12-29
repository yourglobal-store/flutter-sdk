import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:yourglobal_app/src/app.dart' show maxBatch, sessionIdle, refLife;
import 'package:yourglobal_app/yourglobal_app.dart';

import 'support/locked_storage.dart';

/// The event types and limits of the visitor routes, which the backend is tested against too.
final Map<String, dynamic> inbound =
    (jsonDecode(File('test/fixtures/visitor-events.json').readAsStringSync())
            as Map<String, dynamic>)['inbound']
        as Map<String, dynamic>;

/// A backend that answers like the real one and remembers what it was asked.
class FakeBackend {
  final List<http.Request> calls = [];
  final List<http.Response Function(http.Request)> queued = [];
  int installs = 0;
  bool online = true;
  int refs = 0;

  List<http.Request> to(String route) =>
      calls.where((c) => c.url.path.endsWith('/$route')).toList();

  MockClient get client => MockClient((req) async {
    if (!online) throw http.ClientException('no network', req.url);
    calls.add(req);
    if (queued.isNotEmpty &&
        !req.url.path.endsWith('/installs') &&
        !req.url.path.endsWith('/visitor-refs')) {
      return queued.removeAt(0)(req);
    }
    final route = req.url.pathSegments.last;
    switch (route) {
      case 'installs':
        installs++;
        return _json(201, {
          'token': 'tok-$installs',
          'install_id': 'i',
          'expires_at': DateTime.utc(2027, 1, 1).toIso8601String(),
          'visitor_ref': 'vr1.install-$installs',
        });
      case 'visitor-refs':
        refs++;
        return _json(201, {
          'visitor_ref': 'vr1.renewed-$refs',
          'expires_at': DateTime.utc(2027, 11, 1).toIso8601String(),
          'renewed': false,
        });
      case 'visitor-events':
        final events = (jsonDecode(req.body) as Map<String, dynamic>)['events'] as List;
        return _json(202, {'accepted': events.length, 'rejected': []});
      case 'visitor-devices':
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return _json(200, {'device_id': 'd', 'opted_in': body['opt_in']});
      case 'push-receipts':
        return _json(202, {'device_id': 'd', 'kind': 'delivered'});
    }
    return _json(404, {
      'code': 'not_found',
      'kind': 'not_found',
      'message': 'no',
      'retryable': false,
    });
  });
}

http.Response _json(int status, Object body, {Map<String, String> headers = const {}}) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...headers},
    );

void main() {
  late FakeBackend backend;
  late MemoryStorage storage;
  late DateTime now;
  late YourGlobalApp app;

  YourGlobalApp make({int flushAt = 1000, AppStorage? kept}) => YourGlobalApp(
    handle: 'acme',
    app: 'shop-app',
    storage: kept ?? storage,
    client: backend.client,
    clock: () => now,
    sleep: (_) async {},
    random: Random(7),
    flushAt: flushAt,
    flushEvery: const Duration(hours: 1),
  );

  setUp(() async {
    backend = FakeBackend();
    storage = MemoryStorage();
    now = DateTime.utc(2026, 10, 27, 12);
    app = make();
    await app.start();
  });

  tearDown(() => app.close());

  test('the limits are the backend contract\'s', () {
    final limits = inbound['limits'] as Map<String, dynamic>;
    expect(maxBatch, limits['app_events']);
    expect(sessionIdle, Duration(minutes: inbound['session_idle_minutes'] as int));
    expect(refLife, Duration(days: inbound['app_ref_days'] as int));
  });

  test('a new install keeps its token and its visitor across runs', () async {
    expect(backend.installs, 1);
    expect(backend.refs, 0, reason: 'a new install already carries a fresh visitor reference');
    expect(app.visitorRef, 'vr1.install-1');
    expect(await storage.read('yg.install_token'), 'tok-1');

    final again = make();
    await again.start();
    expect(backend.installs, 1, reason: 'a kept token that is still good is used as it is');
    expect(again.visitorRef, 'vr1.install-1');
    await again.close();
  });

  test('events go in one batch, with the token, the visitor and one session', () async {
    app.viewItem('TEE-1', valueMinor: 2500, currency: 'EUR');
    app.addToCart([const CartLine('TEE-1', 2, unitMinor: 2500)]);
    app.custom('wishlist_opened', {'from': 'menu'});
    app.openedLink(Uri.parse('https://shop.example/p/TEE-1?yg_t=abc'));
    await app.flush();

    final sent = backend.to('visitor-events');
    expect(sent, hasLength(1));
    expect(sent.single.headers['authorization'], 'Bearer tok-1');
    final body = jsonDecode(sent.single.body) as Map<String, dynamic>;
    expect(body['visitor_ref'], 'vr1.install-1');
    final events = (body['events'] as List).cast<Map<String, dynamic>>();
    expect(events.map((e) => e['type']), ['view', 'cart', 'custom', 'link']);
    final appTypes = (inbound['app_types'] as List).cast<String>();
    for (final e in events) {
      expect(
        appTypes,
        contains(e['type']),
        reason: 'an app sends only what the backend takes from an app',
      );
      expect(
        e['event_id'],
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      );
      expect(
        e.containsKey('visitor'),
        isFalse,
        reason: 'every event is about the app\'s own visitor',
      );
      expect(e.containsKey('user'), isFalse);
    }
    expect(events.map((e) => e['session_id']).toSet(), hasLength(1));
    expect(events[0]['page'], 'product');
    expect((inbound['pages'] as List), contains(events[0]['page']));
    expect((events[1]['cart'] as Map)['op'], 'add');
    expect((inbound['cart_ops'] as List), contains((events[1]['cart'] as Map)['op']));
    expect(app.pending, 0);
  });

  test('a long queue goes in batches no bigger than the backend takes', () async {
    for (var i = 0; i < 120; i++) {
      app.viewItem('SKU-$i');
    }
    await app.flush();
    final sizes = backend
        .to('visitor-events')
        .map((c) => ((jsonDecode(c.body) as Map)['events'] as List).length);
    expect(sizes, [50, 50, 20]);
  });

  test('off keeps and sends nothing, and stays off', () async {
    app.enabled = false;
    app.viewItem('TEE-1');
    await app.flush();
    expect(app.pending, 0);
    expect(backend.to('visitor-events'), isEmpty);

    final again = make();
    await again.start();
    expect(again.enabled, isFalse);
    await again.close();
  });

  test(
    'off before the start: no visitor, nothing kept, nothing sent, until the user agrees',
    () async {
      backend = FakeBackend();
      storage = MemoryStorage();
      final shy = make()..enabled = false;
      await shy.start();
      shy.viewItem('TEE-1');
      await shy.flush();
      expect(backend.calls, isEmpty);
      expect(shy.visitorRef, isNull);
      expect(await storage.read('yg.install_token'), isNull);
      expect(await storage.read('yg.visitor_ref'), isNull);

      shy.enabled = true;
      shy.viewItem('TEE-2');
      await shy.flush();
      expect(backend.installs, 1);
      expect(shy.visitorRef, 'vr1.install-1');
      expect(backend.to('visitor-events'), hasLength(1));
      await shy.close();
    },
  );

  test('what the app says in this run overrules what an earlier run kept', () async {
    final slow = _SlowStorage();
    final shy = YourGlobalApp(
      handle: 'acme',
      app: 'a',
      storage: slow,
      client: FakeBackend().client,
    );
    shy.enabled = false;
    await shy.start();
    expect(shy.enabled, isFalse, reason: 'the choice is not on the phone yet when the start reads');
    await shy.close();
  });

  test('off holds when the storage cannot be read at the start', () async {
    app.enabled = false;
    await pumpEventQueue();
    final before = backend.calls.length;
    final phone = LockedStorage(storage);
    final shy = make(kept: phone);
    await shy.start();
    shy.viewItem('TEE-1');
    await shy.flush();
    expect(backend.calls, hasLength(before));

    phone.locked = false;
    now = now.add(const Duration(minutes: 10));
    shy.viewItem('TEE-2');
    await shy.flush();
    expect(shy.enabled, isFalse);
    expect(shy.pending, 0);
    expect(backend.calls, hasLength(before), reason: 'the user said no in an earlier run');
    await shy.close();
  });

  test('a visitor that cannot be read at the start is not replaced by a new one', () async {
    final phone = LockedStorage(storage);
    final again = make(kept: phone);
    await again.start();
    again.viewItem('TEE-1');
    await again.flush();
    expect(again.pending, 1);

    phone.locked = false;
    now = now.add(const Duration(minutes: 10));
    await again.flush();
    expect(again.pending, 0);
    expect(again.visitorRef, 'vr1.install-1');
    expect(backend.installs, 1);
    await again.close();
  });

  test('a first start without a network starts, and what waited goes when there is one', () async {
    backend = FakeBackend()..online = false;
    storage = MemoryStorage();
    final first = make();
    await first.start();
    first.viewItem('TEE-1');
    await first.flush();
    expect(first.pending, 1);
    backend.online = true;
    now = now.add(const Duration(minutes: 1));
    await first.flush();
    expect(first.pending, 0);
    expect(backend.to('visitor-events').single.headers['authorization'], 'Bearer tok-1');
    await first.close();
  });

  test('a start with a wrong name says so', () async {
    final wrong = YourGlobalApp(
      handle: 'nobody',
      app: 'nothing',
      storage: MemoryStorage(),
      client: MockClient((_) async => _json(404, {'code': 'app_not_found', 'message': 'no'})),
    );
    await expectLater(
      wrong.start(),
      throwsA(isA<YourGlobalAppError>().having((e) => e.code, 'code', 'app_not_found')),
    );
    await wrong.close();
  });

  test('two calls at once on a first run make one install', () async {
    backend = FakeBackend();
    storage = MemoryStorage();
    final fresh = make();
    await Future.wait([
      fresh.registerPushToken(PushPlatform.ios, 'push', optIn: true),
      fresh.pushReceipt('push', PushReceipt.delivered),
    ]);
    expect(backend.installs, 1);
  });

  test('a refusal to wait is honoured, and the events are kept', () async {
    backend.queued.add(
      (_) => _json(
        429,
        {'code': 'rate_limited', 'kind': 'rate_limited', 'message': 'wait', 'retryable': true},
        headers: {'retry-after': '30'},
      ),
    );
    app.viewItem('TEE-1');
    await app.flush();
    expect(app.pending, 1);
    await app.flush();
    expect(
      backend.to('visitor-events'),
      hasLength(1),
      reason: 'nothing is sent before the time it asked for',
    );
    now = now.add(const Duration(seconds: 31));
    await app.flush();
    expect(backend.to('visitor-events'), hasLength(2));
    expect(app.pending, 0);
  });

  test('a refused install token is replaced, and the batch sent once more', () async {
    backend.queued.add(
      (_) => _json(401, {
        'code': 'app_install_token_invalid',
        'kind': 'unauthorized',
        'message': 'no',
        'retryable': false,
      }),
    );
    app.viewItem('TEE-1');
    await app.flush();
    expect(backend.installs, 2);
    final sent = backend.to('visitor-events');
    expect(sent, hasLength(2));
    expect(sent.last.headers['authorization'], 'Bearer tok-2');
    expect(app.pending, 0);
  });

  test('a reference that no longer opens is replaced, and the batch sent once more', () async {
    backend.queued.add(
      (_) => _json(422, {
        'code': 'visitor_ref_invalid',
        'kind': 'validation',
        'message': 'no',
        'retryable': false,
      }),
    );
    app.viewItem('TEE-1');
    await app.flush();
    expect(backend.refs, 1);
    final sent = backend.to('visitor-events');
    expect((jsonDecode(sent.last.body) as Map)['visitor_ref'], 'vr1.renewed-1');
    expect(app.pending, 0);
  });

  test('a batch refused for good is dropped, not retried forever', () async {
    backend.queued.add(
      (_) => _json(422, {
        'code': 'events_missing',
        'kind': 'validation',
        'message': 'no',
        'retryable': false,
      }),
    );
    app.viewItem('TEE-1');
    await app.flush();
    expect(app.pending, 0);
  });

  test('a session ends after the idle time', () async {
    app.viewItem('A');
    now = now.add(sessionIdle - const Duration(seconds: 1));
    app.viewItem('B');
    now = now.add(sessionIdle);
    app.viewItem('C');
    await app.flush();
    final events = ((jsonDecode(backend.to('visitor-events').single.body) as Map)['events'] as List)
        .cast<Map>();
    expect(events[0]['session_id'], events[1]['session_id']);
    expect(events[2]['session_id'], isNot(events[1]['session_id']));
  });

  test('a push token is registered with the user\'s choice, and receipts reported', () async {
    expect(
      await app.registerPushToken(PushPlatform.android, 'fcm-token', optIn: true, locale: 'nl'),
      isTrue,
    );
    final body = jsonDecode(backend.to('visitor-devices').single.body) as Map<String, dynamic>;
    expect(body, {
      'visitor_ref': 'vr1.install-1',
      'platform': 'android',
      'push_token': 'fcm-token',
      'opt_in': true,
      'locale': 'nl',
    });

    await app.pushReceipt('fcm-token', PushReceipt.delivered, pushId: 'p-1');
    final receipt = jsonDecode(backend.to('push-receipts').single.body) as Map<String, dynamic>;
    expect(receipt, {'push_token': 'fcm-token', 'kind': 'delivered', 'push_id': 'p-1'});
  });
}

/// A storage whose writes land later than the next read, as a phone's can.
class _SlowStorage extends MemoryStorage {
  @override
  Future<void> write(String key, String? value) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await super.write(key, value);
  }
}
