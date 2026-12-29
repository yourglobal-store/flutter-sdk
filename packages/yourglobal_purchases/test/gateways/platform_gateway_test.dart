import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yourglobal_purchases/gateways.dart';
import 'package:yourglobal_purchases/src/gateway.dart';
import 'package:yourglobal_purchases/src/model.dart';
import 'package:yourglobal_purchases/src/gateways/support.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  StoreGateway forThis(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    final gateway = gatewayForThisPlatform();
    addTearDown(gateway.dispose);
    return gateway;
  }

  test('Android gets Play, iOS the App Store, macOS the Mac App Store', () {
    final play = forThis(TargetPlatform.android);
    expect(play, isA<PlayGateway>());
    expect(play.kind, StoreKind.play);

    final ios = forThis(TargetPlatform.iOS);
    expect(ios, isA<AppStoreGateway>());
    expect(ios.kind, StoreKind.appStore);

    final mac = forThis(TargetPlatform.macOS);
    expect(mac, isA<AppStoreGateway>());
    expect(mac.kind, StoreKind.macAppStore);
  });

  test('everything else gets no store, and says so', () async {
    for (final platform in [TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.fuchsia]) {
      final gateway = forThis(platform);
      expect(gateway, isA<NoStoreGateway>(), reason: '$platform');
      expect(await gateway.isAvailable(), isFalse);
    }
  });

  test('the web has no store, whatever the platform it reports', () {
    for (final platform in TargetPlatform.values) {
      expect(gatewayForPlatform(platform, isWeb: true), isA<NoStoreGateway>(), reason: '$platform');
    }
  });

  test('a tester\'s bridge picks the test store on every platform', () {
    const bridge = TestStoreBridge(products: {});
    for (final platform in TargetPlatform.values) {
      expect(
        gatewayForPlatform(platform, testStore: bridge),
        isA<TestStoreGateway>(),
        reason: '$platform',
      );
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(gatewayForThisPlatform(testStore: bridge), isA<TestStoreGateway>());
  });

  test('picking a gateway reaches no plugin (this process has no store)', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS]) {
      gatewayForPlatform(platform).dispose();
    }
  });

  group('no proof reaches a message', () {
    test('a known proof and anything shaped like one is taken out, the rest stays', () {
      expect(withoutProof('bad short-tok here', known: ['short-tok']), 'bad [removed] here');
      expect(withoutProof('token ${'A' * 40} gone'), 'token [removed] gone');
      expect(
        withoutProof('eyJhbGciOiJFUzI1NiJ9.eyJ0eCI6MX0.c2lnbmF0dXJlLXNpZ25hdHVyZQ failed'),
        '[removed] failed',
      );
      expect(withoutProof('Payment declined'), 'Payment declined');
      expect(storeErrorText(null), isNull);
      expect(storeErrorText(''), isNull);
    });

    test('a query error says what happened and nothing more', () {
      const e = StoreQueryException('Service unavailable');
      expect(e.toString(), 'StoreQueryException: Service unavailable');
    });
  });
}
