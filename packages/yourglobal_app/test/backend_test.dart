import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

import 'support/locked_storage.dart';

http.Response _json(int status, Object? body) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// A backend that answers as the real one does, for the routes AppBackend calls, and remembers
/// them.
class FakeApp {
  FakeApp(this.now);

  final DateTime Function() now;
  final List<http.Request> calls = [];
  int installs = 0;
  int refreshes = 0;
  int pollsUntilDone = 1;
  String access = 'access-1';
  String refresh = 'refresh-1';
  int accessLife = 3600;
  bool refuseRefresh = false;
  bool forgetFirstInstall = false;
  final Map<String, Object?> kept = {};

  List<http.Request> to(String method, String path) =>
      calls.where((c) => c.method == method && c.url.path.endsWith('/$path')).toList();

  Map<String, Object?> _tokens() => {
    'access_token': access,
    'refresh_token': refresh,
    'token_type': 'Bearer',
    'expires_in': accessLife,
    'new_user': refreshes == 0,
    'user': {'id': 'u1', 'email': 'ada@example.com', 'google': false},
  };

  MockClient get client => MockClient((req) async {
    calls.add(req);
    final path = req.url.path.replaceFirst('/v1/apps/shop/reminders/', '');
    final body = req.body.isEmpty
        ? <String, Object?>{}
        : jsonDecode(req.body) as Map<String, Object?>;
    final bearer = req.headers['authorization'];
    switch ('${req.method} $path') {
      case 'POST installs':
        installs++;
        return _json(201, {
          'token': 'install-$installs',
          'install_id': 'i$installs',
          'expires_at': now().add(const Duration(days: 30)).toUtc().toIso8601String(),
        });
      case 'DELETE installs':
        return http.Response('', 204);
      case 'GET packs':
        return _json(200, {
          'packs': [
            {'purchase': 'hints_small', 'uses': 15, 'held': 2, 'used': 0, 'left': 30, 'jobs': []},
          ],
        });
      case 'POST events':
        return _json(202, {'accepted': (body['events'] as List).length, 'rejected': []});
      case 'POST auth/email/start':
        return _json(202, {});
      case 'POST auth/email/verify':
        return body['code'] == '123456'
            ? _json(200, _tokens())
            : _json(401, {'code': 'app_code_invalid', 'message': 'wrong code'});
      case 'POST auth/apple' || 'POST auth/google':
        return _json(200, _tokens());
      case 'POST auth/refresh':
        if (refuseRefresh || body['refresh_token'] != refresh) {
          return _json(401, {'code': 'app_refresh_invalid', 'message': 'ended'});
        }
        refreshes++;
        access = 'access-${refreshes + 1}';
        refresh = 'refresh-${refreshes + 1}';
        return _json(200, _tokens());
      case 'POST auth/logout':
        return _json(204, null);
      case 'GET me':
        return bearer == 'Bearer $access'
            ? _json(200, {'id': 'u1', 'email': 'ada@example.com'})
            : _json(401, {'code': 'app_session_invalid', 'message': 'no'});
      case 'POST devices':
        return _json(200, {'id': 'd1', 'platform': body['platform']});
      case 'PUT me/state/notes/n1':
        kept['n1'] = body['value'];
        return _json(200, {
          'key': 'n1',
          'value': body['value'],
          'updated_at': now().toUtc().toIso8601String(),
        });
      case 'GET me/state/notes/n1':
        return kept.containsKey('n1')
            ? _json(200, {
                'key': 'n1',
                'value': kept['n1'],
                'updated_at': now().toUtc().toIso8601String(),
              })
            : _json(404, {'code': 'app_state_not_found', 'message': 'nothing'});
      case 'GET me/state/notes':
        return _json(200, {
          'items': [
            {
              'key': 'n1',
              'value': {'t': 1},
              'updated_at': now().toUtc().toIso8601String(),
            },
          ],
          'next': 'n1',
        });
      case 'DELETE me/state/notes/n1':
        kept.remove('n1');
        return _json(204, null);
      case 'PUT state/seen/last':
        if (forgetFirstInstall && bearer == 'Bearer install-1') {
          return _json(401, {'code': 'app_install_token_invalid', 'message': 'unknown install'});
        }
        return _json(200, {
          'key': 'last',
          'value': body['value'],
          'updated_at': now().toUtc().toIso8601String(),
        });
      case 'POST make':
        return _json(202, {'id': 'job1', 'status': 'queued', 'outputs': []});
      case 'GET jobs/job1':
        if (pollsUntilDone-- > 0) {
          return _json(200, {'id': 'job1', 'status': 'running', 'outputs': []});
        }
        return _json(200, {
          'id': 'job1',
          'status': 'succeeded',
          'outputs': [
            {'name': 'image.jpg', 'kind': 'image', 'url': '/v1/apps/shop/reminders/blobs/t'},
          ],
        });
      case 'POST purchases':
        return _json(200, {'purchase': body['purchase'], 'held': true});
      case 'POST me/purchases':
        return _json(200, {'plan': 'pro'});
    }
    return _json(404, {'code': 'not_found', 'message': 'no $path'});
  });
}

