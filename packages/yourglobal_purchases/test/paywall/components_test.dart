// All seventeen components together, the icon table, the editor's preview hooks (pick, highlight,
// step), screen readers, right-to-left, and large text.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/paywall/paywall_document.dart' show knownComponents;
import 'package:yourglobal_purchases/src/paywall/paywall_icons.dart' show paywallIcon;
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';
import 'helpers.dart';

final _png = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1f,
  0x15,
  0xc4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9c,
  0x63,
  0xf8,
  0xcf,
  0xc0,
  0xf0,
  0x1f,
  0x00,
  0x05,
  0x00,
  0x01,
  0xff,
  0x89,
  0x99,
  0x3d,
  0x1d,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4e,
  0x44,
  0xae,
  0x42,
  0x60,
  0x82,
]);

PaywallDocument fixture() => PaywallDocument.parse(
  (jsonDecode(File('test/paywall/fixtures/all_components.json').readAsStringSync()) as Map)
      .cast<String, Object?>(),
);

bool isSelected(WidgetTester tester, Finder f) =>
    tester.getSemantics(f).flagsCollection.isSelected == Tristate.isTrue;

void main() {
  setUpAll(loadTestFonts);

  testWidgets(
    'a document with all 18 components, an unknown one and an unknown property draws the rest, with no exception',
    (tester) async {
      final doc = fixture();
      final types = <String>{};
      void collect(PaywallNode n) {
        types.add(n.type);
        n.children.forEach(collect);
        for (final i in n.items) {
          i.children.forEach(collect);
        }
      }

      for (final n in [...doc.steps.single.body, ...doc.steps.single.foot]) {
        collect(n);
      }
      expect(knownComponents.length, 18);
      expect(types, containsAll(knownComponents.keys));
      expect(doc.steps.single.body.where((n) => !n.known).map((n) => n.type), ['hologram']);
      expect(doc.steps.single.body.expand((n) => n.unknownProps), ['sparkle']);

      final host = FakePaywallHost(packages: standardPackages(trial: true), selected: 'year');
      await pumpPaywall(
        tester,
        doc,
        host,
        size: const Size(390, 6000),
        assetImage: (a, {required dark}) => MemoryImage(_png),
        onPlayVideo: (_) {},
      );
      expect(tester.takeException(), isNull);
      final shown = allText(tester).toSet();
      for (final t in [
        'Everything, unlocked',
        'Your own plants, drawn by the app',
        'A lead line',
        'First feature',
        'with a note',
        'Second feature',
        'Today',
        'In five days',
        'A real customer said this',
        'Somebody',
        'Page one words',
        'Monthly perks',
        'Perk of the first tab',
        'Pay yearly',
        'Offer ends in',
        'Best value',
        'Start the free trial',
        'Restore purchases',
        'Terms',
        'Privacy',
        'Not now',
        'Already bought? Sign in',
      ]) {
        expect(shown, contains(t), reason: t);
      }
      expect(shown, isNot(contains('Never drawn')));
      expect(shown, isNot(contains('Pay on the web')), reason: 'not allowed here');
      expect(find.byType(Image), findsWidgets);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.byType(PageView), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsWidgets);
      expect(find.byType(Divider), findsNothing);
    },
  );

  test('every icon a paywall may name maps to a Material icon, and an unknown one is a dot', () {
    final names =
        ((jsonDecode(File('test/fixtures/app-paywall.json').readAsStringSync()) as Map)['icons']
                as List)
            .cast<String>();
    expect(names, isNotEmpty);
    for (final n in names) {
      expect(paywallIcons.containsKey(n), isTrue, reason: 'no icon for $n');
    }
    expect(
      paywallIcons.keys.toSet().difference(names.toSet()),
      isEmpty,
      reason: 'the table holds only names a paywall may use',
    );
  });

  testWidgets('an icon the table does not know is a dot', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: paywallIcon('nope', size: 24, colour: Colors.red),
      ),
    );
    expect(find.byType(Icon), findsNothing);
    expect(find.byType(DecoratedBox), findsOneWidget);
  });

  group('the editor preview', () {
    PaywallDocument doc() => miniDoc(
      words: {
        'en': {
          't': 'Title words',
          'u': 'Inside words',
          'f': 'A feature',
          'b': 'Button words',
          'ta': 'Tab one',
          'tb': 'Tab two',
          'tb1': 'Under tab two',
          'ta1': 'Under tab one',
          'u2': 'Last words',
          'x': 'Hidden by when',
          'h': 'Unknown thing',
          'foot': 'Foot words',
          'next': 'Next',
          'two': 'Second step',
        },
      },
      steps: [
        {
          'id': 'one',
          'body': [
            node('text', {'words': 't'}),
            node('stack', {
              'padding': 20,
              'children': [
                node('text', {'words': 'u'}),
                node('button', {'action': 'close', 'words': 'b'}),
              ],
            }),
            node('features', {
              'items': [
                {'icon': 'check', 'words': 'f'},
              ],
            }),
            node('tabs', {
              'items': [
                {
                  'words': 'ta',
                  'children': [
                    node('text', {'words': 'ta1'}),
                  ],
                },
                {
                  'words': 'tb',
                  'children': [
                    node('text', {'words': 'tb1'}),
                  ],
                },
              ],
            }),
            node('text', {
              'words': 'x',
              'when': {'field': 'country', 'op': 'is', 'value': 'ZZ'},
            }),
            node('hologram', {'words': 'h'}),
            node('text', {'words': 'u2'}),
          ],
          'foot': [
            node('text', {'words': 'foot'}),
            node('button', {'action': 'next', 'words': 'next'}),
          ],
        },
        {
          'id': 'two',
          'body': [
            node('text', {'words': 'two'}),
          ],
        },
      ],
    );

    testWidgets('a tap says the path of the deepest component and nothing else happens', (
      tester,
    ) async {
      final host = FakePaywallHost();
      final picked = <String>[];
      await pumpPaywall(tester, doc(), host, size: const Size(390, 1600), onPick: picked.add);
      for (final (text, path) in [
        ('Title words', 'steps[0].body[0]'),
        ('Inside words', 'steps[0].body[1].children[0]'),
        ('Button words', 'steps[0].body[1].children[1]'),
        ('A feature', 'steps[0].body[2].items[0]'),
        ('Tab two', 'steps[0].body[3].items[1]'),
        ('Foot words', 'steps[0].foot[0]'),
        ('Next', 'steps[0].foot[1]'),
      ]) {
        picked.clear();
        await tester.tap(find.text(text), warnIfMissed: false);
        await tester.pump();
        expect(picked, [path], reason: text);
      }
      // A tap on the stack's own padding is the stack.
      picked.clear();
      final stack = find
          .ancestor(of: find.text('Inside words'), matching: find.byType(Container))
          .first;
      await tester.tapAt(tester.getTopLeft(stack) + const Offset(3, 3));
      expect(picked, ['steps[0].body[1]']);
      // No close, no step, no purchase, no link.
      expect(host.calls, isEmpty);
      expect(find.text('Second step'), findsNothing);
      // Components that are not drawn are not there to pick: an unknown one, and one whose rule is
      // false.
      expect(find.text('Hidden by when'), findsNothing);
      expect(find.text('Unknown thing'), findsNothing);
      picked.clear();
      await tester.tap(find.text('Last words'), warnIfMissed: false);
      expect(picked, [
        'steps[0].body[6]',
      ], reason: 'the index is the document\'s, counting what is skipped');
    });

    testWidgets('a highlighted component is outlined, and a tab that holds it is shown', (
      tester,
    ) async {
      Finder outlines() => find.byWidgetPredicate(
        (w) => w is CustomPaint && w.foregroundPainter.runtimeType.toString() == '_OutlinePainter',
      );
      final host = FakePaywallHost();
      await pumpPaywall(tester, doc(), host, size: const Size(390, 1600));
      expect(outlines(), findsNothing);
      await pumpPaywall(
        tester,
        doc(),
        host,
        size: const Size(390, 1600),
        highlight: 'steps[0].body[0]',
      );
      expect(outlines(), findsOneWidget);
      expect(tester.getSize(outlines()), tester.getSize(find.text('Title words')));
      await pumpPaywall(
        tester,
        doc(),
        host,
        size: const Size(390, 1600),
        highlight: 'steps[0].body[3].items[1].children[0]',
      );
      expect(find.text('Under tab two'), findsOneWidget);
      expect(outlines(), findsOneWidget);
      // A path that is nothing draws nothing.
      await pumpPaywall(
        tester,
        doc(),
        host,
        size: const Size(390, 1600),
        highlight: 'steps[9].body[0]',
      );
      expect(outlines(), findsNothing);
    });

    testWidgets('the chosen step, and the view\'s own step buttons tell the caller', (
      tester,
    ) async {
      final host = FakePaywallHost();
      final steps = <int>[];
      await pumpPaywall(tester, doc(), host, step: 1, onStep: steps.add);
      expect(find.text('Second step'), findsOneWidget);
      expect(find.text('Title words'), findsNothing);
      await pumpPaywall(tester, doc(), host, onStep: steps.add);
      expect(find.text('Title words'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(steps, [1]);
      expect(find.text('Second step'), findsOneWidget);
      // A step that does not exist is the nearest one.
      await pumpPaywall(tester, doc(), host, step: 40);
      expect(find.text('Second step'), findsOneWidget);
    });
  });

  testWidgets(
    'screen readers: headings, buttons, the selected package, the image description and the purchase',
    (tester) async {
      final doc = miniDoc(
        body: [
          node('text', {'role': 'title', 'words': 'title'}),
          node('text', {'role': 'heading', 'words': 'close'}),
          node('image', {'asset': '/assets/${'a' * 64}/800', 'alt': 'alt'}),
          node('icon', {'icon': 'star'}),
          node('packages', {'layout': 'list', 'per_month': true}),
        ],
        foot: [
          node('purchase', {'words': 'buy', 'words_trial': 'trial'}),
          node('button', {'action': 'restore', 'words': 'restore'}),
        ],
        words: {
          'en': {
            'title': 'Get Plus',
            'close': 'Why Plus',
            'alt': 'The app on a phone',
            'buy': 'Continue',
            'trial': 'Start',
            'restore': 'Restore purchases',
          },
        },
      );
      final host = FakePaywallHost(selected: 'year');
      final handle = tester.ensureSemantics();
      await pumpPaywall(
        tester,
        doc,
        host,
        assetImage: (a, {required dark}) => MemoryImage(_png),
        size: const Size(390, 1400),
      );
      expect(tester.getSemantics(find.text('Get Plus')).flagsCollection.isHeader, isTrue);
      expect(tester.getSemantics(find.text('Why Plus')).flagsCollection.isHeader, isTrue);
      expect(find.bySemanticsLabel('The app on a phone'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('The app on a phone')).flagsCollection.isImage,
        isTrue,
      );
      expect(tester.getSemantics(find.text('Continue')).flagsCollection.isButton, isTrue);
      expect(tester.getSemantics(find.text('Restore purchases')).flagsCollection.isButton, isTrue);
      expect(
        find.bySemanticsLabel(RegExp(r'^Yearly, .*€39\.99 a year, about €3\.33 a month')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel(RegExp('^Yearly'))).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel(RegExp('^Monthly'))).flagsCollection.isSelected,
        Tristate.isFalse,
      );
      // A decorative icon is not read.
      expect(find.bySemanticsLabel(RegExp('star', caseSensitive: false)), findsNothing);
      // A purchase that is open says so to a reader, as a button that is off.
      host.update(() => host.status = const PurchaseVerifying());
      await tester.pump();
      final open = tester.getSemantics(find.text('Checking your purchase…'));
      expect(open.flagsCollection.isButton, isTrue);
      expect(open.flagsCollection.isEnabled, Tristate.isFalse);
      handle.dispose();
    },
  );

  testWidgets('right to left: start is the right-hand side, and the text runs from the right', (
    tester,
  ) async {
    final doc = miniDoc(
      defaultLocale: 'ar',
      words: {
        'ar': {'a': 'مرحبا بك', 'b': 'زر', 'restore': 'استعادة'},
        'en': {'a': 'Welcome', 'b': 'Button', 'restore': 'Restore'},
      },
      body: [
        node('stack', {
          'align': 'start',
          'children': [
            node('text', {'words': 'a'}),
          ],
        }),
        node('stack', {
          'axis': 'row',
          'align': 'end',
          'children': [
            node('button', {'action': 'restore', 'look': 'plain', 'words': 'restore'}),
          ],
        }),
      ],
    );
    final host = FakePaywallHost();
    await pumpPaywall(tester, doc, host, locale: const Locale('ar'));
    expect(Directionality.of(tester.element(find.text('مرحبا بك'))), TextDirection.rtl);
    // Content is padded by 20 at both sides of a 390 window: start is the right edge, 370.
    expect(tester.getTopRight(find.text('مرحبا بك')).dx, closeTo(370, 1));
    expect(
      tester.getTopLeft(find.text('استعادة')).dx,
      lessThan(100),
      reason: 'end is the left in right-to-left',
    );
    await pumpPaywall(tester, doc, host, locale: const Locale('en'));
    expect(Directionality.of(tester.element(find.text('Welcome'))), TextDirection.ltr);
    expect(tester.getTopLeft(find.text('Welcome')).dx, closeTo(20, 1));
    expect(
      tester.getTopRight(find.text('Restore')).dx,
      greaterThan(290),
      reason: 'end is the right in left-to-right',
    );
  });

  for (final name in ['one_price', 'month_or_year', 'compare', 'steps']) {
    for (final tablet in [false, true]) {
      testWidgets(
        '200 percent text on $name at ${tablet ? 'tablet' : 'phone'} size draws with no overflow',
        (tester) async {
          final l = layout(name);
          final host = FakePaywallHost(
            packages: packagesOf(l.packages, trial: true),
            selected: l.packages.last,
          );
          await pumpPaywall(
            tester,
            l.document,
            host,
            size: tablet ? const Size(820, 1180) : const Size(390, 844),
            textScale: 2,
            brightness: tablet ? Brightness.dark : Brightness.light,
          );
          expect(tester.takeException(), isNull);
          // And in every state a purchase can be in.
          for (final status in <PurchaseStatus>[
            const PurchasePending(),
            const PurchaseDeferred(),
            const PurchaseRefused(attemptId: 'att_1'),
            const PurchaseNoStore(),
            const PurchaseEntitled(plan: 'Plus', provisional: true),
          ]) {
            host.update(() => host.status = status);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '$status');
          }
          host.update(() {
            host.status = const PurchaseIdle();
            host.productsLoaded = false;
          });
          await tester.pump(const Duration(seconds: 6));
          expect(tester.takeException(), isNull, reason: 'slow prices');
        },
      );
    }
  }
}
