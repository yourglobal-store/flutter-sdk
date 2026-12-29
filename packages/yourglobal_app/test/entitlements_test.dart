import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:yourglobal_app/yourglobal_app.dart';

import 'support/signer.dart';

http.Response _json(int status, Object? body, {Map<String, String> headers = const {}}) =>
    http.Response(
      body == null ? '' : jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...headers},
    );

/// A phone with a user signed in, whose server answers entitlements as [answer] says, and a clock
/// the test moves.
class Phone {
  Phone({required this.signer, List<EntitlementKey>? keys, DateTime? start, MemoryStorage? storage})
    : clock = start ?? DateTime.utc(2027, 1, 10, 12),
      keys = keys ?? [signer.key],
      storage = storage ?? MemoryStorage() {
    answer = (n) => signed(n);
  }

  final TestSigner signer;
  final List<EntitlementKey> keys;
  DateTime clock;
  final MemoryStorage storage;
  late Object? Function(String nonce) answer;
  int status = 200;
  bool down = false;
  String user = 'u1';

  AppBackend get backend => _backend ??= AppBackend(
    handle: 'shop',
    app: 'reminders',
    storage: storage,
    clock: () => clock,
    entitlementKeys: keys,
    client: MockClient((req) async {
      final path = req.url.path.replaceFirst('/v1/apps/shop/reminders/', '');
      switch ('${req.method} $path') {
        case 'POST installs':
          return _json(201, {
            'token': 'install-1',
            'expires_at': clock.add(const Duration(days: 30)).toIso8601String(),
          });
        case 'POST auth/email/verify':
          return _json(200, {
            'access_token': 'a',
            'refresh_token': 'r',
            'expires_in': 36000000,
            'user': {'id': user},
          });
        case 'GET me/entitlements':
          if (down) throw http.ClientException('no network');
          if (status != 200) return _json(status, {'code': 'app_down', 'message': 'down'});
          return _json(200, answer(req.url.queryParameters['nonce']!));
      }
      return _json(404, {'code': 'app_not_found'});
    }),
  );
  AppBackend? _backend;

  Future<void> signIn() => backend.verifyEmailCode('ada@example.com', '123456');

  /// A new process on the same storage and keys.
  Phone restarted() =>
      Phone(signer: signer, keys: keys, start: clock, storage: storage)..user = user;

  Map<String, Object?> signed(
    String nonce, {
    Map<String, Map<String, Object?>>? plans,
    DateTime? refreshBy,
    String? user,
    DateTime? at,
    String? keyId,
    TestSigner? by,
    int? format,
  }) => (by ?? signer).answer(
    handle: 'shop',
    app: 'reminders',
    user: user ?? this.user,
    nonce: nonce,
    signedAt: at ?? clock,
    refreshBy: refreshBy ?? clock.add(const Duration(days: 20)),
    plans: plans ?? {'plus': plan(until: '2027-01-30T12:00:00Z')},
    keyId: keyId,
    format: format,
  );
}

