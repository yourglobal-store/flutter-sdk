// The document's reader: tolerant, and the paywall built into the app.
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';

import 'fake_host.dart';
import 'helpers.dart';

void main() {
  setUpAll(loadTestFonts);

  test('parse never throws, whatever the document holds', () {
    for (final junk in <Map<String, Object?>>[
      {},
      {'schema': 'one', 'steps': 'no', 'words': [], 'theme': 5},
      {
        'steps': [
          5,
          null,
          'x',
          {'body': 'no', 'foot': 7},
        ],
      },
      {
        'steps': [
          {
            'body': [
              5,
              {'type': 9},
              {'type': 'text', 'words': 4, 'when': 'oops'},
              {'type': 'stack', 'children': 'no'},
            ],
          },
        ],
      },
      {
        'words': {
          'en': 'no',
          'nl': {'a': 5, 'b': 'ok'},
        },
        'theme': {
          'accent': {'light': 'red', 'dark': 5},
        },
      },
    ]) {
      final d = PaywallDocument.parse(junk);
      expect(d.steps.length, lessThan(5));
    }
    expect(PaywallDocument.parse({}).drawable, isFalse);
    expect(
      PaywallDocument.parse({
        'words': {
          'nl': {'a': 5, 'b': 'ok'},
        },
      }).word('b', const Locale('nl')),
      'ok',
    );
    // A deep document stops at a depth rather than overflowing the stack.
    Object? deep = {'type': 'text', 'words': 'x'};
    for (var i = 0; i < 400; i++) {
      deep = {
        'type': 'stack',
        'children': [deep],
      };
    }
    expect(
      PaywallDocument.parse({
        'steps': [
          {
            'id': 'a',
            'body': [deep],
          },
        ],
      }).drawable,
      isTrue,
    );
  });

  test('an unknown component or property is kept as unknown and not drawn', () {
    final d = PaywallDocument.parse({
      'steps': [
        {
          'id': 's',
          'body': [
            {'type': 'text', 'words': 'a', 'sparkle': true},
            {'type': 'hologram', 'words': 'a'},
          ],
        },
      ],
    });
    final body = d.steps.single.body;
    expect(body[0].known, isTrue);
    expect(body[0].unknownProps, ['sparkle']);
    expect(body[1].known, isFalse);
    expect(body[1].type, 'hologram');
  });

  test('the schema this build draws', () {
    expect(supportedSchema, 1);
    final step = {'id': 'a', 'body': <Object?>[]};
    expect(
      PaywallDocument.parse({
        'schema': 1,
        'steps': [step],
      }).drawable,
      isTrue,
    );
    expect(
      PaywallDocument.parse({
        'schema': 2,
        'steps': [step],
      }).drawable,
      isFalse,
    );
    expect(PaywallDocument.parse({'schema': 1, 'steps': <Object?>[]}).drawable, isFalse);
  });

  test(
    'the built-in paywall is the "one price" layout in English and Dutch, with no example addresses',
    () {
      final d = PaywallDocument.builtIn();
      expect(d.drawable, isTrue);
      expect(d.words.keys, containsAll(['en', 'nl']));
      final text = jsonEncode([
        for (final s in d.steps)
          for (final n in [...s.body, ...s.foot]) _dump(n),
      ]);
      expect(text, isNot(contains('example.com')));
      expect(
        text,
        isNot(contains('"terms"')),
        reason: 'no terms button unless the app gives its address',
      );
      expect(text, isNot(contains('"privacy"')));
      final layoutDoc = layout('one_price').document;
      // The same screens as the starting layout: its words and its order of components.
      expect(d.words['en']!['title'], layoutDoc.words['en']!['title']);
      expect(d.words['nl']!['lead'], layoutDoc.words['nl']!['lead']);
      expect(
        [for (final n in d.steps.single.body) n.type],
        [for (final n in layoutDoc.steps.single.body) n.type],
      );

      final withUrls = PaywallDocument.builtIn(
        termsUrl: Uri.parse('https://app.example/terms'),
        privacyUrl: Uri.parse('https://app.example/privacy'),
      );
      expect(
        jsonEncode([for (final n in withUrls.steps.single.foot) _dump(n)]),
        allOf(contains('https://app.example/terms'), contains('https://app.example/privacy')),
      );
      // An address that is not https is not carried.
      final plain = PaywallDocument.builtIn(termsUrl: Uri.parse('http://app.example/terms'));
      expect(
        jsonEncode([for (final n in plain.steps.single.foot) _dump(n)]),
        isNot(contains('app.example')),
      );
    },
  );

  testWidgets('the built-in paywall draws, in Dutch too', (tester) async {
    final host = FakePaywallHost(selected: 'month', packages: packagesOf(['month']));
    await pumpPaywall(tester, PaywallDocument.builtIn(), host);
    expect(find.text('Get Plus'), findsOneWidget);
    expect(find.text('Restore purchases'), findsOneWidget);
    expect(find.text('Terms'), findsNothing);
    await pumpPaywall(tester, PaywallDocument.builtIn(), host, locale: const Locale('nl'));
    expect(find.text('Neem Plus'), findsOneWidget);
    expect(find.text('Aankopen herstellen'), findsOneWidget);
    expect(find.text('€4.99 per maand. Wordt elke maand verlengd tot je opzegt.'), findsOneWidget);
  });

  testWidgets(
    'a document this build cannot draw is replaced by the built-in one, not a blank screen',
    (tester) async {
      final newer = PaywallDocument.parse({
        'schema': 7,
        'steps': [
          {'id': 'a', 'body': []},
        ],
      });
      await pumpPaywall(tester, newer, FakePaywallHost(selected: 'month'));
      expect(find.text('Get Plus'), findsOneWidget);
    },
  );

  testWidgets('right-to-left and a width limit', (tester) async {
    await pumpPaywall(
      tester,
      PaywallDocument.builtIn(),
      FakePaywallHost(selected: 'month'),
      size: const Size(1000, 1000),
    );
    final width = tester.getSize(find.text('Get Plus')).width;
    expect(
      width,
      lessThanOrEqualTo(520),
      reason: 'the content is no wider than 560 less its padding',
    );
  });
}

Object? _dump(PaywallNode n) => {
  'type': n.type,
  ...n.props,
  'children': [for (final c in n.children) _dump(c)],
};
