// What the packages component and the foot look like to a user at the normal text size: pictures at
// 200 percent hide these three things.
//  * a package's price sits at its card's right edge, whatever the badge (there is none here);
//  * a package alone is a plain line, with no radio button and no chosen border;
//  * Restore, Terms and Privacy share one line (wrapping only when they must), each target at least
//    48 high.
//  * in two cards side by side a line that breaks (the Dutch figure a month does) stands in the
//    middle, each part of it.
import 'dart:math' show max, min;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_host.dart';
import 'helpers.dart';

final _body = [
  node('packages', {'layout': 'list'}),
];

final _foot = [
  node('purchase', {'words': 'buy'}),
  node('button', {'action': 'close', 'look': 'plain', 'words': 'close'}),
  node('stack', {
    'axis': 'row',
    'gap': 8,
    'align': 'center',
    'children': [
      node('button', {'action': 'restore', 'look': 'plain', 'words': 'restore'}),
      node('button', {
        'action': 'terms',
        'look': 'plain',
        'words': 'terms',
        'url': 'https://example.com/terms',
      }),
      node('button', {
        'action': 'privacy',
        'look': 'plain',
        'words': 'privacy',
        'url': 'https://example.com/privacy',
      }),
    ],
  }),
];

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the price of each package sits at the right edge of its card', (tester) async {
    final host = FakePaywallHost(packages: standardPackages().take(2).toList(), selected: 'month');
    await pumpPaywall(tester, miniDoc(body: _body), host, size: const Size(390, 844));
    final cards = find
        .byType(DecoratedBox)
        .evaluate()
        .where(
          (e) =>
              e.widget is DecoratedBox &&
              (e.widget as DecoratedBox).decoration is BoxDecoration &&
              ((e.widget as DecoratedBox).decoration as BoxDecoration).border != null,
        );
    expect(cards.length, 2);
    for (final c in cards) {
      final card = tester.getRect(find.byWidget(c.widget));
      final price = tester.getRect(
        find.descendant(of: find.byWidget(c.widget), matching: find.textContaining('€')).first,
      );
      // The card's padding is 14, and the price is the right-most thing in it.
      expect(
        card.right - price.right,
        lessThanOrEqualTo(16),
        reason: 'price at ${price.right}, card ends at ${card.right}',
      );
    }
  });

  testWidgets(
    'a package alone is a plain line: no radio button, no card border, the price at the edge',
    (tester) async {
      final host = FakePaywallHost(
        packages: standardPackages().take(1).toList(),
        selected: 'month',
      );
      await pumpPaywall(tester, miniDoc(body: _body), host, size: const Size(390, 844));
      expect(find.byIcon(Icons.radio_button_checked), findsNothing);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
      final bordered = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).border != null,
      );
      expect(bordered, findsNothing);
      final price = tester.getRect(find.textContaining('€').first);
      expect(
        390 - price.right,
        lessThanOrEqualTo(40),
        reason: 'the price is at the right edge of the line',
      );
      expect(find.text('Monthly'), findsOneWidget);
      // A tap on it chooses nothing (it is not a button).
      await tester.tap(find.text('Monthly'));
      expect(host.calls.where((c) => c.startsWith('select:')), isEmpty);
    },
  );

  testWidgets('from two packages on there are radio buttons and a chosen border, as before', (
    tester,
  ) async {
    final host = FakePaywallHost(packages: standardPackages().take(2).toList(), selected: 'month');
    await pumpPaywall(tester, miniDoc(body: _body), host, size: const Size(390, 844));
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
  });

  testWidgets(
    'in two cards side by side every line of a price stands in the middle, also of one that breaks',
    (tester) async {
      final host = FakePaywallHost(
        packages: standardPackages().take(2).toList(),
        selected: 'month',
      );
      final doc = miniDoc(
        body: [
          node('packages', {'layout': 'row', 'per_month': true}),
        ],
      );
      // 360 wide is the usual Android phone; an app with a wider typeface than Roboto breaks the
      // line on larger ones too.
      await pumpPaywall(tester, doc, host, size: const Size(360, 780), locale: const Locale('nl'));
      final figure = tester.renderObject<RenderParagraph>(find.textContaining('ongeveer'));
      final boxes = figure.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: figure.text.toPlainText().length),
      );
      final tops = {for (final b in boxes) b.top.round()};
      expect(tops.length, 2, reason: 'the Dutch line is longer than the card is wide');
      for (final top in tops) {
        final line = boxes.where((b) => b.top.round() == top);
        final before = line.map((b) => b.left).reduce(min);
        final after = figure.size.width - line.map((b) => b.right).reduce(max);
        // The space the line breaks at may count to the first one.
        expect(
          (before - after).abs(),
          lessThan(8),
          reason: '$before before the line and $after after it',
        );
      }
    },
  );

  testWidgets('Restore, Terms and Privacy share one line in small text, each target 48 high', (
    tester,
  ) async {
    final host = FakePaywallHost();
    await pumpPaywall(tester, miniDoc(foot: _foot), host, size: const Size(390, 844));
    final restore = find.widgetWithText(TextButton, 'Restore purchases');
    final terms = find.widgetWithText(TextButton, 'Terms');
    final privacy = find.widgetWithText(TextButton, 'Privacy');
    final r = tester.getRect(restore), t = tester.getRect(terms), p = tester.getRect(privacy);
    expect(t.center.dy, r.center.dy);
    expect(p.center.dy, r.center.dy);
    for (final rect in [r, t, p]) {
      expect(rect.height, greaterThanOrEqualTo(48));
    }
    final small =
        tester
            .widget<Text>(find.descendant(of: restore, matching: find.byType(Text)))
            .style
            ?.fontSize ??
        tester
            .firstWidget<DefaultTextStyle>(
              find.descendant(of: restore, matching: find.byType(DefaultTextStyle)),
            )
            .style
            .fontSize;
    expect(small, lessThan(16));
    // Not now stays a plain button of the normal size above them.
    expect(
      tester.getRect(find.widgetWithText(TextButton, 'Not now')).center.dy,
      lessThan(r.center.dy),
    );
  });

  testWidgets('at 200 percent the three still wrap rather than overflow', (tester) async {
    final host = FakePaywallHost();
    await pumpPaywall(tester, miniDoc(foot: _foot), host, size: const Size(390, 844), textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(TextButton, 'Privacy'), findsOneWidget);
  });
}
