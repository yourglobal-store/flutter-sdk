import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

http.Response _json(int status, Object? body, {Map<String, String> headers = const {}}) =>
    http.Response(
      body == null ? '' : jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...headers},
    );

const _offerings = {
  'placements': {
    'settings': {
      'offering': 'default',
      'because': 'default',
      'paywall': 'main',
      'paywall_hash': 'aGFzaC1vZi1jb250ZW50',
      'packages': [
        {
          'id': 'month',
          'purchase': 'plus_month',
          'google': 'plus:monthly',
          'apple': 'plus_month',
          'plan': 'plus',
          'subscription': true,
        },
        {
          'id': 'year',
          'purchase': 'plus_year',
          'google': 'plus:yearly',
          'apple': 'plus_year',
          'plan': 'plus',
          'subscription': true,
        },
      ],
      'selected': 'year',
      'values': {'headline': 'Go further'},
    },
    'feed': {'offering': null, 'because': 'rule:2', 'packages': [], 'values': {}},
  },
};

Map<String, Object?> _tokens(String access, String refresh, String id) => {
  'access_token': access,
  'refresh_token': refresh,
  'token_type': 'Bearer',
  'expires_in': 3600,
  'new_user': true,
  'user': {'id': id, 'email': '', 'google': false, 'created_at': '2026-12-19T10:00:00Z'},
};

