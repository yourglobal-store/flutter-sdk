// What the paywall view shows in each state a buyer can be in, one test for each, named `buyer:
// <state>`.
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';
import 'helpers.dart';

PaywallDocument paywall() => miniDoc(
  body: [
    node('text', {'role': 'title', 'words': 'title'}),
    node('packages', {'layout': 'list', 'per_month': true}),
  ],
  foot: [
    node('purchase', {'words': 'buy', 'words_trial': 'trial'}),
    node('button', {'action': 'sign_in', 'look': 'plain', 'words': 'signin'}),
    node('button', {'action': 'restore', 'look': 'plain', 'words': 'restore'}),
    node('button', {'action': 'close', 'look': 'plain', 'words': 'close'}),
  ],
);

void main() {
  setUpAll(loadTestFonts);

  testWidgets('buyer: Meets the paywall', (tester) async {
    // It opens with what it was handed: the first frame has the words, the prices and the button,
    // and the view asked for nothing.
    final host = FakePaywallHost(selected: 'month');
    await pumpPaywall(tester, paywall(), host);
    expect(find.text('Get Plus'), findsOneWidget);
    expect(find.text('€4.99'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(host.calls, isEmpty);
  });

  testWidgets('buyer: Not signed in', (tester) async {
    // The plan cannot be read: skeletons, then after five seconds words and Retry; never a skeleton
    // for ever.
    final host = FakePaywallHost()..productsLoaded = false;
    await pumpPaywall(tester, paywall(), host);
    expect(find.bySemanticsLabel('Loading prices'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5, milliseconds: 1));
    expect(find.text('We cannot load the prices right now'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(host.calls, ['retry']);
    // And buying asks the session as usual, which sends the user to sign in and back.
    host.update(() => host.productsLoaded = true);
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(host.calls, ['retry', 'buy']);
  });

  testWidgets('buyer: Sees a free trial', (tester) async {
    // Trial words only where the store said this user may take it, with what is charged after.
    final host = FakePaywallHost(packages: standardPackages(trial: true), selected: 'month');
    await pumpPaywall(tester, paywall(), host);
    expect(find.text('Continue'), findsOneWidget);
    for (final t in allText(tester)) {
      expect(t.toLowerCase(), isNot(contains('trial')));
      expect(t.toLowerCase(), isNot(contains('free')));
    }
    host.update(() => host.selectedId = 'year');
    await tester.pump();
    expect(find.text('Start the free trial'), findsOneWidget);
    expect(
      find.text(
        'Free for 1 week, then €39.99 a year. Renews every year until you cancel. '
        'Cancel before 26 December and you pay nothing. You cancel in Google Play, under Subscriptions.',
      ),
      findsOneWidget,
    );
    // The same user who has had it: the store sends no offer, and the words go.
    host.update(() => host.packages = standardPackages());
    await tester.pump();
    expect(find.text('Start the free trial'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('buyer: Buys', (tester) async {
    // One purchase state: no buy button while it is open, on a screen drawn fresh as well.
    final host = FakePaywallHost(selected: 'year')..status = const PurchasePending();
    await pumpPaywall(tester, paywall(), host);
    expect(find.text('Continue'), findsNothing);
    expect(find.textContaining('Waiting for your payment'), findsOneWidget);
    host.update(() => host.status = const PurchaseVerifying());
    await tester.pump();
    expect(find.text('Checking your purchase…'), findsOneWidget);
    host.update(() => host.status = const PurchaseEntitled(plan: 'Plus'));
    await tester.pump();
    expect(find.text('You have Plus'), findsOneWidget);
    expect(host.calls, isEmpty);
  });

  testWidgets('buyer: Offline', (tester) async {
    final host = FakePaywallHost();
    host.packages = [for (final p in host.packages) PaywallPackage(id: p.id, purchase: p.purchase)];
    await pumpPaywall(tester, paywall(), host, isOffline: () => true);
    expect(find.text('You are offline'), findsOneWidget);
    expect(find.text('Get Plus'), findsOneWidget, reason: 'the last good paywall stays');
    expect(find.text('Restore purchases'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(host.calls, ['retry']);
  });

  testWidgets('buyer: Restore', (tester) async {
    final host = FakePaywallHost(selected: 'year');
    await pumpPaywall(tester, paywall(), host);
    await tester.tap(find.text('Restore purchases'));
    await tester.pump();
    expect(host.calls, ['restore']);
    // The purchase is held by another account: say so, and offer to sign in to that one.
    host.update(() => host.status = const PurchaseRefused(belongsToAnotherAccount: true));
    await tester.pump();
    expect(find.text('This purchase belongs to another account.'), findsOneWidget);
    host.calls.clear();
    await tester.tap(find.text('Sign in to that account'));
    await tester.pump();
    expect(host.calls, ['signIn']);
  });

  testWidgets('buyer: Refused', (tester) async {
    // The phone keeps the proof; the view says so and tries again through the session, never by a
    // second purchase.
    final host = FakePaywallHost(selected: 'year')
      ..status = const PurchaseRefused(code: 'receipt_invalid', attemptId: 'att_7');
    await pumpPaywall(tester, paywall(), host);
    expect(find.textContaining('Your payment is kept safe'), findsOneWidget);
    expect(find.text('Reference att_7'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(host.calls, ['restore']);
    expect(allText(tester).join(' '), isNot(contains('receipt_invalid')));
  });

  testWidgets('buyer: Bought on the web', (tester) async {
    final host = FakePaywallHost(selected: 'year');
    await pumpPaywall(tester, paywall(), host);
    expect(find.text('Already bought? Sign in'), findsOneWidget);
    await tester.tap(find.text('Already bought? Sign in'));
    await tester.pump();
    expect(host.calls, ['signIn']);
    host.update(() => host.signedIn = true);
    await tester.pump();
    expect(find.text('Already bought? Sign in'), findsNothing);
    // The built-in paywall carries the same button.
    await pumpPaywall(tester, PaywallDocument.builtIn(), FakePaywallHost());
    expect(find.text('Already bought? Sign in'), findsOneWidget);
  });
}
