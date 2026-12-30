// The twelve things the paywall view guarantees whatever its document says.
import 'dart:typed_data';
import 'dart:ui' show Tristate;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';
import 'helpers.dart';

PaywallDocument shop({
  String layout = 'list',
  bool perMonth = true,
  List<Map<String, Object?>> extraBody = const [],
  List<Map<String, Object?>> extraFoot = const [],
}) => miniDoc(
  body: [
    node('packages', {
      'layout': layout,
      'per_month': perMonth,
      'badges': [
        {'package': 'year', 'words': 'best'},
      ],
    }),
    ...extraBody,
  ],
  foot: [
    node('purchase', {'words': 'buy', 'words_trial': 'trial'}),
    ...extraFoot,
  ],
);

Finder textWith(String s) => find.textContaining(s, findRichText: true);

void main() {
  setUpAll(loadTestFonts);

  testWidgets(
    'paywall: rule 1 prices, periods and per-month figures come only from the store product',
    (tester) async {
      final host = FakePaywallHost(selected: 'year');
      // The store's own text is drawn as given, even when it is not what a number would give.
      host.packages = [
        const PaywallPackage(
          id: 'month',
          purchase: 'm',
          product: StoreProduct(
            id: 'm',
            title: 'M',
            price: '4,99 € incl. BTW',
            rawPrice: 4.99,
            currencyCode: 'EUR',
            period: 'P1M',
          ),
        ),
        const PaywallPackage(
          id: 'year',
          purchase: 'y',
          product: StoreProduct(
            id: 'y',
            title: 'Y',
            price: 'EUR 39.99',
            rawPrice: 39.99,
            currencyCode: 'EUR',
            period: 'P1Y',
          ),
        ),
        const PaywallPackage(
          id: 'week',
          purchase: 'w',
          product: StoreProduct(
            id: 'w',
            title: 'W',
            price: '€1.50',
            rawPrice: 1.5,
            currencyCode: 'EUR',
            period: 'P1W',
          ),
        ),
        const PaywallPackage(
          id: 'quarter',
          purchase: 'q',
          product: StoreProduct(
            id: 'q',
            title: 'Q',
            price: '€12',
            rawPrice: 12,
            currencyCode: 'EUR',
            period: 'P3M',
          ),
        ),
        const PaywallPackage(
          id: 'half',
          purchase: 'h',
          product: StoreProduct(
            id: 'h',
            title: 'H',
            price: '€20',
            rawPrice: 20,
            currencyCode: 'EUR',
            period: 'P6M',
          ),
        ),
      ];
      await pumpPaywall(tester, shop(), host);
      expect(find.text('4,99 € incl. BTW'), findsOneWidget);
      expect(find.text('EUR 39.99'), findsOneWidget);
      for (final period in ['a month', 'a year', 'a week', 'every 3 months', 'every 6 months']) {
        expect(find.text(period), findsOneWidget, reason: period);
      }
      // 39.99 / 12 = 3.3325, 1.5 * 52.18 / 12 = 6.52, 12 / 3 = 4, 20 / 6 = 3.33
      expect(find.text('about €3.33 a month'), findsNWidgets(2));
      expect(find.text('about €6.52 a month'), findsOneWidget);
      expect(find.text('about €4.00 a month'), findsOneWidget);
      // A month's own figure is its price: no second line for it.
      expect(textWith('about €4.99'), findsNothing);

      // The variables in the author's words work out the same way, in the language's number format.
      final words = miniDoc(
        body: [
          node('text', {'words': 'v'}),
        ],
        words: {
          'en': {'v': '{{price}} | {{period}} | {{price_per_month}} | {{price_per_week}}'},
        },
      );
      final usd = FakePaywallHost(selected: 'year')
        ..packages = [
          const PaywallPackage(
            id: 'year',
            purchase: 'y',
            product: StoreProduct(
              id: 'y',
              title: 'Y',
              price: r'$29.99',
              rawPrice: 29.99,
              currencyCode: 'USD',
              period: 'P1Y',
            ),
          ),
        ];
      await pumpPaywall(tester, words, usd);
      expect(find.text(r'$29.99 | a year | $2.50 | $0.57'), findsOneWidget);
      await pumpPaywall(tester, words, usd, locale: const Locale('nl'));
      // Dutch has no words for this document: the default language's, and a Dutch number format.
      expect(textWith('2,50'), findsOneWidget);
    },
  );

  testWidgets('paywall: rule 1 no product means no price text, and a skeleton while loading', (
    tester,
  ) async {
    // The store has not answered: there are packages and no product on any of them.
    final host = FakePaywallHost()..productsLoaded = false;
    host.packages = [for (final p in host.packages) PaywallPackage(id: p.id, purchase: p.purchase)];
    await pumpPaywall(tester, shop(), host);
    expect(textWith('€'), findsNothing);
    expect(find.bySemanticsLabel('Loading prices'), findsOneWidget);
    // The store answered and does not sell one of them here.
    host.update(() {
      host.productsLoaded = true;
      host.packages = [
        const PaywallPackage(id: 'month', purchase: 'm', product: month),
        const PaywallPackage(id: 'year', purchase: 'y'),
      ];
    });
    await tester.pump();
    expect(find.text('€4.99'), findsOneWidget);
    expect(textWith('39'), findsNothing);
    expect(find.text('Not available'), findsOneWidget);
    // Nothing selected to buy: no charge line either.
    host.update(() => host.selectedId = 'year');
    await tester.pump();
    expect(textWith('Renews'), findsNothing);
    expect(textWith('€'), findsOneWidget);
  });

  testWidgets(
    'paywall: rule 2 the charged amount is larger and heavier than any worked-out per-month figure',
    (tester) async {
      for (final layoutName in ['list', 'row', 'compare']) {
        for (final width in [390.0, 800.0]) {
          for (final scale in [1.0, 2.0]) {
            final host = FakePaywallHost(selected: 'year');
            await pumpPaywall(
              tester,
              shop(layout: layoutName),
              host,
              size: Size(width, 2400),
              textScale: scale,
            );
            final charged = drawn(tester, find.text('€39.99'));
            final worked = drawn(tester, textWith('about €3.33'));
            final why = '$layoutName at $width x$scale';
            expect(charged.size, greaterThan(worked.size), reason: why);
            expect(charged.weight, greaterThan(worked.weight), reason: why);
            // Caption size: smaller than the body text (16).
            expect(worked.size, lessThan(16), reason: why);
            // "about", and never the headline: the charged amount comes first in reading order.
            expect(textWith('about'), findsWidgets, reason: why);
            final chargedTop = tester.getTopLeft(find.text('€39.99')).dy;
            final workedTop = tester.getTopLeft(textWith('about €3.33').first).dy;
            expect(chargedTop, lessThan(workedTop), reason: why);
          }
        }
      }
    },
  );

  testWidgets(
    'paywall: rule 3 the purchase line says what is charged and that it renews; trial words only with an offer',
    (tester) async {
      // A subscription with no offer.
      final host = FakePaywallHost(selected: 'year');
      await pumpPaywall(tester, shop(), host);
      expect(find.text('€39.99 a year. Renews every year until you cancel.'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      // With none, the words trial and free are never drawn by the view, nor the author's trial
      // button.
      for (final t in allText(tester)) {
        expect(t.toLowerCase(), isNot(contains('trial')));
        expect(t.toLowerCase(), isNot(contains('free')));
      }
      // A one-off purchase.
      host.update(() => host.selectedId = 'ever');
      await tester.pump();
      expect(find.text('One-time purchase of €99.99'), findsOneWidget);
      // The offer on the product: the store said this user may take it.
      final trial = FakePaywallHost(selected: 'year');
      trial.packages = [
        PaywallPackage(
          id: 'year',
          purchase: 'y',
          product: const StoreProduct(
            id: 'y',
            title: 'Y',
            price: '€39.99',
            rawPrice: 39.99,
            currencyCode: 'EUR',
            period: 'P1Y',
            intro: IntroOffer(kind: IntroKind.free, price: '', period: 'P7D'),
          ),
        ),
      ];
      await pumpPaywall(tester, shop(), trial);
      expect(
        find.text(
          'Free for 7 days, then €39.99 a year. Renews every year until you cancel. '
          'Cancel before 26 December and you pay nothing. You cancel in Google Play, under Subscriptions.',
        ),
        findsOneWidget,
      );
      expect(find.text('Start the free trial'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      // Paid introductory offers say what is paid, and for how long.
      trial.update(
        () => trial.packages = [
          const PaywallPackage(
            id: 'year',
            purchase: 'y',
            product: StoreProduct(
              id: 'y',
              title: 'Y',
              price: '€39.99',
              rawPrice: 39.99,
              currencyCode: 'EUR',
              period: 'P1Y',
              intro: IntroOffer(kind: IntroKind.payUpFront, price: '€0.99', period: 'P1M'),
            ),
          ),
        ],
      );
      await tester.pump();
      expect(
        find.text('€0.99 for 1 month, then €39.99 a year. Renews every year until you cancel.'),
        findsOneWidget,
      );
      trial.update(
        () => trial.packages = [
          const PaywallPackage(
            id: 'year',
            purchase: 'y',
            product: StoreProduct(
              id: 'y',
              title: 'Y',
              price: '€39.99',
              rawPrice: 39.99,
              currencyCode: 'EUR',
              period: 'P1Y',
              intro: IntroOffer(
                kind: IntroKind.payAsYouGo,
                price: '€1.99',
                period: 'P1M',
                cycles: 3,
              ),
            ),
          ),
        ],
      );
      await tester.pump();
      expect(
        find.text(
          '€1.99 a month for 3 months, then €39.99 a year. Renews every year until you cancel.',
        ),
        findsOneWidget,
      );
      // The document cannot leave the line out: a purchase with only a button label still has it.
      // Dutch has its own.
      await pumpPaywall(
        tester,
        miniDoc(
          foot: [
            node('purchase', {'words': 'buy'}),
          ],
        ),
        FakePaywallHost(selected: 'year'),
        locale: const Locale('nl'),
      );
      expect(find.text('€39.99 per jaar. Wordt elk jaar verlengd tot je opzegt.'), findsOneWidget);
      // And the offer variables are empty with no offer.
      await pumpPaywall(
        tester,
        miniDoc(
          body: [
            node('button', {'words': 'v', 'action': 'close'}),
          ],
          words: {
            'en': {'v': '[{{offer_price}}|{{offer_period}}|{{offer_ends}}]'},
          },
        ),
        FakePaywallHost(selected: 'year'),
      );
      expect(find.text('[||]'), findsOneWidget);
      // With an offer that ends: the three of them.
      final ends = FakePaywallHost(selected: 'year')
        ..packages = [
          PaywallPackage(
            id: 'year',
            purchase: 'y',
            product: StoreProduct(
              id: 'y',
              title: 'Y',
              price: '€39.99',
              rawPrice: 39.99,
              currencyCode: 'EUR',
              period: 'P1Y',
              intro: IntroOffer(
                kind: IntroKind.payUpFront,
                price: '€0.99',
                period: 'P1M',
                endsAt: DateTime(2027, 2, 3, 12),
              ),
            ),
          ),
        ];
      await pumpPaywall(
        tester,
        miniDoc(
          body: [
            node('button', {'words': 'v', 'action': 'close'}),
          ],
          words: {
            'en': {'v': '[{{offer_price}}|{{offer_period}}|{{offer_ends}}]'},
          },
        ),
        ends,
      );
      expect(find.text('[€0.99|1 month|3 February]'), findsOneWidget);
    },
  );

  for (final layout in ['list', 'row', 'compare']) {
    testWidgets('paywall: rule 4 a badge that names a saving is not drawn without one ($layout)', (
      tester,
    ) async {
      final doc = miniDoc(
        body: [
          node('packages', {
            'layout': layout,
            'badges': [
              {'package': 'month', 'words': 'popular'},
              {'package': 'year', 'words': 'best'},
            ],
          }),
        ],
        words: {
          'en': {'popular': 'Most popular', 'best': 'Save {{saving}}'},
        },
      );
      FakePaywallHost at(double year) => FakePaywallHost(
        packages: [
          for (final (id, period, raw) in [('month', 'P1M', 10.0), ('year', 'P1Y', year)])
            PaywallPackage(
              id: id,
              purchase: id,
              product: StoreProduct(
                id: id,
                title: id,
                price: '€$raw',
                rawPrice: raw,
                currencyCode: 'EUR',
                period: period,
              ),
            ),
        ],
        selected: 'month',
      );
      await pumpPaywall(tester, doc, at(90));
      expect(find.text('Save 25%'), findsOneWidget);
      expect(find.text('Most popular'), findsOneWidget);
      await pumpPaywall(tester, doc, at(120));
      expect(find.textContaining('Save'), findsNothing, reason: 'a year costs what 12 months do');
      expect(find.text('Most popular'), findsOneWidget);
    });
  }

  testWidgets('paywall: rule 4 variables, saving, and the order words are looked up in', (
    tester,
  ) async {
    final doc = miniDoc(
      body: [
        node('text', {'words': 'a'}),
        node('text', {'words': 'b'}),
        node('text', {'words': 'missing'}),
        node('text', {'words': 'c'}),
        node('button', {'words': 'd', 'action': 'close'}),
      ],
      words: {
        'en': {
          'a': '{{app}}/{{plan}}/{{values.seats}}/{{ saving }}',
          'b': 'English only',
          'c': 'Keep all {{values.nope}} plants',
          'd': 'Go {{values.nope}}/{{nonsense}}',
        },
        'nl': {'a': 'NL {{app}}'},
        'nl-BE': {'a': 'BE {{app}}'},
      },
    );
    final host = FakePaywallHost(selected: 'year')..values = {'seats': 5};
    await pumpPaywall(tester, doc, host);
    // 3.33 against 4.99 a month is 33 percent.
    expect(find.text('Acme/Plus/5/33%'), findsOneWidget);
    // A text about a value that is not there is left out; a button only loses the value.
    expect(find.textContaining('Keep all'), findsNothing);
    expect(find.text('Go /'), findsOneWidget);
    expect(find.text('English only'), findsOneWidget);
    // A key nowhere draws nothing and nothing crashes.
    expect(tester.takeException(), isNull);
    // Language, then the language without its region, then the default.
    await pumpPaywall(tester, doc, host, locale: const Locale('nl', 'BE'));
    expect(find.text('BE Acme'), findsOneWidget);
    await pumpPaywall(tester, doc, host, locale: const Locale('nl', 'NL'));
    expect(find.text('NL Acme'), findsOneWidget);
    expect(find.text('English only'), findsOneWidget);
    await pumpPaywall(tester, doc, host, locale: const Locale('de'));
    expect(find.textContaining('Acme/Plus'), findsOneWidget);

    // Saving: only with more than one subscription and at least 5 percent.
    final saving = miniDoc(
      body: [
        node('button', {'words': 's', 'action': 'close'}),
      ],
      words: {
        'en': {'s': '[{{saving}}]'},
      },
    );
    PaywallPackage sub(String id, String period, double raw) => PaywallPackage(
      id: id,
      purchase: id,
      product: StoreProduct(
        id: id,
        title: id,
        price: '€$raw',
        rawPrice: raw,
        currencyCode: 'EUR',
        period: period,
      ),
    );
    final one = FakePaywallHost(packages: [sub('year', 'P1Y', 40)], selected: 'year');
    await pumpPaywall(tester, saving, one);
    expect(find.text('[]'), findsOneWidget);
    final small = FakePaywallHost(
      packages: [sub('month', 'P1M', 10), sub('year', 'P1Y', 115)],
      selected: 'year',
    );
    await pumpPaywall(tester, saving, small);
    expect(find.text('[]'), findsOneWidget, reason: '4 percent is not a saving worth a word');
    final big = FakePaywallHost(
      packages: [
        sub('month', 'P1M', 10),
        sub('year', 'P1Y', 90),
        const PaywallPackage(id: 'ever', purchase: 'e', product: everProduct),
      ],
      selected: 'year',
    );
    await pumpPaywall(tester, saving, big);
    expect(find.text('[25%]'), findsOneWidget);
    big.update(() => big.selectedId = 'ever');
    await tester.pump();
    expect(
      find.text('[]'),
      findsOneWidget,
      reason: 'a one-off has no per-month figure to save against',
    );
  });

  for (final layoutName in ['list', 'row', 'compare']) {
    testWidgets(
      'paywall: rule 5 packages in the $layoutName layout: all drawn, tap selects, the chosen one is marked',
      (tester) async {
        final host = FakePaywallHost(selected: 'month');
        await pumpPaywall(tester, shop(layout: layoutName), host, size: const Size(800, 1600));
        for (final price in ['€4.99', '€39.99', '€99.99']) {
          expect(find.text(price), findsOneWidget, reason: price);
        }
        expect(find.text('Save 33%'), findsOneWidget, reason: 'the badge on year');
        // The chosen one is marked by shape (a filled marker) and by the screen reader's
        // "selected", not by colour alone.
        expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
        expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(2));
        expect(isSelected(tester, find.text('€4.99')), isTrue);
        expect(isSelected(tester, find.text('€39.99')), isFalse);
        await tester.tap(find.text('€39.99'));
        await tester.pump();
        expect(host.calls, contains('select:year'));
        expect(isSelected(tester, find.text('€39.99')), isTrue);
        expect(isSelected(tester, find.text('€4.99')), isFalse);
        // The charge line follows the choice.
        expect(find.text('€39.99 a year. Renews every year until you cancel.'), findsOneWidget);
      },
    );
  }

  testWidgets('paywall: rule 5 a package with no product is grey and cannot be chosen', (
    tester,
  ) async {
    final host = FakePaywallHost(selected: 'month');
    host.packages = [host.packages[0], const PaywallPackage(id: 'year', purchase: 'y')];
    await pumpPaywall(tester, shop(), host);
    await tester.tap(find.text('Not available'));
    await tester.pump();
    expect(host.calls, isEmpty);
    expect(host.selectedId, 'month');
    final semantics = tester.getSemantics(find.bySemanticsLabel(RegExp('Year')));
    expect(semantics.flagsCollection.isEnabled, Tristate.isFalse);
  });

  testWidgets(
    'paywall: rule 6 the purchase button buys, and there is none while a purchase is open',
    (tester) async {
      final host = FakePaywallHost(selected: 'year');
      await pumpPaywall(tester, shop(), host);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(host.calls, ['buy']);

      for (final (status, words) in <(PurchaseStatus, String)>[
        (const PurchaseBuying('year'), 'Checking your purchase…'),
        (const PurchaseVerifying(), 'Checking your purchase…'),
        (const PurchaseDeferred(), 'We have your payment and are still activating your purchase'),
        (
          const PurchasePending(),
          'Waiting for your payment to be confirmed. Nothing is charged until it is.',
        ),
      ]) {
        host.update(() => host.status = status);
        await tester.pump();
        expect(find.text(words), findsOneWidget, reason: '$status');
        expect(find.text('Continue'), findsNothing, reason: '$status');
        expect(find.byType(CircularProgressIndicator), findsOneWidget, reason: '$status');
        // A button, grey, that does nothing.
        final buttons = tester.widgetList<FilledButton>(find.byType(FilledButton));
        expect(buttons.every((b) => b.onPressed == null), isTrue, reason: '$status');
        host.calls.clear();
        await tester.tap(find.text(words), warnIfMissed: false);
        expect(host.calls, isEmpty);
      }

      host.update(() => host.status = const PurchaseRefused(attemptId: 'att_42'));
      await tester.pump();
      expect(find.textContaining('could not confirm your purchase'), findsOneWidget);
      expect(find.text('Reference att_42'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(host.calls, ['restore'], reason: 'a refused proof is tried again through the session');

      host.update(() => host.status = const PurchaseEntitled(plan: 'Plus'));
      await tester.pump();
      expect(find.text('You have Plus'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);

      host.update(() => host.status = const PurchaseFailed(message: 'raw store text'));
      await tester.pump();
      expect(
        find.text('The purchase did not go through. You have not been charged.'),
        findsOneWidget,
      );
      expect(find.text('raw store text'), findsNothing);
      expect(find.text('Continue'), findsOneWidget);
      host.update(() => host.status = const PurchaseFailed(cancelled: true));
      await tester.pump();
      expect(find.textContaining('did not go through'), findsNothing);
    },
  );

  testWidgets(
    'paywall: rule 7 not signed in, buying is asked as usual; the sign in button hides when signed in',
    (tester) async {
      final doc = shop(
        extraFoot: [
          node('button', {'action': 'sign_in', 'look': 'plain', 'words': 'signin'}),
        ],
      );
      final host = FakePaywallHost(selected: 'year');
      await pumpPaywall(tester, doc, host);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(host.calls, ['buy']);
      await tester.tap(find.text('Already bought? Sign in'));
      await tester.pump();
      expect(host.calls, ['buy', 'signIn']);
      host.update(() => host.signedIn = true);
      await tester.pump();
      expect(find.text('Already bought? Sign in'), findsNothing);
    },
  );

  testWidgets(
    'paywall: rule 8 loading shows skeletons, then after 5 seconds words and Retry; no store; offline',
    (tester) async {
      final host = FakePaywallHost(selected: 'year')..productsLoaded = false;
      final answered = host.packages;
      host.packages = [for (final p in answered) PaywallPackage(id: p.id, purchase: p.purchase)];
      await pumpPaywall(tester, shop(), host);
      expect(find.bySemanticsLabel('Loading prices'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4, milliseconds: 900));
      expect(find.text('We cannot load the prices right now'), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('We cannot load the prices right now'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading prices'), findsNothing);
      expect(textWith('€'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(host.calls, ['retry']);
      // The wait starts again, with skeletons, and the words come back after another five seconds.
      await tester.pump();
      expect(find.text('We cannot load the prices right now'), findsNothing);
      await tester.pump(const Duration(seconds: 5, milliseconds: 100));
      expect(find.text('We cannot load the prices right now'), findsOneWidget);
      // The store answers at last: the prices, and the timer is gone (the test would fail on a
      // pending timer otherwise).
      host.update(() {
        host.productsLoaded = true;
        host.packages = answered;
      });
      await tester.pump();
      expect(find.text('€39.99'), findsOneWidget);
      expect(find.text('We cannot load the prices right now'), findsNothing);

      // No store on this device.
      host.update(() => host.status = const PurchaseNoStore());
      await tester.pump();
      expect(find.text('Purchases are not available on this device'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);

      // Offline with no products: say so, with Retry; the rest of the paywall stays.
      final off = FakePaywallHost(selected: 'year')..productsLoaded = true;
      off.packages = [for (final p in off.packages) PaywallPackage(id: p.id, purchase: p.purchase)];
      var offline = true;
      await pumpPaywall(
        tester,
        shop(
          extraBody: [
            node('text', {'words': 'title'}),
          ],
        ),
        off,
        isOffline: () => offline,
      );
      expect(find.text('You are offline'), findsOneWidget);
      expect(find.text('Get Plus'), findsOneWidget);
      offline = false;
      await pumpPaywall(tester, shop(), off, isOffline: () => offline);
      expect(find.text('You are offline'), findsNothing);
      expect(find.text('We cannot load the prices right now'), findsOneWidget);
      // With the host's own fact, when the app gives no function.
      off.facts = {'offline': true};
      await pumpPaywall(tester, shop(), off);
      expect(find.text('You are offline'), findsOneWidget);
    },
  );

  testWidgets('paywall: rule 9 countdown counts to a real end and draws nothing after it', (
    tester,
  ) async {
    final doc = miniDoc(
      body: [
        node('countdown', {'words': 'cd', 'ends_at': '2026-12-19T14:00:03Z'}),
        node('text', {'words': 'title'}),
      ],
      words: {
        'en': {'cd': 'Offer ends in', 'title': 'Below'},
      },
    );
    final host = FakePaywallHost();
    await pumpPaywall(tester, doc, host);
    expect(find.text('Offer ends in'), findsOneWidget);
    expect(find.text('02:00:03'), findsOneWidget);
    host.clock = host.clock.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('02:00:01'), findsOneWidget);
    host.clock = DateTime.utc(2026, 12, 19, 14, 0, 4);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Offer ends in'), findsNothing);
    expect(find.text('Below'), findsOneWidget);
    // Already over when drawn: nothing at all.
    await pumpPaywall(tester, doc, host);
    expect(find.text('Offer ends in'), findsNothing);
    // Days are written out.
    host.clock = DateTime.utc(2026, 12, 15, 12);
    await pumpPaywall(tester, doc, host);
    expect(find.text('4d 02:00:03'), findsOneWidget);
  });

  testWidgets(
    'paywall: rule 9 switch selects the package of its position and reflects the selection',
    (tester) async {
      final doc = miniDoc(
        body: [
          node('switch', {'words': 'sw', 'on': 'year', 'off': 'month'}),
        ],
        words: {
          'en': {'sw': 'Pay yearly'},
        },
      );
      final host = FakePaywallHost(selected: 'month');
      await pumpPaywall(tester, doc, host);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(host.calls, ['select:year']);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      host.update(() => host.selectedId = 'month');
      await tester.pump();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      // The other package is not sold here: the switch is grey.
      host.update(
        () => host.packages = [host.packages[0], const PaywallPackage(id: 'year', purchase: 'y')],
      );
      await tester.pump();
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    },
  );

  testWidgets(
    'paywall: rule 9 carousel pages, dots, auto advance that stops on touch and under reduced motion',
    (tester) async {
      final doc = miniDoc(
        body: [
          node('carousel', {
            'seconds': 3,
            'children': [
              node('text', {'words': 'one'}),
              node('text', {'words': 'two'}),
              node('text', {'words': 'three'}),
            ],
          }),
        ],
        words: {
          'en': {'one': 'Page one words', 'two': 'Page two words', 'three': 'Page three words'},
        },
      );
      final host = FakePaywallHost();
      await pumpPaywall(tester, doc, host);
      expect(find.bySemanticsLabel('Page 1 of 3'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(find.bySemanticsLabel('Page 2 of 3'), findsOneWidget);
      // A touch stops it for good.
      final g = await tester.startGesture(tester.getCenter(find.byType(PageView)));
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(find.bySemanticsLabel('Page 2 of 3'), findsOneWidget);
      // Swiping moves it.
      await tester.drag(find.byType(PageView), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Page 3 of 3'), findsOneWidget);
    },
  );

  testWidgets('paywall: rule 9 carousel does not move by itself under reduced motion', (
    tester,
  ) async {
    final doc = miniDoc(
      body: [
        node('carousel', {
          'seconds': 3,
          'children': [
            node('text', {'words': 'title'}),
            node('text', {'words': 'title'}),
          ],
        }),
      ],
    );
    final host = FakePaywallHost();
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpPaywall(tester, doc, host);
    await tester.pump(const Duration(seconds: 20));
    expect(find.bySemanticsLabel('Page 1 of 2'), findsOneWidget);
  });

  testWidgets('paywall: rule 9 tabs switch their children', (tester) async {
    final doc = miniDoc(
      body: [
        node('tabs', {
          'items': [
            {
              'words': 'a',
              'children': [
                node('text', {'words': 'aa'}),
              ],
            },
            {
              'words': 'b',
              'children': [
                node('text', {'words': 'bb'}),
              ],
            },
          ],
        }),
      ],
      words: {
        'en': {'a': 'Monthly', 'b': 'Yearly', 'aa': 'Under monthly', 'bb': 'Under yearly'},
      },
    );
    await pumpPaywall(tester, doc, FakePaywallHost());
    expect(find.text('Under monthly'), findsOneWidget);
    expect(find.text('Under yearly'), findsNothing);
    expect(isSelected(tester, find.text('Monthly')), isTrue);
    await tester.tap(find.text('Yearly'));
    await tester.pump();
    expect(find.text('Under yearly'), findsOneWidget);
    expect(find.text('Under monthly'), findsNothing);
    expect(isSelected(tester, find.text('Yearly')), isTrue);
  });

  testWidgets(
    'paywall: rule 9 image goes through the resolver, in dark with the dark asset; none draws a labelled box',
    (tester) async {
      final a = '/assets/${'a' * 64}/800', b = '/assets/${'b' * 64}/800';
      final doc = miniDoc(
        body: [
          node('image', {'asset': a, 'asset_dark': b, 'alt': 'alt'}),
        ],
        words: {
          'en': {'alt': 'The app on a phone'},
        },
      );
      final asked = <String>[];
      ImageProvider resolver(String asset, {required bool dark}) {
        asked.add('$asset|$dark');
        return MemoryImage(_pixel);
      }

      await pumpPaywall(tester, doc, FakePaywallHost(), assetImage: resolver);
      expect(asked, contains('$a|false'));
      expect(find.bySemanticsLabel('The app on a phone'), findsOneWidget);
      asked.clear();
      await pumpPaywall(
        tester,
        doc,
        FakePaywallHost(),
        assetImage: resolver,
        brightness: Brightness.dark,
      );
      expect(asked, contains('$b|true'));
      // No resolver: a box that says what the picture is.
      await pumpPaywall(tester, doc, FakePaywallHost());
      expect(find.text('The app on a phone'), findsOneWidget);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    },
  );

  testWidgets(
    'paywall: rule 9 video draws its poster and a play mark; a tap goes to the app, or to the browser through the host',
    (tester) async {
      final asset = '/assets/${'c' * 64}', poster = '/assets/${'d' * 64}/400';
      final doc = miniDoc(
        body: [
          node('video', {'asset': asset, 'poster': poster, 'alt': 'alt'}),
        ],
        words: {
          'en': {'alt': 'Tour of the app'},
        },
      );
      final host = FakePaywallHost();
      final played = <Uri>[];
      await pumpPaywall(
        tester,
        doc,
        host,
        assetImage: (a, {required dark}) => MemoryImage(_pixel),
        onPlayVideo: played.add,
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.bySemanticsLabel('Play video: Tour of the app'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow));
      expect(played.single.toString(), asset);
      // With no player, a film of the store opens through the host when there is an https address
      // for it.
      await pumpPaywall(
        tester,
        doc,
        host,
        assetImage: (a, {required dark}) => MemoryImage(_pixel),
        assetUrl: (a) => Uri.parse('https://cdn.example.com$a'),
      );
      await tester.tap(find.byIcon(Icons.play_arrow));
      expect(host.calls, ['open:https://cdn.example.com$asset']);
      // With neither there is nothing to press, so no play mark.
      await pumpPaywall(tester, doc, host, assetImage: (a, {required dark}) => MemoryImage(_pixel));
      expect(find.byIcon(Icons.play_arrow), findsNothing);
      // An address that is not https is never opened.
      host.calls.clear();
      await pumpPaywall(tester, doc, host, assetUrl: (a) => Uri.parse('http://cdn.example.com$a'));
      expect(find.byIcon(Icons.play_arrow), findsNothing);
      expect(host.calls, isEmpty);
    },
  );

  testWidgets(
    'paywall: rule 10 buttons: each action, https only, web checkout only where allowed, a target of 24 points',
    (tester) async {
      PaywallDocument buttons() => miniDoc(
        words: {
          'en': {
            'r': 'Restore',
            'c': 'Close',
            't': 'Terms',
            'p': 'Privacy',
            'l': 'Link',
            'bad': 'Bad link',
            's': 'Sign in',
            'w': 'Web',
            'n': 'Next',
            'b': 'Back',
            'x': 'Plain',
          },
        },
        steps: [
          {
            'id': 'one',
            'body': [
              node('button', {'action': 'restore', 'words': 'r'}),
              node('button', {'action': 'close', 'words': 'c', 'look': 'outline'}),
              node('button', {
                'action': 'terms',
                'words': 't',
                'url': 'https://example.com/terms',
                'look': 'plain',
              }),
              node('button', {
                'action': 'privacy',
                'words': 'p',
                'url': 'https://example.com/privacy',
                'look': 'plain',
              }),
              node('button', {
                'action': 'link',
                'words': 'l',
                'url': 'https://example.com/a',
                'look': 'plain',
              }),
              node('button', {'action': 'link', 'words': 'bad', 'url': 'http://example.com/a'}),
              node('button', {'action': 'link', 'words': 'bad', 'url': 'javascript:alert(1)'}),
              node('button', {
                'action': 'link',
                'words': 'bad',
                'url': 'https://user:pw@example.com/',
              }),
              node('button', {'action': 'link', 'words': 'bad'}),
              node('button', {'action': 'sign_in', 'words': 's'}),
              node('button', {'action': 'web_checkout', 'words': 'w'}),
              node('button', {'action': 'back', 'words': 'b'}),
              node('button', {'action': 'next', 'words': 'n'}),
            ],
          },
          {
            'id': 'two',
            'body': [
              node('button', {'action': 'back', 'words': 'b'}),
              node('button', {'action': 'next', 'words': 'n'}),
              node('text', {'words': 'x'}),
            ],
          },
        ],
      );
      final host = FakePaywallHost();
      await pumpPaywall(tester, buttons(), host, size: const Size(390, 2000));
      expect(
        find.text('Bad link'),
        findsNothing,
        reason: 'http, javascript, user info and no address are never drawn',
      );
      expect(
        find.text('Web'),
        findsNothing,
        reason: 'web checkout is drawn only where it is allowed',
      );
      expect(find.text('Back'), findsNothing, reason: 'nothing before the first step');
      for (final label in ['Restore', 'Close', 'Terms', 'Privacy', 'Link', 'Sign in', 'Next']) {
        await tester.tap(find.text(label));
        await tester.pump();
        if (label == 'Next') break;
        final size = tester.getSize(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              )
              .first,
        );
        expect(size.width, greaterThanOrEqualTo(24), reason: label);
        expect(size.height, greaterThanOrEqualTo(24), reason: label);
      }
      expect(host.calls, [
        'restore',
        'close',
        'open:https://example.com/terms',
        'open:https://example.com/privacy',
        'open:https://example.com/a',
        'signIn',
      ]);
      // Next moves to the second step, Back returns; the last step has no Next.
      expect(find.text('Next'), findsNothing);
      expect(find.text('Back'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pump();
      expect(find.text('Restore'), findsOneWidget);
      // Web checkout where the store's rule allows it.
      host.update(() {
        host.webCheckoutAllowed = true;
        host.calls.clear();
      });
      await tester.pump();
      await tester.tap(find.text('Web'));
      await tester.pump();
      expect(host.calls, ['webCheckout']);
      // Looks: filled, outline and plain are three different buttons.
      expect(find.byType(FilledButton), findsWidgets);
      expect(find.byType(OutlinedButton), findsWidgets);
      expect(find.byType(TextButton), findsWidgets);
    },
  );

  testWidgets(
    'paywall: rule 11 when: a component is drawn only when its rule holds, with the phone\'s own fields',
    (tester) async {
      Map<String, Object?> when(String field, String op, Object? value) => {
        'field': field,
        'op': op,
        'value': value,
      };
      final doc = miniDoc(
        body: [
          node('text', {'words': 'a', 'when': when('selected_package', 'is', 'year')}),
          node('text', {'words': 'b', 'when': when('intro_offer', 'is', true)}),
          node('text', {'words': 'c', 'when': when('width', 'gte', 400)}),
          node('text', {'words': 'd', 'when': when('dark', 'is', true)}),
          node('text', {'words': 'e', 'when': when('country', 'is', 'NL')}),
          node('text', {
            'words': 'f',
            'when': {'not': when('signed_in', 'is', true)},
          }),
          node('text', {
            'words': 'g',
            'when': {'garbage': 1},
          }),
          node('text', {'words': 'h'}),
        ],
        words: {
          'en': {
            'a': 'A year',
            'b': 'B offer',
            'c': 'C wide',
            'd': 'D dark',
            'e': 'E nl',
            'f': 'F anon',
            'g': 'G garbage',
            'h': 'H always',
          },
        },
      );
      final host = FakePaywallHost(packages: standardPackages(trial: true), selected: 'month')
        ..facts = {'country': 'NL', 'signed_in': false};
      await pumpPaywall(tester, doc, host, size: const Size(390, 900));
      expect(allText(tester).where((t) => t.length == 1 || t.contains(' ')).toSet(), {
        'E nl',
        'F anon',
        'H always',
      });
      host.update(() => host.selectedId = 'year');
      await tester.pump();
      expect(find.text('A year'), findsOneWidget);
      expect(
        find.text('B offer'),
        findsOneWidget,
        reason: 'the store said this user may take the offer on year',
      );
      await pumpPaywall(tester, doc, host, size: const Size(800, 900), brightness: Brightness.dark);
      expect(find.text('C wide'), findsOneWidget, reason: 'the content is 560 wide on a tablet');
      expect(find.text('D dark'), findsOneWidget);
      expect(find.text('G garbage'), findsNothing, reason: 'a rule that does not read is false');
      host.update(() => host.facts = {'country': 'DE', 'signed_in': true});
      await tester.pump();
      expect(find.text('E nl'), findsNothing);
      expect(find.text('F anon'), findsNothing);
    },
  );

  testWidgets('paywall: rule 12 no web price or link is drawn but the web checkout button', (
    tester,
  ) async {
    final doc = miniDoc(
      body: [
        node('packages', {'layout': 'compare', 'per_month': true}),
      ],
      foot: [
        node('purchase', {'words': 'buy', 'words_trial': 'trial'}),
        node('button', {'action': 'web_checkout', 'words': 'close'}),
        node('button', {'action': 'terms', 'words': 'terms', 'url': 'https://example.com/terms'}),
      ],
    );
    final host = FakePaywallHost(selected: 'year', packages: standardPackages(trial: true));
    await pumpPaywall(tester, doc, host, size: const Size(390, 1400));
    for (final t in allText(tester)) {
      expect(t.toLowerCase(), isNot(contains('http')), reason: t);
      expect(t.toLowerCase(), isNot(contains('www')), reason: t);
      expect(t.toLowerCase(), isNot(contains('web')), reason: t);
    }
    // The only text near a web checkout is its own button, and it is not there while the rule
    // forbids it.
    expect(find.text('Not now'), findsNothing);
    host.update(() => host.webCheckoutAllowed = true);
    await tester.pump();
    expect(find.text('Not now'), findsOneWidget);
    // Every price drawn is one of the store's strings or a worked-out one in the store's currency.
    final prices = RegExp(
      r'€\d+[.,]\d\d',
    ).allMatches(allText(tester).join(' ')).map((m) => m.group(0)).toSet();
    expect(prices, {'€4.99', '€39.99', '€99.99', '€3.33'});
  });
}

bool isSelected(WidgetTester tester, Finder finder) {
  // The card's own node holds the flag; the text inside it is merged into it.
  return tester.getSemantics(finder).flagsCollection.isSelected == Tristate.isTrue;
}

final _pixel = Uint8List.fromList(const [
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