void main() {
  late List<http.Request> calls;
  late AppBackend backend;
  late MemoryStorage storage;
  var offeringsStatus = 200;
  var offline = false;
  String? signInHeaders;

  setUp(() {
    calls = [];
    offeringsStatus = 200;
    offline = false;
    signInHeaders = null;
    storage = MemoryStorage();
    backend = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: storage,
      client: MockClient((req) async {
        calls.add(req);
        final path = req.url.path.replaceFirst('/v1/apps/shop/reminders/', '');
        if (path == 'installs') {
          return _json(201, {'token': 'i1', 'expires_at': '2099-01-01T00:00:00Z'});
        }
        if (offline) throw http.ClientException('no network');
        switch ('${req.method} $path') {
          case 'GET offerings':
            if (offeringsStatus != 200) {
              return _json(offeringsStatus, {'code': 'x', 'message': 'x'});
            }
            if (req.headers['if-none-match'] == '"v1"') return http.Response('', 304);
            return _json(
              200,
              _offerings,
              headers: {'etag': '"v1"', 'cache-control': 'private, max-age=300'},
            );
          case 'GET paywalls/aGFzaC1vZi1jb250ZW50':
            return _json(200, {'schema': 1, 'steps': []});
          case 'PUT me/attributes':
            return _json(200, {
              'attributes': [
                {'key': 'role', 'value': 'agent', 'updated_at': '2026-12-19T10:00:00Z'},
              ],
            });
          case 'POST auth/anonymous':
            return _json(200, _tokens('anon-access', 'anon-refresh', 'u-anon'));
          case 'POST auth/oidc':
          case 'POST auth/signed':
          case 'POST auth/google':
            signInHeaders = req.headers['x-app-anonymous'];
            return _json(200, _tokens('acc-access', 'acc-refresh', 'u-acc'));
          case 'POST me/purchases':
            return _json(200, {
              'held': true,
              'plan': 'plus',
              'purchase': 'plus_month',
              'state': 'active',
              'until': '2027-01-01T00:00:00Z',
            });
          case 'GET me/currencies':
            return _json(200, {
              'currencies': [
                {'key': 'coins', 'name': 'Coins', 'balance': 120},
                {'key': 'gems', 'name': 'Gems', 'balance': 3},
              ],
            });
          case 'POST paywall-views':
            return _json(202, {});
        }
        return _json(404, {'code': 'app_not_found', 'message': ''});
      }),
    );
  });

  test('offerings: each placement, the packages with their product in each store', () async {
    final o = await backend.offerings(
      placements: ['settings', 'feed'],
      country: 'NL',
      locale: 'nl',
      appVersion: '1.4.0',
    );
    final q = calls.firstWhere((c) => c.url.path.endsWith('offerings')).url;
    expect(q.queryParametersAll['placement'], ['settings', 'feed']);
    expect(q.queryParameters['country'], 'NL');
    final s = o['settings']!;
    expect(s.offering, 'default');
    expect(s.paywall, 'main');
    expect(s.paywallHash, 'aGFzaC1vZi1jb250ZW50');
    expect(
      q.queryParameters['paywall_schema'],
      '1',
      reason: 'the schema this build draws is asked for',
    );
    expect(s.selected, 'year');
    expect(s.packages.map((p) => (p.id, p.google, p.apple, p.plan, p.subscription)), [
      ('month', 'plus:monthly', 'plus_month', 'plus', true),
      ('year', 'plus:yearly', 'plus_year', 'plus', true),
    ]);
    expect(s.values['headline'], 'Go further');
    expect(o['feed']!.isEmpty, isTrue, reason: 'a placement may show nothing');
    expect(o.stale, isFalse);
  });

  test('offerings: asked again with the tag, an unchanged answer is not sent twice', () async {
    await backend.offerings();
    final again = await backend.offerings();
    final sent = calls.where((c) => c.url.path.endsWith('offerings')).toList();
    expect(sent.last.headers['if-none-match'], '"v1"');
    expect(again['settings']!.offering, 'default');
  });

  test(
    'offerings: with no network the last answer kept is used and says so; with none kept the error stands',
    () async {
      offline = true;
      await expectLater(backend.offerings(), throwsA(isA<http.ClientException>()));
      offline = false;
      await backend.offerings();
      offline = true;
      final o = await backend.offerings();
      expect(o.stale, isTrue);
      expect(o['settings']!.offering, 'default');
      offline = false;
      offeringsStatus = 503;
      expect((await backend.offerings()).stale, isTrue);
    },
  );

  test('offerings: an answer kept for other placements is not this one', () async {
    await backend.offerings(placements: ['settings']);
    offline = true;
    await expectLater(
      backend.offerings(placements: ['feed']),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('paywall: fetched once by its hash and then opened from the phone\'s copy', () async {
    final d = await backend.paywall('aGFzaC1vZi1jb250ZW50');
    expect(d['schema'], 1);
    offline = true;
    expect((await backend.paywall('aGFzaC1vZi1jb250ZW50'))['schema'], 1);
    expect(calls.where((c) => c.url.path.contains('paywalls/')), hasLength(1));
    await expectLater(backend.paywall('../x'), throwsA(isA<YourGlobalAppError>()));
  });

  test('a picture a paywall names is on the store\'s own address', () {
    expect(
      '${backend.assetUrl('/assets/ab12/800')}',
      'https://shop.yourglobal.store/assets/ab12/800',
    );
  });

  test('attributes and currencies need a user', () async {
    await expectLater(
      backend.putAttributes({'role': 'agent'}),
      throwsA(isA<YourGlobalAppError>().having((e) => e.code, 'code', 'app_not_signed_in')),
    );
    await expectLater(backend.currencies(), throwsA(isA<YourGlobalAppError>()));
  });

  test(
    'a paywall view is told to the backend with its own id for each event, and a failure is dropped',
    () async {
      final id = backend.newViewId();
      expect(
        id,
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      );
      expect(backend.newViewId(), isNot(id));
      await backend.recordPaywallView(
        viewId: id,
        event: 'shown',
        placement: 'settings',
        offering: 'default',
        paywall: 'main',
        hash: 'h',
      );
      await backend.recordPaywallView(viewId: id, event: 'closed', placement: 'settings');
      final sent = calls
          .where((c) => c.url.path.endsWith('paywall-views'))
          .map((c) => jsonDecode(c.body))
          .toList();
      expect(sent.first, {
        'view_id': id,
        'event': 'shown',
        'paywall': 'main',
        'hash': 'h',
        'placement': 'settings',
        'offering': 'default',
      });
      expect(sent.last, {
        'view_id': id,
        'event': 'closed',
        'paywall': '',
        'hash': '',
        'placement': 'settings',
      }, reason: 'the built-in paywall is a view too');
      offline = true;
      await backend.recordPaywallView(viewId: id, event: 'closed', placement: 'settings');
    },
  );

  test('currencies and attributes are read as the server answers them: a list of rows', () async {
    await backend.signInWithGoogle('t');
    expect(await backend.currencies(), {'coins': 120, 'gems': 3});
    expect((await backend.currencyList()).first.name, 'Coins');
    expect(await backend.putAttributes({'role': 'agent', 'old': null}), {'role': 'agent'});
    expect(jsonDecode(calls.lastWhere((c) => c.url.path.endsWith('me/attributes')).body), {
      'attributes': {'role': 'agent', 'old': null},
    });
  });

  test(
    'sign-in without an address, with an id the app\'s server signed and with an issuer\'s token send the bodies the server reads',
    () async {
      await backend.signInWithOidc('idt');
      await backend.signInWithSignedId('u-7', 't=1,v2=abcd', 'delivery-1');
      Object? body(String p) => jsonDecode(calls.lastWhere((c) => c.url.path.endsWith(p)).body);
      expect(body('auth/oidc'), {'id_token': 'idt'});
      expect(body('auth/signed'), {
        'id': 'u-7',
        'signature': 't=1,v2=abcd',
        'delivery': 'delivery-1',
      });
    },
  );

  test(
    'an anonymous user who signs in another way hands what they hold over with X-App-Anonymous, once, and is not anonymous after',
    () async {
      final anon = await backend.signInAnonymously();
      expect(anon.anonymous, isTrue);
      expect(
        jsonDecode((await _reload(storage))!)['anonymous'],
        isTrue,
        reason: 'kept, so it is known after a restart',
      );
      final s = await backend.signInWithGoogle('t');
      expect(signInHeaders, 'anon-access');
      expect(s.anonymous, isFalse);
      signInHeaders = null;
      await backend.signInWithGoogle('t');
      expect(signInHeaders, isNull);
    },
  );

  test('a purchase carries the paywall view it came from, when there was one', () async {
    await backend.signInWithGoogle('t');
    await backend.redeemPass('plus_month', 'ios', 'jws', viewId: 'v-1');
    await backend.redeemPass('plus_month', 'ios', 'jws');
    final sent = calls
        .where((c) => c.url.path.endsWith('me/purchases'))
        .map((c) => jsonDecode(c.body))
        .toList();
    expect(sent.first['view_id'], 'v-1');
    expect(sent.last.containsKey('view_id'), isFalse);
  });

  test('a refusal carries the attempt id the server kept it under', () async {
    final e = YourGlobalAppError(403, 'app_purchase_not_paid', 'no', body: {'attempt_id': 'A-123'});
    expect(e.attemptId, 'A-123');
    expect(YourGlobalAppError(403, 'x', 'y').attemptId, '');
  });
}

Future<String?> _reload(MemoryStorage s) => s.read('yg.session');