void main() {
  final signer = TestSigner(7, 'ent-a');

  test('entitlements: a signed answer is read and the plan is active', () async {
    final p = Phone(signer: signer);
    await p.signIn();
    final v = await p.backend.entitlements();
    expect(v.fresh, isTrue);
    expect(v.isActive('plus'), isTrue);
    expect(v.isActive('pro'), isFalse);
    expect(v['plus']!.store, 'google');
    expect(v.activePlans, ['plus']);
  });

  group('a price rise', () {
    const rise = {
      'at': '2027-03-03T00:00:00Z',
      'price_milli': 5990,
      'currency': 'EUR',
      'needs_consent': true,
    };

    test(
      'entitlements: a price rise the server signed is read, with its date, its price and whether the user must agree',
      () async {
        final p = Phone(signer: signer);
        p.answer = (n) => p.signed(
          n,
          plans: {'plus': plan(until: '2027-03-03T00:00:00Z', priceChange: rise)},
        );
        await p.signIn();
        final c = (await p.backend.entitlements())['plus']!.priceChange!;
        expect(c.at, '2027-03-03T00:00:00Z');
        expect(c.atTime, DateTime.utc(2027, 3, 3));
        expect(c.priceMilli, 5990);
        expect(c.currency, 'EUR');
        expect(c.needsConsent, isTrue);
        expect(c.price, 5.99);
        // A rise the store has not dated yet is a rise too.
        p.answer = (n) => p.signed(
          n,
          plans: {
            'plus': plan(
              until: '2027-03-03T00:00:00Z',
              priceChange: {'price_milli': 5990, 'currency': 'EUR', 'needs_consent': false},
            ),
          },
        );
        final u = (await p.backend.entitlements(refresh: true))['plus']!.priceChange!;
        expect(u.at, isEmpty);
        expect(u.needsConsent, isFalse);
      },
    );

    test(
      'entitlements: a proxy that hides a rise, makes one up or softens it is refused: the rise is in the signed text',
      () async {
        Future<void> tampered(
          Map<String, Object?> Function(Map<String, Object?> plus) edit, {
          bool signedWithRise = true,
        }) async {
          final p = Phone(signer: signer);
          // Signed for the nonce the phone sent, then changed on the way: the only thing wrong with
          // it is the changed word.
          p.answer = (n) {
            final good = p.signed(
              n,
              plans: {
                'plus': plan(
                  until: '2027-03-03T00:00:00Z',
                  priceChange: signedWithRise ? rise : null,
                ),
              },
            );
            final plus = Map<String, Object?>.of(
              (good['entitlements'] as Map)['plus'] as Map<String, Object?>,
            );
            return Map<String, Object?>.of(good)..['entitlements'] = {'plus': edit(plus)};
          };
          await p.signIn();
          final v = await p.backend.entitlements();
          expect(v.refusal, EntitlementRefusal.badSignature);
          expect(v.isActive('plus'), isFalse);
        }

        await tampered((e) => e..remove('price_change'));
        await tampered((e) => e..['price_change'] = rise, signedWithRise: false);
        await tampered((e) => e..['price_change'] = {...rise, 'needs_consent': false});
        await tampered((e) => e..['price_change'] = {...rise, 'price_milli': 4990});
        await tampered((e) => e..['price_change'] = {...rise, 'at': '2027-06-03T00:00:00Z'});
      },
    );

    test('entitlements: a rise half written is a malformed answer, not no rise', () async {
      for (final bad in <Object?>[
        {'price_milli': '5990', 'currency': 'EUR', 'needs_consent': true},
        {'price_milli': 5990, 'currency': 'EURO', 'needs_consent': true},
        {'price_milli': 5990, 'currency': 'EUR'},
        {'price_milli': -1, 'currency': 'EUR', 'needs_consent': true},
        'soon',
      ]) {
        final p = Phone(signer: signer);
        p.answer = (n) {
          final good = p.signed(n, plans: {'plus': plan(until: '2027-03-03T00:00:00Z')});
          ((good['entitlements'] as Map)['plus'] as Map)['price_change'] = bad;
          return good;
        };
        await p.signIn();
        final v = await p.backend.entitlements();
        expect(v.refusal, EntitlementRefusal.malformed, reason: '$bad');
        expect(v.isActive('plus'), isFalse);
      }
    });
  });

  test('entitlements: a tampered answer is refused and nothing is granted', () async {
    late final Phone p;
    p = Phone(signer: signer)
      ..answer = (n) {
        final body = p.signed(
          n,
          plans: {'plus': plan(active: false, state: 'expired', until: '2027-01-02T00:00:00Z')},
        );
        // A proxy turns the refusal into a pass.
        (body['entitlements'] as Map)['plus'] = plan(until: '2027-02-02T00:00:00Z');
        return body;
      };
    await p.signIn();
    final v = await p.backend.entitlements();
    expect(v.refusal, EntitlementRefusal.badSignature);
    expect(v.isActive('plus'), isFalse);
  });

  test(
    'entitlements: a tampered answer leaves the answer kept before it in use until its end',
    () async {
      final p = Phone(signer: signer);
      await p.signIn();
      expect((await p.backend.entitlements()).isActive('plus'), isTrue);
      p.answer = (n) => (p.signed(n)..['refresh_by'] = '2030-01-01T00:00:00Z');
      final v = await p.backend.entitlements();
      expect(v.refusal, EntitlementRefusal.badSignature);
      expect(
        v.isActive('plus'),
        isTrue,
        reason: 'the answer that verified is still the one in use',
      );
      expect(
        v.answer!.refreshBy,
        DateTime.utc(2027, 1, 30, 12),
        reason: 'and its end is its own, not the forged one',
      );
    },
  );

  test('entitlements: an answer signed by another key is refused (a swapped key)', () async {
    final other = TestSigner(9, 'ent-a'); // named like ours, made by somebody else
    late final Phone p;
    p = Phone(signer: signer)..answer = (n) => p.signed(n, by: other);
    await p.signIn();
    final v = await p.backend.entitlements();
    expect(v.refusal, EntitlementRefusal.badSignature);
    expect(v.isActive('plus'), isFalse);
  });

  test('entitlements: a key id the build does not carry is refused', () async {
    final other = TestSigner(9, 'ent-z');
    late final Phone p;
    p = Phone(signer: signer)..answer = (n) => p.signed(n, by: other);
    await p.signIn();
    expect((await p.backend.entitlements()).refusal, EntitlementRefusal.unknownKey);
  });

  test(
    'entitlements: a build with the spare key as well reads an answer signed by either',
    () async {
      final spare = TestSigner(8, 'ent-b');
      late final Phone p;
      p = Phone(signer: signer, keys: [signer.key, spare.key])
        ..answer = (n) => p.signed(n, by: spare);
      await p.signIn();
      expect((await p.backend.entitlements()).isActive('plus'), isTrue);
    },
  );

  test('entitlements: a build with no keys trusts nothing', () async {
    final p = Phone(signer: signer, keys: const []);
    await p.signIn();
    final v = await p.backend.entitlements();
    expect(v.refusal, EntitlementRefusal.noKeys);
    expect(v.isActive('plus'), isFalse);
  });

  test(
    'entitlements: an answer for another user, or an old answer played again, is refused',
    () async {
      late final Phone p;
      p = Phone(signer: signer)..answer = (n) => p.signed(n, user: 'someone-else');
      await p.signIn();
      expect((await p.backend.entitlements()).refusal, EntitlementRefusal.wrongUser);
      final old = p.signed('an-old-nonce-an-old-nonce');
      p.answer = (_) => old;
      expect((await p.backend.entitlements()).refusal, EntitlementRefusal.wrongNonce);
    },
  );

  test('entitlements: offline, the kept answer is used until refresh_by and not after', () async {
    late final Phone p;
    p = Phone(signer: signer)..answer = (n) => p.signed(n, refreshBy: DateTime.utc(2027, 1, 20));
    await p.signIn();
    await p.backend.entitlements();
    p.down = true;
    p.clock = DateTime.utc(2027, 1, 15);
    var v = await p.backend.entitlements();
    expect(v.offline, isTrue);
    expect(v.fresh, isFalse);
    expect(v.isActive('plus'), isTrue);
    p.clock = DateTime.utc(2027, 1, 20, 0, 0, 1);
    v = await p.backend.entitlements();
    expect(v.stale, isTrue);
    expect(v.isActive('plus'), isFalse);
  });

  test(
    'entitlements: a server that fails counts as offline, a refusal of the sign-in does not',
    () async {
      final p = Phone(signer: signer);
      await p.signIn();
      await p.backend.entitlements();
      p.status = 503;
      expect((await p.backend.entitlements()).isActive('plus'), isTrue);
      p.status = 403;
      await expectLater(p.backend.entitlements(), throwsA(isA<YourGlobalAppError>()));
    },
  );

  test(
    'entitlements: a clock set back before the latest server time seen makes the kept answer unusable',
    () async {
      final p = Phone(signer: signer);
      await p.signIn();
      await p.backend.entitlements();
      // The next day the phone starts offline with its clock set back a week.
      final later = p.restarted()..down = true;
      later.clock = DateTime.utc(2027, 1, 3);
      final v = await later.backend.entitlements();
      expect(v.clockUnknown, isTrue);
      expect(v.isActive('plus'), isFalse);
      expect(
        v.answer,
        isNotNull,
        reason: 'the answer is kept; it is the clock that cannot be believed',
      );
      // Reaching the server sets it right: the server's time is the time, whatever the phone says.
      later.down = false;
      later.answer = (n) =>
          later.signed(n, at: DateTime.utc(2027, 1, 10, 13), refreshBy: DateTime.utc(2027, 1, 30));
      final fresh = await later.backend.entitlements();
      expect(fresh.clockUnknown, isFalse);
      expect(fresh.isActive('plus'), isTrue);
    },
  );

  test(
    'entitlements: the clock is believed again once the phone is past the server time',
    () async {
      final p = Phone(signer: signer);
      await p.signIn();
      await p.backend.entitlements();
      final later = p.restarted()..down = true;
      later.clock = DateTime.utc(2027, 1, 12);
      final v = await later.backend.entitlements();
      expect(v.clockUnknown, isFalse);
      expect(v.isActive('plus'), isTrue);
    },
  );

  test(
    'entitlements: a plan with an end is judged by it, a grace is already counted by the server',
    () async {
      late final Phone p;
      p = Phone(signer: signer)
        ..answer = (n) => p.signed(
          n,
          refreshBy: DateTime.utc(2027, 2, 1),
          plans: {
            'plus': plan(until: '2027-01-12T00:00:00Z'),
            'pro': plan(
              until: '2027-01-09T00:00:00Z',
              state: 'grace',
              fixUrl: 'https://play.google.com/store/account/subscriptions',
            ),
          },
        );
      await p.signIn();
      await p.backend.entitlements();
      p.down = true;
      p.clock = DateTime.utc(2027, 1, 13);
      final v = await p.backend.entitlements();
      expect(v.isActive('plus'), isFalse);
      expect(v.isActive('pro'), isTrue);
      expect(v['pro']!.isGrace, isTrue);
      expect(v['pro']!.fixUrl, startsWith('https://play.google.com/'));
    },
  );

  test(
    'entitlements: nobody signed in has nothing, and signing out forgets what was kept',
    () async {
      final p = Phone(signer: signer);
      expect((await p.backend.entitlements()).answer, isNull);
      await p.signIn();
      await p.backend.entitlements();
      await p.backend.signOut();
      expect((await p.backend.entitlements(refresh: false)).answer, isNull);
      expect(await p.storage.read('yg.entitlements'), isNull);
    },
  );

  test('entitlements: what was kept belongs to the user who was signed in', () async {
    final p = Phone(signer: signer);
    await p.signIn();
    await p.backend.entitlements();
    final other = p.restarted()..user = 'u2';
    await other.signIn();
    final v = await other.backend.entitlements(refresh: false);
    expect(v.answer, isNull);
  });

  group('format 2: the trial', () {
    test('entitlements: the phone asks for format 2', () async {
      final seen = <String?>[];
      final p = Phone(signer: signer);
      final backend = AppBackend(
        handle: 'shop',
        app: 'reminders',
        storage: p.storage,
        clock: () => p.clock,
        entitlementKeys: p.keys,
        client: MockClient((req) async {
          final path = req.url.path.replaceFirst('/v1/apps/shop/reminders/', '');
          if (path == 'installs') {
            return _json(201, {
              'token': 't',
              'expires_at': p.clock.add(const Duration(days: 30)).toIso8601String(),
            });
          }
          if (path == 'auth/email/verify') {
            return _json(200, {
              'access_token': 'a',
              'refresh_token': 'r',
              'expires_in': 36000000,
              'user': {'id': 'u1'},
            });
          }
          seen.add(req.url.queryParameters['format']);
          return _json(200, p.signed(req.url.queryParameters['nonce']!));
        }),
      );
      await backend.verifyEmailCode('ada@example.com', '123456');
      await backend.entitlements();
      expect(seen, ['2']);
    });

    test('entitlements: a format 1 answer still verifies and has no trial', () async {
      final p = Phone(signer: signer);
      await p.signIn();
      final v = await p.backend.entitlements();
      expect(v.fresh, isTrue);
      expect(v['plus']!.trial, isEmpty);
      expect(v['plus']!.isTrial, isFalse);
      expect(v.answer!.raw.containsKey('format'), isFalse);
    });

    test('entitlements: a format 1 answer is not believed about a trial it did not sign', () async {
      final p = Phone(signer: signer);
      p.answer = (n) {
        final good = p.signed(n);
        final plus = Map<String, Object?>.of(
          (good['entitlements'] as Map)['plus'] as Map<String, Object?>,
        )..['trial'] = 'store';
        return Map<String, Object?>.of(good)..['entitlements'] = {'plus': plus};
      };
      await p.signIn();
      final v = await p.backend.entitlements();
      expect(v.refusal, isNull);
      expect(v['plus']!.isTrial, isFalse);
    });

    test('entitlements: a format 2 answer verifies and reads each plan\'s trial', () async {
      final p = Phone(signer: signer);
      p.answer = (n) => p.signed(
        n,
        format: 2,
        plans: {
          'plus': plan(
            until: '2027-01-12T12:00:00Z',
            trial: 'platform',
            renews: false,
            store: 'grant',
          ),
          'pro': plan(until: '2027-01-12T12:00:00Z', trial: 'store'),
          'team': plan(until: '2027-01-30T12:00:00Z', trial: ''),
        },
      );
      await p.signIn();
      final v = await p.backend.entitlements();
      expect(v.refusal, isNull);
      expect(v.fresh, isTrue);
      expect(v['plus']!.isPlatformTrial, isTrue);
      expect(v['plus']!.isStoreTrial, isFalse);
      expect(v['plus']!.isTrial, isTrue);
      expect(v['pro']!.isStoreTrial, isTrue);
      expect(v['pro']!.trial, 'store');
      expect(v['team']!.isTrial, isFalse);
      // Kept, and read again after a restart: the stored body is a format 2 one.
      final again = await p.restarted().backend.entitlements(refresh: false);
      expect(again['pro']!.isStoreTrial, isTrue);
    });

    test('entitlements: a format 2 answer with a changed trial is refused', () async {
      Future<void> tampered(String signedTrial, String sentTrial) async {
        final p = Phone(signer: signer);
        p.answer = (n) {
          final good = p.signed(
            n,
            format: 2,
            plans: {'plus': plan(until: '2027-01-12T12:00:00Z', trial: signedTrial)},
          );
          final plus = Map<String, Object?>.of(
            (good['entitlements'] as Map)['plus'] as Map<String, Object?>,
          )..['trial'] = sentTrial;
          return Map<String, Object?>.of(good)..['entitlements'] = {'plus': plus};
        };
        await p.signIn();
        final v = await p.backend.entitlements();
        expect(v.refusal, EntitlementRefusal.badSignature);
        expect(v.isActive('plus'), isFalse);
      }

      await tampered('platform', 'store');
      await tampered('store', '');
      await tampered('', 'platform');
    });

    test(
      'entitlements: format 2 needs a trial on every plan, and any other format is a bad answer',
      () async {
        Future<void> refused(Map<String, Object?> Function(Map<String, Object?> good) edit) async {
          final p = Phone(signer: signer);
          p.answer = (n) => edit(
            p.signed(
              n,
              format: 2,
              plans: {'plus': plan(until: '2027-01-12T12:00:00Z', trial: 'store')},
            ),
          );
          await p.signIn();
          expect((await p.backend.entitlements()).refusal, EntitlementRefusal.malformed);
        }

        await refused((g) => Map<String, Object?>.of(g)..['format'] = 3);
        await refused((g) => Map<String, Object?>.of(g)..['format'] = 1);
        await refused((g) => Map<String, Object?>.of(g)..['format'] = '2');
        await refused(
          (g) =>
              Map<String, Object?>.of(g)
                ..['entitlements'] = {'plus': plan(until: '2027-01-12T12:00:00Z')},
        );
      },
    );

    test('entitlements: a v2 answer cannot be passed off as v1, nor the other way', () async {
      final p = Phone(signer: signer);
      p.answer = (n) => Map<String, Object?>.of(
        p.signed(
          n,
          format: 2,
          plans: {'plus': plan(until: '2027-01-12T12:00:00Z', trial: 'store')},
        ),
      )..remove('format');
      await p.signIn();
      // Without `format` the text is the v1 one, which a v2 signature does not cover.
      expect((await p.backend.entitlements()).refusal, EntitlementRefusal.badSignature);
      final q = Phone(signer: signer);
      q.answer = (n) => Map<String, Object?>.of(q.signed(n))..['format'] = 2;
      await q.signIn();
      expect((await q.backend.entitlements()).refusal, isNotNull);
    });

    test('entitlements: the v2 text ends each plan\'s line with trial= and a dash for none', () {
      final body = signer.answer(
        handle: 'shop',
        app: 'reminders',
        user: 'u1',
        nonce: 'n',
        signedAt: DateTime.utc(2027, 1, 10),
        refreshBy: DateTime.utc(2027, 1, 20),
        format: 2,
        plans: {
          'plus': plan(trial: 'store'),
          'pro': plan(trial: ''),
        },
      );
      final lines = entitlementText(body, handle: 'shop', app: 'reminders')!.split('\n');
      expect(lines.first, 'yourglobal.store entitlements v2');
      expect(
        lines.where((l) => l.startsWith('entitlement: plus')).single,
        endsWith(' price_change=- trial=store'),
      );
      expect(
        lines.where((l) => l.startsWith('entitlement: pro')).single,
        endsWith(' price_change=- trial=-'),
      );
    });
  });

  group('the server fixture', () {
    final file = File('test/fixtures/app-entitlements.fixture.json');
    // Written by the server's own test: the bytes a real server signed, so the two sides cannot
    // drift in how the text is made.
    test('entitlements: the text and signature the server made verify here', () {
      final f = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final parts = (f['app'] as String).split('/');
      final body = {
        for (final k in [
          'entitlements',
          'user',
          'nonce',
          'signed_at',
          'refresh_by',
          'key_id',
          'signature',
        ])
          k: f[k],
      };
      final v = EntitlementVerifier(
        handle: parts[0],
        app: parts[1],
        keys: [EntitlementKey(f['key_id'] as String, f['public_key'] as String)],
      );
      expect(entitlementText(body, handle: parts[0], app: parts[1]), f['text']);
      final a = v.verify(body, user: f['user'] as String, nonce: f['nonce'] as String);
      expect(a.keyId, f['key_id']);
      // The example carries a signed rise of the price, read whole.
      expect(
        a.byName['team']!.priceChange,
        const PriceChange(
          at: '2027-03-03T00:00:00Z',
          priceMilli: 5990,
          currency: 'EUR',
          needsConsent: true,
        ),
      );
      expect(a.byName['plus']!.priceChange, isNull);
      // One changed word and it is no longer the server's.
      final forged = Map<String, Object?>.of(body)..['user'] = 'someone-else';
      expect(() => v.verify(forged), throwsA(isA<EntitlementRefused>()));
    }, skip: file.existsSync() ? false : 'the fixture is not there');

    final file2 = File('test/fixtures/app-entitlements.fixture.v2.json');
    test(
      'entitlements: the format 2 text and signature the server made verify here, and each plan\'s trial reads as written',
      () {
        final f = jsonDecode(file2.readAsStringSync()) as Map<String, Object?>;
        final parts = (f['app'] as String).split('/');
        final body = {
          for (final k in [
            'format',
            'entitlements',
            'user',
            'nonce',
            'signed_at',
            'refresh_by',
            'key_id',
            'signature',
          ])
            k: f[k],
        };
        final v = EntitlementVerifier(
          handle: parts[0],
          app: parts[1],
          keys: [EntitlementKey(f['key_id'] as String, f['public_key'] as String)],
        );
        expect(entitlementText(body, handle: parts[0], app: parts[1]), f['text']);
        final a = v.verify(body, user: f['user'] as String, nonce: f['nonce'] as String);
        expect(a.keyId, f['key_id']);
        expect(a.byName['team']!.trial, 'store');
        expect(a.byName['team']!.isStoreTrial, isTrue);
        expect(a.byName['lifetime']!.trial, 'platform');
        expect(a.byName['lifetime']!.isPlatformTrial, isTrue);
        expect(a.byName['plus']!.trial, isEmpty);
        expect(a.byName['pro']!.trial, isEmpty);
        expect(a.byName['team']!.priceChange, isNotNull);
        // One changed trial and it is no longer the server's.
        final forged = jsonDecode(jsonEncode(body)) as Map<String, Object?>;
        ((forged['entitlements'] as Map)['team'] as Map)['trial'] = 'platform';
        expect(() => v.verify(forged), throwsA(isA<EntitlementRefused>()));
      },
      skip: file2.existsSync() ? false : 'the fixture is not there',
    );
  });
}
