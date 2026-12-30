// What a paywall holds besides its document: the app's own widget, a film, the figures that depend
// on today, and a sheet.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';
import 'helpers.dart';

Future<void> draw(
  WidgetTester tester,
  PaywallDocument document,
  FakePaywallHost host, {
  Map<String, WidgetBuilder> parts = const {},
  Widget Function(BuildContext, Uri)? player,
  void Function(String)? onPick,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: PaywallView(
        key: UniqueKey(),
        document: document,
        host: host,
        appParts: parts,
        videoPlayer: player,
        onPick: onPick,
        assetUrl: (a) => Uri.parse('https://shop.example$a'),
      ),
    ),
  );
}

/// Draws the text [v] and says what is on the screen, or null when it is left out.
Future<String?> said(WidgetTester tester, String v, FakePaywallHost host) async {
  await draw(
    tester,
    miniDoc(
      body: [
        node('text', {'words': 'v'}),
      ],
      words: {
        'en': {'v': 'is $v.'},
      },
    ),
    host,
  );
  final found = find.textContaining('is ').evaluate();
  return found.isEmpty ? null : (found.single.widget as Text).data;
}

const _trialWeek = StoreProduct(
  id: 'y',
  title: 'Y',
  price: '€39.99',
  rawPrice: 39.99,
  currencyCode: 'EUR',
  period: 'P1Y',
  intro: IntroOffer(kind: IntroKind.free, price: '', period: 'P1W', cycles: 2),
);

const _pass = PaywallPackage(
  id: 'pass',
  purchase: 'pass_30',
  plan: 'plus',
  days: 30,
  product: StoreProduct(
    id: 'p',
    title: 'Thirty days of Plus',
    price: '€4.99',
    rawPrice: 4.99,
    currencyCode: 'EUR',
  ),
);