void main() {
  late DateTime now;
  late FakeApp fake;
  late MemoryStorage storage;
  final waits = <Duration>[];

  AppBackend make({AppStorage? kept, String? platform}) => AppBackend(
    handle: 'shop',
    app: 'reminders',
    storage: kept ?? storage,
    platform: platform,
    client: fake.client,
    clock: () => now,
    sleep: (d) async {
      waits.add(d);
      now = now.add(d);
    },
  );

  setUp(() {
    now = DateTime.utc(2026, 11, 7, 12);
    fake = FakeApp(() => now);
    storage = MemoryStorage();
    waits.clear();
  });

  test('the install is made once, kept, and renewed when it is about to end', () async {
    final b = make();
    await b.state('seen', StateOwner.install).put('last', 1);
    await b.state('seen', StateOwner.install).put('last', 2);
    expect(fake.installs, 1);
    expect(fake.to('PUT', 'state/seen/last').map((c) => c.headers['authorization']), [
      'Bearer install-1',
      'Bearer install-1',
    ]);

    // A new run finds the install in storage.
    await make().state('seen', StateOwner.install).put('last', 3);
    expect(fake.installs, 1);

    // Within a day of its end it is renewed, presenting the old token.
    now = now.add(const Duration(days: 29, hours: 12));
    await make().state('seen', StateOwner.install).put('last', 4);
    expect(fake.installs, 2);
    expect(fake.to('POST', 'installs').last.headers['authorization'], 'Bearer install-1');
  });

  test('every request says what it runs on, the install it makes too', () async {
    final b = make(platform: 'ios');
    await b.state('seen', StateOwner.install).put('last', 1);
    expect(fake.to('POST', 'installs').single.headers['x-app-platform'], 'ios');
    expect(fake.to('PUT', 'state/seen/last').single.headers['x-app-platform'], 'ios');

    // Not given, it is the platform the test runs on: one of the six the backend knows, on a
    // desktop or a server.
    expect(
      make().platform,
      anyOf(isNull, isIn(['ios', 'android', 'web', 'macos', 'windows', 'linux'])),
    );
  });

  test(
    'an install the backend no longer knows is made again, and the call goes once more',
    () async {
      final b = make();
      await b.state('seen', StateOwner.install).put('last', 1);
      fake.forgetFirstInstall = true;
      final item = await b.state('seen', StateOwner.install).put('last', 2);
      expect(item.value, 2);
      expect(fake.installs, 2);
      expect(fake.to('PUT', 'state/seen/last').last.headers['authorization'], 'Bearer install-2');
    },
  );

  test('a user signs in with a mailed code and is signed in on the next run too', () async {
    final b = make();
    await b.startEmailSignIn('ada@example.com', locale: 'nl');
    expect(jsonDecode(fake.to('POST', 'auth/email/start').single.body), {
      'email': 'ada@example.com',
      'locale': 'nl',
    });
    expect(
      fake.to('POST', 'auth/email/start').single.headers['authorization'],
      'Bearer install-1',
      reason: 'sign-in is an install\'s',
    );

    await expectLater(
      b.verifyEmailCode('ada@example.com', '000000'),
      throwsA(isA<YourGlobalAppError>().having((e) => e.code, 'code', 'app_code_invalid')),
    );
    final s = await b.verifyEmailCode('ada@example.com', '123456');
    expect(s.email, 'ada@example.com');
    expect(s.newUser, isTrue);
    expect(await b.me(), containsPair('email', 'ada@example.com'));
    expect(fake.to('GET', 'me').single.headers['authorization'], 'Bearer access-1');

    final next = make();
    await next.load();
    expect(next.session?.id, 'u1');
    expect(await next.me(), containsPair('id', 'u1'));
  });

  test('storage that could not be read is read again, and the user is still signed in', () async {
    final b = make();
    await b.startEmailSignIn('ada@example.com');
    await b.verifyEmailCode('ada@example.com', '123456');

    final phone = LockedStorage(storage);
    final next = make(kept: phone);
    await expectLater(next.load(), throwsA(isA<Locked>()));
    await expectLater(next.me(), throwsA(isA<Locked>()));
    phone.locked = false;
    expect(await next.me(), containsPair('id', 'u1'));
    expect(next.session?.id, 'u1');
    expect(fake.installs, 1, reason: 'no new install takes the place of the one that was kept');
  });

  test('Apple sends the identity token and the raw nonce', () async {
    final s = await make().signInWithApple('apple.jwt', 'raw-nonce');
    expect(s.id, 'u1');
    expect(jsonDecode(fake.to('POST', 'auth/apple').single.body), {
      'id_token': 'apple.jwt',
      'nonce': 'raw-nonce',
    });
  });

  test(
    'Google sends the token alone, and the mailed code with it when the backend asked for one',
    () async {
      final b = make();
      await b.signInWithGoogle('google.jwt');
      await b.signInWithGoogle('google.jwt', code: '123456');
      expect(fake.to('POST', 'auth/google').map((c) => jsonDecode(c.body)), [
        {'id_token': 'google.jwt'},
        {'id_token': 'google.jwt', 'code': '123456'},
      ]);
    },
  );

  test('an access token about to end is renewed first, and the new pair is kept', () async {
    final b = make();
    await b.verifyEmailCode('ada@example.com', '123456');
    now = now.add(const Duration(seconds: 3590));
    await b.me();
    expect(fake.refreshes, 1);
    expect(fake.to('GET', 'me').last.headers['authorization'], 'Bearer access-2');
    expect(jsonDecode((await storage.read('yg.session'))!)['refresh_token'], 'refresh-2');
  });

  test('a refused access token is renewed once and the call goes again', () async {
    final b = make();
    await b.verifyEmailCode('ada@example.com', '123456');
    fake.access = 'revoked'; // the backend no longer knows the token the app holds
    expect(await b.me(), containsPair('id', 'u1'));
    expect(fake.refreshes, 1);
    expect(fake.to('GET', 'me').length, 2);
  });

  test('a sign-in that has ended is gone, and the call says so', () async {
    final b = make();
    await b.verifyEmailCode('ada@example.com', '123456');
    now = now.add(const Duration(hours: 2));
    fake.refuseRefresh = true;
    await expectLater(
      b.me(),
      throwsA(isA<YourGlobalAppError>().having((e) => e.status, 'status', 401)),
    );
    expect(b.session, isNull);
    expect(await storage.read('yg.session'), isNull);
  });

  test('a call that needs a user asks nothing of the backend when nobody is signed in', () async {
    final b = make();
    await expectLater(
      b.me(),
      throwsA(isA<YourGlobalAppError>().having((e) => e.code, 'code', 'app_not_signed_in')),
    );
    expect(fake.calls, isEmpty);
  });

  test('a state collection reads, writes, pages and removes a user\'s keys', () async {
    final b = make();
    await b.verifyEmailCode('ada@example.com', '123456');
    final notes = b.state('notes', StateOwner.user);
    expect(await notes.get('n1'), isNull);
    final put = await notes.put('n1', {'t': 'hello'});
    expect(put.value, {'t': 'hello'});
    expect((await notes.get('n1'))?.value, {'t': 'hello'});
    final page = await notes.list(prefix: 'n', limit: 5);
    expect(page.items.single.key, 'n1');
    expect(page.next, 'n1');
    expect(fake.to('GET', 'me/state/notes').single.url.queryParameters, {
      'prefix': 'n',
      'limit': '5',
    });
    await notes.delete('n1');
    expect(await notes.get('n1'), isNull);
  });

  test('a job is started and waited for until it is done', () async {
    final b = make();
    final started = await b.startJob('make', {'look': 'noir'});
    expect(started.id, 'job1');
    expect(started.done, isFalse);
    expect(jsonDecode(fake.to('POST', 'make').single.body), {'look': 'noir'});
    fake.pollsUntilDone = 2;
    final done = await b.waitForJob(started.id, every: const Duration(seconds: 3));
    expect(done.succeeded, isTrue);
    expect(done.outputs.single['name'], 'image.jpg');
    expect(waits, [const Duration(seconds: 3), const Duration(seconds: 3)]);

    fake.pollsUntilDone = 100;
    await expectLater(
      b.waitForJob('job1', every: const Duration(minutes: 1), timeout: const Duration(minutes: 3)),
      throwsA(isA<Exception>()),
    );
  });

  test('a purchase goes as the install, and a pass as the user', () async {
    final b = make();
    await b.verifyPurchase('hd', 'ios', 'signed.jws', subject: 'job1');
    expect(jsonDecode(fake.to('POST', 'purchases').single.body), {
      'purchase': 'hd',
      'platform': 'ios',
      'verification': 'signed.jws',
      'subject': 'job1',
    });
    expect(fake.to('POST', 'purchases').single.headers['authorization'], 'Bearer install-1');
    await b.verifyEmailCode('ada@example.com', '123456');
    expect(await b.redeemPass('pro', 'android', 'play-token'), containsPair('plan', 'pro'));
    expect(fake.to('POST', 'me/purchases').single.headers['authorization'], 'Bearer access-1');
  });

  test('a pack in the test store says who the tester is, and no other purchase does', () async {
    final b = make();
    await expectLater(
      b.verifyPurchase('hints', 'test', 'test-1'),
      throwsA(isA<YourGlobalAppError>().having((e) => e.code, 'code', 'app_not_signed_in')),
    );
    expect(fake.to('POST', 'purchases'), isEmpty);
    await b.verifyEmailCode('ada@example.com', '123456');
    await b.verifyPurchase('hints', 'test', 'test-1');
    final sent = fake.to('POST', 'purchases').single;
    expect(sent.headers['authorization'], 'Bearer install-1');
    expect(jsonDecode(sent.body), containsPair('access_token', 'access-1'));
    await b.verifyPurchase('hints', 'android', 'play-token');
    expect(fake.to('POST', 'purchases').last.body, isNot(contains('access')));
  });

  test('a phone is registered for the user, and signing out ends the sign-in everywhere', () async {
    final b = make();
    await b.verifyEmailCode('ada@example.com', '123456');
    await b.registerDevice('ios', 'apns-token', name: 'Ada\'s phone');
    expect(jsonDecode(fake.to('POST', 'devices').single.body), {
      'platform': 'ios',
      'push_token': 'apns-token',
      'name': 'Ada\'s phone',
    });
    await b.signOut();
    expect(b.session, isNull);
    expect(await storage.read('yg.session'), isNull);
    expect(jsonDecode(fake.to('POST', 'auth/logout').single.body), {'refresh_token': 'refresh-1'});
    expect(fake.to('POST', 'auth/logout').single.headers.containsKey('authorization'), isFalse);
  });

  test('calls made at once on a first run are one install', () async {
    final fake = FakeApp(DateTime.now);
    final app = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: _SlowStorage(),
      client: fake.client,
    );
    await Future.wait([
      app.packs(),
      app.packs(),
      app.sendEvents([AppEvent('app_open')]),
    ]);
    expect(fake.installs, 1);
    expect(
      fake.calls
          .where((c) => !c.url.path.endsWith('/installs'))
          .map((c) => c.headers['authorization'])
          .toSet(),
      {'Bearer install-1'},
    );
  });

  test('an install that is kept is found by calls made at once', () async {
    final fake = FakeApp(DateTime.now);
    final storage = _SlowStorage();
    await AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: storage,
      client: fake.client,
    ).packs();
    final next = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: storage,
      client: fake.client,
    );
    await Future.wait([next.packs(), next.packs()]);
    expect(fake.installs, 1);
  });

  test('a pack says how many are held, and an event what happened', () async {
    final fake = FakeApp(DateTime.now);
    final app = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: MemoryStorage(),
      client: fake.client,
    );
    final pack = (await app.packs()).single;
    expect((pack.purchase, pack.uses, pack.held), ('hints_small', 15, 2));
    expect(
      await app.sendEvents([
        AppEvent('app_error', props: {'kind': 'state'}, at: DateTime.utc(2026, 12, 21, 9)),
      ]),
      1,
    );
    expect(jsonDecode(fake.to('POST', 'events').single.body), {
      'events': [
        {
          'name': 'app_error',
          'at': '2026-12-21T09:00:00.000Z',
          'props': {'kind': 'state'},
        },
      ],
    });
    expect(await app.sendEvents([]), 0);
    expect(fake.to('POST', 'events').length, 1);
  });

  test('the install id is read from its token', () async {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'sid': 's', 'app': 'reminders', 'iid': 'abc123'})))
        .replaceAll('=', '');
    final client = MockClient(
      (req) async => req.url.path.endsWith('/installs')
          ? _json(201, {
              'token': 'yg1.$payload.mac',
              'expires_at': DateTime.now().add(const Duration(days: 30)).toUtc().toIso8601String(),
            })
          : _json(200, {'packs': []}),
    );
    final app = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: MemoryStorage(),
      client: client,
    );
    expect(app.installId, isNull);
    await app.packs();
    expect(app.installId, 'abc123');
  });

  test('a deleted install is forgotten here, and the next call makes another', () async {
    final fake = FakeApp(DateTime.now);
    final storage = MemoryStorage();
    final app = AppBackend(handle: 'shop', app: 'reminders', storage: storage, client: fake.client);
    await app.deleteInstall();
    expect(fake.calls, isEmpty, reason: 'there was no install to delete');
    await app.packs();
    await app.deleteInstall();
    expect(fake.to('DELETE', 'installs').single.headers['authorization'], 'Bearer install-1');
    expect(await storage.read('yg.install_token'), isNull);
    await app.packs();
    expect(fake.installs, 2);
  });

  test('a request nobody answers ends', () async {
    final app = AppBackend(
      handle: 'shop',
      app: 'reminders',
      storage: MemoryStorage(),
      client: MockClient((_) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 20),
    );
    await expectLater(app.packs(), throwsA(isA<TimeoutException>()));
  });
}

/// Storage that takes a moment, as a phone's does.
class _SlowStorage extends MemoryStorage {
  @override
  Future<String?> read(String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return super.read(key);
  }
}
