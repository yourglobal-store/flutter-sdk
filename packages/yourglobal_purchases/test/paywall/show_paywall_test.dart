// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/paywall.dart';
import 'package:yourglobal_purchases/src/model.dart';

import 'fake_host.dart';
import 'helpers.dart';

Future<void> open(
  WidgetTester tester,
  FakePaywallHost host, {
  Size size = const Size(390, 844),
  Duration closeDelay = const Duration(seconds: 1),
  required void Function(Future<void>) onFuture,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => onFuture(
              showPaywall(
                context,
                document: PaywallDocument.builtIn(),
                host: host,
                closeDelay: closeDelay,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('showPaywall: a full-screen page on a phone that closes with the close button', (
    tester,
  ) async {
    final host = FakePaywallHost(selected: 'month', packages: packagesOf(['month']));
    Future<void>? done;
    await open(tester, host, onFuture: (f) => done = f);
    expect(find.text('Get Plus'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(host.calls, ['close']);
    expect(find.text('Get Plus'), findsNothing);
    await done;
  });

  testWidgets('showPaywall: a dialog on a tablet', (tester) async {
    final host = FakePaywallHost(selected: 'month', packages: packagesOf(['month']));
    await open(tester, host, size: const Size(1000, 1200), onFuture: (_) {});
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Get Plus'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Get Plus'), findsNothing);
  });

  testWidgets(
    'showPaywall: closes a moment after the plan arrives, and not for somebody who already had it',
    (tester) async {
      final host = FakePaywallHost(selected: 'month', packages: packagesOf(['month']));
      await open(tester, host, onFuture: (_) {});
      host.update(() => host.status = const PurchaseVerifying());
      await tester.pump();
      host.update(() => host.status = const PurchaseEntitled(plan: 'Plus'));
      await tester.pump();
      expect(find.text('You have Plus'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(find.text('Get Plus'), findsNothing);

      final had = FakePaywallHost(selected: 'month', packages: packagesOf(['month']))
        ..status = const PurchaseEntitled(plan: 'Plus');
      await open(tester, had, onFuture: (_) {});
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('You have Plus'), findsOneWidget);
    },
  );
}
