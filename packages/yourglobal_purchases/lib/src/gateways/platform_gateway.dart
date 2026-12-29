// Which store this build talks to. Decided before any plugin is reached: `InAppPurchase.instance`
// registers a platform only on Android, iOS and macOS, and touching it anywhere else throws out of
// the platform interface.

import 'package:flutter/foundation.dart';

import '../gateway.dart';
import '../model.dart' show StoreKind;
import 'app_store_gateway.dart';
import 'play_gateway.dart';
import 'test_store_gateway.dart';

/// The gateway for the platform this build runs on: Play on Android, the App Store on iOS, the Mac
/// App Store on macOS, and [NoStoreGateway] elsewhere (Linux, Windows, the web). A [testStore]
/// means the user is a tester named in the manifest: the test store is used instead, on every
/// platform, so a tester can buy where no store exists too.
StoreGateway gatewayForThisPlatform({TestStoreBridge? testStore}) =>
    gatewayForPlatform(defaultTargetPlatform, isWeb: kIsWeb, testStore: testStore);

/// [gatewayForThisPlatform] for a platform that is told, for tests and for a preview.
StoreGateway gatewayForPlatform(
  TargetPlatform platform, {
  bool isWeb = false,
  TestStoreBridge? testStore,
}) {
  if (testStore != null) return TestStoreGateway(testStore);
  if (isWeb) return const NoStoreGateway();
  return switch (platform) {
    TargetPlatform.android => PlayGateway(),
    TargetPlatform.iOS => AppStoreGateway(kind: StoreKind.appStore),
    TargetPlatform.macOS => AppStoreGateway(kind: StoreKind.macAppStore),
    _ => const NoStoreGateway(),
  };
}
