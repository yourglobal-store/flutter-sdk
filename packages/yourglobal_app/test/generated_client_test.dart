import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

import 'fixtures/reminders_client.dart';

// fixtures/reminders_client.dart is what `yg app client --lang dart` writes for a small manifest (a
// test of `yg` keeps it so). These tests run it against the backend's routes as a fake answers
// them: the names the manifest gave are the calls the backend sees.

http.Response _json(int status, Object? body) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

class Fake {
  final List<http.Request> calls = [];

  http.Request one(String method, String path) => calls.singleWhere(
    (c) => c.method == method && c.url.toString().endsWith('/v1/apps/shop/reminders/$path'),
  );

  MockClient get client => MockClient((req) async {
    calls.add(req);
    final path = req.url.toString().split('/v1/apps/shop/reminders/').last;
    final body = req.body.isEmpty
        ? <String, Object?>{}
        : jsonDecode(req.body) as Map<String, Object?>;
    switch ('${req.method} ${path.split('?').first}') {
      case 'POST installs':
        return _json(201, {
          'token': 'install-1',
          'install_id': 'i1',
          'expires_at': DateTime.now().add(const Duration(days: 30)).toUtc().toIso8601String(),
        });
      case 'POST auth/email/verify':
        return _json(200, {
          'access_token': 'access-1',
          'refresh_token': 'refresh-1',
          'expires_in': 3600,
          'new_user': true,
          'user': {'id': 'u1', 'email': body['email']},
        });
      case 'GET config':
        return _json(200, {
          'contract': {'api_version': 2, 'min_app_version': 5, 'update_message': 'Please update.'},
          'values': {'price_note': 'Half price'},
          'experiments': {'paywall': 'cheaper'},
        });
      case 'PUT me/state/notes/a':
        return _json(200, {
          'key': 'a',
          'value': body['value'],
          'updated_at': '2026-11-08T10:00:00Z',
        });
      case 'GET state/drafts':
        return _json(200, {'items': [], 'next': ''});
      case 'POST make':
        return _json(202, {'id': 'job1', 'status': 'queued', 'outputs': []});
      case 'POST posters/p%2F1/kit':
        return _json(202, {'id': 'job2', 'status': 'queued', 'outputs': []});
      case 'POST purchases':
        return _json(200, {'purchase': body['purchase'], 'held': true});
      case 'POST events':
        return _json(200, {});
    }
    return _json(404, {'code': 'not_found', 'message': 'no $path'});
  });
}

RemindersClient _client(Fake fake) => RemindersClient(
  handle: 'shop',
  storage: MemoryStorage(),
  baseUri: Uri.parse('https://api.test'),
  client: fake.client,
);

void main() {
  test('a user\'s collection is reached as the user, an install\'s as the install', () async {
    final fake = Fake();
    final app = _client(fake);
    await app.verifyEmailCode('ada@example.com', '123456');

    final saved = await app.notes.put('a', {'title': 'Milk'});
    expect(saved.value, {'title': 'Milk'});
    final put = fake.one('PUT', 'me/state/notes/a');
    expect(put.headers['authorization'], 'Bearer access-1');
    expect(jsonDecode(put.body), {
      'value': {'title': 'Milk'},
    });

    final page = await app.drafts.list(limit: 5);
    expect(page.items, isEmpty);
    expect(page.next, isNull);
    final list = fake.calls.singleWhere((c) => c.url.path.endsWith('/state/drafts'));
    expect(list.headers['authorization'], 'Bearer install-1');
    expect(list.url.queryParameters, {'limit': '5'});
  });

  test('a route is a method, and an id in its path is one segment', () async {
    final fake = Fake();
    final app = _client(fake);
    expect((await app.startMake({'prompt': 'a cat'})).id, 'job1');
    expect(jsonDecode(fake.one('POST', 'make').body), {'prompt': 'a cat'});
    expect((await app.startPostersKit('p/1')).id, 'job2');
  });

  test(
    'the config is typed: values, the arm this install is in, and the oldest build served',
    () async {
      final app = _client(Fake());
      final config = await app.config();
      expect(config.values.priceNote, 'Half price');
      // A value the config does not carry is the manifest's own.
      expect(config.values.freeLimit, 3);
      expect(config.values.ratio, 0.5);
      expect(config.values.paywall, false);
      expect(config.values.classValue, r'A "quoted" $name\n');
      expect(config.arm(RemindersExperiment.paywall), 'cheaper');
      expect(config.updateMessage, 'Please update.');
      expect(config.updateRequired(4), isTrue);
      expect(config.updateRequired(5), isFalse);
    },
  );

  test('purchases and events are named by the manifest', () async {
    final fake = Fake();
    final app = _client(fake);
    await app.verifyPurchase(RemindersPurchase.premium, 'android', 'token-1');
    expect(jsonDecode(fake.one('POST', 'purchases').body), {
      'purchase': 'premium',
      'platform': 'android',
      'verification': 'token-1',
    });
    await app.track(RemindersEvent.appOpen, {'from': 'icon'});
    expect(jsonDecode(fake.one('POST', 'events').body), {
      'events': [
        {
          'name': 'app_open',
          'props': {'from': 'icon'},
        },
      ],
    });
  });
}