void main() {
  final own = miniDoc(
    body: [
      node('app_part', {'name': 'plants', 'words': 'instead'}),
    ],
    foot: [
      node('purchase', {'words': 'buy'}),
    ],
    words: {
      'en': {'instead': 'Keep all your plants', 'buy': 'Continue'},
    },
  );

  testWidgets('the app draws its own part; without one the words stand in for it', (tester) async {
    await draw(
      tester,
      own,
      FakePaywallHost(),
      parts: {'plants': (_) => const Text('Monstera, Ficus and 12 more')},
    );
    expect(find.text('Monstera, Ficus and 12 more'), findsOneWidget);
    expect(find.text('Keep all your plants'), findsNothing);

    await draw(tester, own, FakePaywallHost());
    expect(find.text('Keep all your plants'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('a part of the app that throws leaves the paywall standing', (tester) async {
    await draw(
      tester,
      own,
      FakePaywallHost(),
      parts: {'plants': (_) => throw StateError('no plants')},
    );
    expect(tester.takeException(), isA<StateError>(), reason: 'the developer hears of it');
    expect(find.text('Keep all your plants'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('a part of the app has a height it cannot pass, a list too', (tester) async {
    await draw(
      tester,
      own,
      FakePaywallHost(),
      parts: {
        'plants': (_) => ListView(
          key: const Key('list'),
          children: [for (var i = 0; i < 80; i++) Text('plant $i')],
        ),
      },
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const Key('list'))).height, 420);
  });

  testWidgets('the editor sees where the part goes, by its name', (tester) async {
    final picked = <String>[];
    await draw(tester, own, FakePaywallHost(), onPick: picked.add);
    expect(find.text('plants'), findsOneWidget);
    await tester.tap(find.text('plants'), warnIfMissed: false);
    expect(picked, ['steps[0].body[0]']);
  });

  testWidgets('a film plays in the paywall when the app hands in a player', (tester) async {
    final film = miniDoc(
      body: [
        node('video', {'asset': '/assets/ab/800', 'alt': 'a'}),
      ],
      words: {
        'en': {'a': 'A tour'},
      },
    );
    final host = FakePaywallHost();
    Uri? played;
    await draw(
      tester,
      film,
      host,
      player: (_, url) {
        played = url;
        return const Text('playing');
      },
    );
    expect(find.text('playing'), findsNothing, reason: 'nothing plays by itself');
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(find.text('playing'), findsOneWidget);
    expect('$played', 'https://shop.example/assets/ab/800');
    expect(host.calls, isEmpty, reason: 'the browser is not opened');

    await draw(tester, film, host);
    await tester.tap(find.byIcon(Icons.play_arrow));
    expect(host.calls, ['open:https://shop.example/assets/ab/800']);
  });

  testWidgets('the figures that depend on today', (tester) async {
    final host = FakePaywallHost()..clock = DateTime(2027, 5, 6, 15);
    host
      ..packages = [const PaywallPackage(id: 'year', purchase: 'y', product: _trialWeek)]
      ..selectedId = 'year';
    expect(await said(tester, '{{first_charge}}', host), 'is 20 May.');
    expect(await said(tester, '{{cancel_by}}', host), 'is 20 May.');
    host.storeKind = StoreKind.appStore;
    expect(await said(tester, '{{cancel_by}}', host), 'is 19 May.', reason: 'Apple wants a day');
    expect(await said(tester, '{{first_charge}}', host), 'is 20 May.');
    expect(await said(tester, '{{pass_ends}}', host), isNull, reason: 'not a pass');

    host
      ..packages = [_pass]
      ..selectedId = 'pass';
    expect(await said(tester, '{{pass_ends}}', host), 'is 5 June.');
    expect(await said(tester, '{{first_charge}}', host), isNull, reason: 'nothing is free');
    host.ends = {'plus': DateTime(2027, 5, 10, 9)};
    expect(await said(tester, '{{pass_ends}}', host), 'is 9 June.', reason: 'no day is lost');
  });

  testWidgets('saving_amount is what the same time costs the dearest way', (tester) async {
    final host = FakePaywallHost(selected: 'year');
    // 12 months of €4.99 are €59.88; the year is €39.99.
    expect(await said(tester, '{{saving_amount}}', host), 'is €19.89.');
    host.selectedId = 'month';
    expect(await said(tester, '{{saving_amount}}', host), isNull);
    host
      ..packages = [
        const PaywallPackage(id: 'month', purchase: 'm', product: month),
        const PaywallPackage(
          id: 'year',
          purchase: 'y',
          product: StoreProduct(
            id: 'y',
            title: 'Y',
            price: r'$39.99',
            rawPrice: 39.99,
            currencyCode: 'USD',
            period: 'P1Y',
          ),
        ),
      ]
      ..selectedId = 'year';
    expect(await said(tester, '{{saving_amount}}', host), isNull, reason: 'two currencies');
  });

  testWidgets(
    'a pass is named by its days, a pack by the store\'s name, a price without a period stays',
    (tester) async {
      final host = FakePaywallHost(selected: 'pass')
        ..clock = DateTime(2027, 5, 6)
        ..packages = [
          _pass,
          const PaywallPackage(
            id: 'pack',
            purchase: 'ten',
            uses: 10,
            product: StoreProduct(
              id: 't',
              title: 'Ten scans',
              price: '€1.99',
              rawPrice: 1.99,
              currencyCode: 'EUR',
            ),
          ),
        ];
      await draw(
        tester,
        miniDoc(
          body: [
            node('text', {'words': 'v'}),
            node('packages'),
          ],
          foot: [
            node('purchase', {'words': 'buy'}),
          ],
          words: {
            'en': {'v': 'Yours for {{price}} {{period}}', 'buy': 'Continue'},
          },
        ),
        host,
      );
      expect(find.text('Yours for €4.99'), findsOneWidget);
      expect(find.text('30 days'), findsOneWidget);
      expect(find.text('Ten scans'), findsOneWidget);
      expect(
        find.text('One-time purchase of €4.99. It ends automatically on 5 June.'),
        findsOneWidget,
      );
      host.update(() => host.status = const PurchaseEntitled(purchase: 'ten'));
      await tester.pump();
      expect(find.text('Your purchase is ready'), findsOneWidget);
    },
  );

  testWidgets('a restore that found nothing says so', (tester) async {
    final host = FakePaywallHost();
    await draw(
      tester,
      miniDoc(
        foot: [
          node('purchase', {'words': 'buy'}),
        ],
      ),
      host,
    );
    expect(find.textContaining('no earlier purchases'), findsNothing);
    host.update(() => host.lastRestore = RestoreOutcome.nothing);
    await tester.pump();
    expect(find.text('The store has no earlier purchases for this account.'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('a sheet leaves the app in sight and closes on a tap there', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPaywall(
              context,
              document: PaywallDocument.builtIn(),
              host: FakePaywallHost(selected: 'month', packages: packagesOf(['month'])),
              style: PaywallStyle.sheet,
            ).then((_) => closed = true),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(PaywallView)).dy, 80);
    expect(tester.getSize(find.byType(PaywallView)), const Size(390, 720));
    await tester.tapAt(const Offset(195, 20));
    await tester.pumpAndSettle();
    expect(find.byType(PaywallView), findsNothing);
    expect(closed, isTrue);
  });
}
